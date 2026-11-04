validator_prepare_html_for_post_default() {
  local post_id="${1:-}"
  cat
}

validator_prepare_html_for_post() {
  validator_prepare_html_for_post_default "$@"
}

# Adapter hook: succeeds for a post known to be empty on the forum itself.
# validate_page_json_file still requires both its HTML and markdown to be blank.
validator_post_may_be_empty() {
  return 1
}

# Adapter hook: succeeds for a page.json known to have no posts, such as a
# forum error page saved in place of a thread.
validator_page_may_have_no_posts() {
  return 1
}

# Validates many posts in one Python process, so its startup is paid per page
# rather than per post. $1 is a manifest of NUL-separated
# <html file> <markdown file> <context> triples.
validate_html_to_markdown_manifest() {
  python3 - "$1" <<'PY'
import html as html_lib
from html.parser import HTMLParser
import os
import pathlib
import re
import select
import subprocess
import sys

class ValidationFailure(Exception):
    pass

def fail(message: str) -> None:
    raise ValidationFailure(message)

# Map Windows-1252 control-range codepoints (U+0080..U+009F) to their
# proper Unicode equivalents. Forum exports sometimes contain raw
# Windows-1252 punctuation bytes that round-tripped through a latin-1
# decode, leaving codepoints like U+0092 in place of U+2019. The
# converter normalizes these before producing markdown, so plain text
# uses U+2018/U+2019/U+2013/U+2014/etc.; apply the same mapping to both
# the html-derived segments and the markdown plain output so existing
# JSONs scraped before the converter fix still validate.
_W1252_TRANSLATE = str.maketrans({
    "\u0080": "€", "\u0082": "‚", "\u0083": "ƒ",
    "\u0084": "„", "\u0085": "…", "\u0086": "†",
    "\u0087": "‡", "\u0088": "ˆ", "\u0089": "‰",
    "\u008a": "Š", "\u008b": "‹", "\u008c": "Œ",
    "\u008e": "Ž", "\u0091": "‘", "\u0092": "’",
    "\u0093": "“", "\u0094": "”", "\u0095": "•",
    "\u0096": "–", "\u0097": "—", "\u0098": "˜",
    "\u0099": "™", "\u009a": "š", "\u009b": "›",
    "\u009c": "œ", "\u009e": "ž", "\u009f": "Ÿ",
})

def normalize_w1252(text: str) -> str:
    return text.translate(_W1252_TRANSLATE)

def normalize_whitespace(text: str) -> str:
    return re.sub(r"\s+", " ", text).strip()

class UrlCollector(HTMLParser):
    def __init__(self) -> None:
        super().__init__()
        self.image_urls: list[str] = []
        self.link_urls: list[str] = []

    def handle_starttag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        # HTMLParser already decodes character/entity refs in attribute
        # values, so attr values are taken as-is. Calling html.unescape on
        # them again would mis-decode legacy entities such as `&curren`
        # inside query strings (e.g. `?action=view&current=…` becoming
        # `?action=view¤t=…`).
        attr_map = {name.lower(): value for name, value in attrs if value is not None}
        if tag.lower() == "img" and attr_map.get("src"):
            self.image_urls.append(attr_map["src"])
        if tag.lower() == "a" and attr_map.get("href"):
            self.link_urls.append(attr_map["href"])

# Strip GFM fenced code blocks and inline code spans before scanning for
# stray HTML tags. Code regions are allowed to contain literal angle-bracket
# tokens (e.g. C/C++ include headers like <stdio.h>) that aren't HTML.
# The fence regex also handles fenced blocks nested inside blockquotes,
# where every fence/body line is prefixed with a repeated "> " quote
# marker; a backreference enforces that the closing fence shares the
# same prefix as the opening one.
def strip_code_regions(text: str) -> str:
    text = re.sub(r"(?ms)^((?:> )*)```.*?^\1```\s*$", "", text)
    text = re.sub(r"`[^`\n]*`", "", text)
    return text

# GFM autolinks render <http://…>, <https://…>, <ftp://…> and <mailto:…>
# as the angle-bracket form. Pandoc emits them whenever the visible link
# text equals the href. They are valid markdown, not stray HTML.
AUTOLINK_RE = re.compile(r"^(?:https?|ftp|mailto):", re.IGNORECASE)

HR_LINE_RE = re.compile(
    r"^(?:> )*(?:-{3,}|\*{3,}|_{3,}|={3,}|([-*_=])(?: \1){2,})[ \t]*$",
    re.MULTILINE,
)
# Also accept a space-separated thematic break (e.g. "- - -"), which is
# valid CommonMark and renders identically to a contiguous "---" run.
HR_SEGMENT_RE = re.compile(r"^(?:[-_=*]{4,}|([-_=*])(?: \1){2,})$")

# Setext-heading absorption: when the source HTML contains
# `Text<br />-----<br />`, pandoc's html->gfm pass reads the dashes
# as a setext H2 underline and emits `## Text`, dropping the dashes
# entirely. Collect the heading texts from markdown_text so the
# in-order check can recognise dash-only segments that were consumed
# this way (their preceding segment now lives as a heading line).
HEADING_LINE_RE = re.compile(r"^(?:> )*#{1,6}[ \t]+(.+?)[ \t]*#*[ \t]*$", re.MULTILINE)

# Pandoc percent-encodes characters that aren't legal inside a markdown
# link destination when emitting the markdown, and the same encoded form
# then appears in the plain-text re-render (since the link text mirrors
# the destination for autolinked URLs). Define the set of characters
# observed to round-trip this way so both the segment-order check and
# the URL-presence check accept the encoded form. Extend the map if
# additional characters are spotted in future failures.
URL_ENCODE_MAP = {" ": "%20", "{": "%7B", "}": "%7D"}

def encoded_variant(text: str) -> str | None:
    if not any(ch in text for ch in URL_ENCODE_MAP):
        return None
    return "".join(URL_ENCODE_MAP.get(ch, ch) for ch in text)

def url_present_in_markdown(url: str, text: str) -> bool:
    if url in text:
        return True
    variant = encoded_variant(url)
    return variant is not None and variant in text

# Renders markdown to plain text through this job slot's pandoc worker
# (see pandoc_convert in lib/common.sh), or returns None if the real CLI has
# to do it.
def render_plain_via_worker(markdown_text: str) -> str | None:
    pool_dir = os.environ.get("PANDOC_POOL_DIR")
    slot = os.environ.get("PANDOC_SLOT")
    if not pool_dir or not slot:
        return None
    slot_dir = f"{pool_dir}/{slot}"
    if os.path.exists(f"{slot_dir}/dead"):
        return None
    req_in, req_out = f"{slot_dir}/req.in", f"{slot_dir}/req.out"
    pathlib.Path(req_in).write_text(markdown_text, encoding="utf-8", errors="surrogateescape")
    fd = os.open(f"{slot_dir}/out", os.O_RDONLY | os.O_NONBLOCK)
    try:
        with open(f"{slot_dir}/in", "w") as request:
            request.write(f"gfm-emoji\tplain\t{req_in}\t{req_out}\n")
        reply = b""
        while not reply.endswith(b"\n"):
            if not select.select([fd], [], [], 300)[0]:
                pathlib.Path(f"{slot_dir}/dead").touch()
                return None
            try:
                reply += os.read(fd, 16)
            except BlockingIOError:
                continue
    finally:
        os.close(fd)
    if reply != b"OK\n":
        return None
    return pathlib.Path(req_out).read_text(encoding="utf-8", errors="surrogateescape")

def render_plain(markdown_text: str) -> str:
    rendered = render_plain_via_worker(markdown_text)
    if rendered is not None:
        return rendered
    plain = subprocess.run(
        # gfm-emoji disables the emoji shortcode extension so colon-wrapped
        # tokens such as `:facepalm:` stay as literal text instead of being
        # rewritten to the emoji codepoint. The converter never expands these
        # shortcodes when producing markdown, so the plain-text rendering must
        # not either or the in-order segment check would diverge.
        ["pandoc", "--from=gfm-emoji", "--to=plain", "--wrap=none"],
        input=markdown_text,
        text=True,
        capture_output=True,
    )
    if plain.returncode != 0:
        fail(f"could not render markdown to plain text for validation: {plain.stderr.strip()}")
    return plain.stdout

def validate_post(html_path: str, markdown_path: str) -> None:
    html_text = pathlib.Path(html_path).read_text(encoding="utf-8", errors="surrogateescape")
    markdown_text = pathlib.Path(markdown_path).read_text(encoding="utf-8", errors="surrogateescape")
    html_text = normalize_w1252(html_text)
    markdown_text = normalize_w1252(markdown_text)

    if normalize_whitespace(markdown_text) == "":
        fail("markdown is empty")

    stray_tags = re.findall(
        r"<(?:[A-Za-z][^>\n]*|/[A-Za-z][^>\n]*|![^>\n]*)>",
        strip_code_regions(markdown_text),
    )
    # warcraft2_online_separate_adjacent_lists inserts a literal "<!-- -->"
    # HTML comment between two adjacent lists to stop pandoc's GFM reader
    # from merging/renumbering them. It is intentional markdown, not a
    # leftover raw-HTML tag.
    stray_tags = [
        tag
        for tag in stray_tags
        if not AUTOLINK_RE.match(tag[1:]) and not (tag.startswith("<!--") and tag.endswith("-->"))
    ]
    if stray_tags:
        seen = []
        for tag in stray_tags:
            if tag not in seen:
                seen.append(tag)
        preview_limit = 10
        previews = [tag if len(tag) <= 80 else tag[:77] + "..." for tag in seen[:preview_limit]]
        extra = "" if len(seen) <= preview_limit else f" (+{len(seen) - preview_limit} more)"
        fail("markdown still contains HTML tags: " + ", ".join(repr(p) for p in previews) + extra)

    markdown_plain = normalize_whitespace(render_plain(markdown_text))
    segments = [
        normalize_whitespace(html_lib.unescape(segment))
        for segment in re.split(r"<[^>]*>", html_text)
    ]
    segments = [segment for segment in segments if segment]

    markdown_has_hr = bool(HR_LINE_RE.search(markdown_text))
    markdown_headings = {
        normalize_whitespace(match.group(1))
        for match in HEADING_LINE_RE.finditer(markdown_text)
    }

    cursor = 0
    prev_segment = ""
    for segment in segments:
        if HR_SEGMENT_RE.match(segment) and markdown_has_hr:
            # Pandoc converts a long run of `-`/`=`/`_`/`*` between block
            # boundaries into a markdown horizontal rule, which the plain
            # renderer prints as a fixed-width 72-char dash line. Treat the
            # segment as satisfied without advancing the cursor.
            prev_segment = segment
            continue
        if HR_SEGMENT_RE.match(segment) and prev_segment in markdown_headings:
            # Setext-heading absorption (see HEADING_LINE_RE above): the
            # preceding text segment was rendered as `## prev_segment`,
            # which means pandoc consumed these dashes as the heading's
            # underline. Treat the segment as satisfied.
            prev_segment = segment
            continue
        position = markdown_plain.find(segment, cursor)
        if position < 0:
            variant = encoded_variant(segment)
            if variant is not None:
                position = markdown_plain.find(variant, cursor)
        if position < 0:
            preview = segment if len(segment) <= 120 else segment[:117] + "..."
            fail(f"markdown is missing HTML text segment in order: {preview!r}")
        cursor = position + len(segment)
        prev_segment = segment

    collector = UrlCollector()
    collector.feed(html_text)

    missing_image_urls = [image_url for image_url in collector.image_urls if not url_present_in_markdown(image_url, markdown_text)]
    missing_link_urls = [link_url for link_url in collector.link_urls if not url_present_in_markdown(link_url, markdown_text)]

    messages = []
    if missing_image_urls:
        messages.append(
            "markdown is missing image URLs: " + ", ".join(repr(url) for url in missing_image_urls)
        )
    if missing_link_urls:
        messages.append(
            "markdown is missing link URLs: " + ", ".join(repr(url) for url in missing_link_urls)
        )
    if messages:
        fail("; ".join(messages))

fields = pathlib.Path(sys.argv[1]).read_bytes().split(b"\0")[:-1]
fields = [field.decode("utf-8", "surrogateescape") for field in fields]
failed = False
for i in range(0, len(fields), 3):
    html_path, markdown_path, context = fields[i:i + 3]
    try:
        validate_post(html_path, markdown_path)
    except ValidationFailure as failure:
        print(f"{context}: {failure}", file=sys.stderr)
        failed = True
raise SystemExit(1 if failed else 0)
PY
}

validate_html_to_markdown_files() {
  local manifest rc=0
  manifest="$(mktemp)"
  printf '%s\0' "$1" "$2" "$3" > "$manifest"
  validate_html_to_markdown_manifest "$manifest" || rc=$?
  rm -f "$manifest"
  return "$rc"
}

# Emits a stderr WARNING line for every URL in the converted page.json
# that contains a literal or percent-encoded "[" / "]" — typically a sign
# that a BBCode tag (e.g. [url], [/img], [b]) leaked into an href/src/
# attachment URL during conversion. Repairs are handled post-by-post in
# each adapter's pre-markdown fixups; this surface only flags them so new
# cases stay visible. Non-fatal: validate_page_json_file's pass/fail
# outcome is unaffected.
warn_bracketed_urls_in_page_json() {
  local json_file="$1"
  jq -r --arg f "$json_file" '
    def has_brackets: . != null and test("[\\[\\]]|%5[bd]"; "i");
    .posts[]
    | select(.post.missing != true)
    | .post.id as $pid
    | (
        ((.author.avatar_url? // empty)   | select(has_brackets) | "avatar_url \(.)"),
        (.content.images[]?               | select(has_brackets) | "image \(.)"),
        (.content.links[]?                | select(has_brackets) | "link \(.)"),
        (.content.attachments[]?.url      | select(has_brackets) | "attachment \(.)")
      )
    | "\($f) post \($pid): WARNING: URL contains '"'"'['"'"' or '"'"']'"'"': \(.)"
  ' "$json_file" >&2
}

# Emits a stderr WARNING line for every entry in the "warnings" map of
# the page directory's .metadata file (if any), keyed by post id. These
# are recorded by the converter (convert_page_dir in lib/process.sh)
# from whatever the adapter's thread_to_json wrote to stderr at
# conversion time (e.g. ambiguous markup normalizations from
# lib/markup.sh), so they stay visible here even on a validate-only run
# that does not reconvert. Non-fatal: validate_page_json_file's
# pass/fail outcome is unaffected.
warn_stored_conversion_warnings() {
  local json_file="$1" page_dir metadata_path
  page_dir="$(dirname "$json_file")"
  metadata_path="$(get_metadata_path "$page_dir")"
  [ -f "$metadata_path" ] || return 0
  sync_meta_get_warnings "$metadata_path" | jq -r --arg f "$json_file" '
    to_entries[] | .key as $pid | .value[] | "\($f) post \($pid): \(.)"
  ' >&2
}

validate_page_json_file() {
  local json_file="$1"
  local work_dir rows_file manifest post_count failed post_id orig markdown _hf _mf

  warn_bracketed_urls_in_page_json "$json_file"
  warn_stored_conversion_warnings "$json_file"

  work_dir="$(mktemp -d)"
  rows_file="$work_dir/rows"
  manifest="$work_dir/manifest"
  : > "$manifest"
  # One NUL-terminated id, orig and markdown per post, read without any fork
  # below. Trailing newlines go and NULs are dropped because the fields end up
  # in shell variables; jq --raw-output0 refuses a string containing NUL.
  if ! jq --raw-output0 '
    def field: (if type == "string" then . else tojson end) | gsub("\u0000"; "") | sub("\n+$"; "");
    .posts[] | select(.post.missing != true)
    | (.post.id | field), (.content.orig | field), (.content.markdown | field)
  ' "$json_file" > "$rows_file"; then
    rm -rf "$work_dir"
    echo "Invalid page JSON: $json_file" >&2
    return 1
  fi

  post_count=0
  failed=0
  while IFS= read -r -d '' post_id && IFS= read -r -d '' orig && IFS= read -r -d '' markdown; do
    post_count=$((post_count + 1))

    if validator_post_may_be_empty "$post_id" \
      && [ -z "${orig//[[:space:]]/}" ] && [ -z "${markdown//[[:space:]]/}" ]; then
      continue
    fi

    _hf="$work_dir/$post_count.html" _mf="$work_dir/$post_count.md"
    printf '%s' "$orig" | validator_prepare_html_for_post "$post_id" > "$_hf"
    printf '%s' "$markdown" > "$_mf"
    printf '%s\0' "$_hf" "$_mf" "$json_file post $post_id" >> "$manifest"
  done < "$rows_file"

  if [ -s "$manifest" ] && ! validate_html_to_markdown_manifest "$manifest"; then
    failed=1
  fi
  rm -rf "$work_dir"

  [ "$post_count" -gt 0 ] || validator_page_may_have_no_posts "$json_file" || {
    echo "No posts found in $json_file" >&2
    return 1
  }

  [ "$failed" -eq 0 ]
}

# One page of a whole-tree --validate. Returns non-zero if the page failed.
_validate_report_page() {
  local page_json="$1" err_file rc=0
  err_file="$(mktemp)"
  if validate_page_json_file "$page_json" 2>"$err_file"; then
    if $VERBOSE; then
      printf 'Validating %s - \033[32mOK\033[0m\n' "$page_json"
    fi
  else
    rc=1
    printf 'Validating %s - \033[31mERROR\033[0m\n' "$page_json"
  fi
  # Always surface anything the validator wrote to stderr: WARNING
  # lines (e.g. from warn_bracketed_urls_in_page_json) are informative
  # and must remain visible even when the file otherwise validates OK.
  [ -s "$err_file" ] && cat "$err_file" >&2
  _append_errors_to_json_file "$err_file"
  rm -f "$err_file"
  return "$rc"
}

validate_page_dir() {
  local page_dir="$1"
  local json_file="$page_dir/page.json"

  [ -f "$json_file" ] || {
    echo "Page JSON not found: $json_file" >&2
    return 1
  }

  printf 'Validating %s\n' "$json_file"
  validate_page_json_file "$json_file"
}

# Opens the JSON report file as a valid (empty) JSON array.
# Must be called once before any _append_errors_to_json_file calls.
_init_json_report() {
  [ -n "${JSON_OUTPUT_FILE:-}" ] || return 0
  printf '[\n]\n' > "$JSON_OUTPUT_FILE"
}

# Parses validation error lines from stderr_file and appends JSON error
# objects directly to JSON_OUTPUT_FILE as they are found. WARNING lines
# are skipped. _init_json_report must have been called first. Safe to call
# from parallel jobs: the appends are serialized with a lock, and the report
# being the bare 4-byte "[\n]\n" is what tells the first entry apart.
_append_errors_to_json_file() {
  local stderr_file="$1"
  [ -n "${JSON_OUTPUT_FILE:-}" ] || return 0
  [ -s "$stderr_file" ] || return 0
  local line file post_id message entry
  (
  flock 9
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    # Skip WARNING lines emitted by warn_bracketed_urls_in_page_json
    case "$line" in
      *": WARNING: "*) continue ;;
    esac
    # Match: <file> post <post_id>: <message>
    if [[ "$line" =~ ^(.+)" post "([0-9]+)": "(.+)$ ]]; then
      file="${BASH_REMATCH[1]}"
      post_id="${BASH_REMATCH[2]}"
      message="${BASH_REMATCH[3]}"
      entry="$(jq -cn --arg f "$file" --argjson p "$post_id" --arg e "$message" \
        '{"file": $f, "post_number": $p, "error": $e}')"
    # Match: Invalid page JSON: <file>
    elif [[ "$line" =~ ^"Invalid page JSON: "(.+)$ ]]; then
      file="${BASH_REMATCH[1]}"
      entry="$(jq -cn --arg f "$file" --arg e "Invalid page JSON" \
        '{"file": $f, "post_number": null, "error": $e}')"
    # Match: No posts found in <file>
    elif [[ "$line" =~ ^"No posts found in "(.+)$ ]]; then
      file="${BASH_REMATCH[1]}"
      entry="$(jq -cn --arg f "$file" --arg e "No posts found" \
        '{"file": $f, "post_number": null, "error": $e}')"
    else
      continue
    fi

    # Strip the trailing ']\n' (2 bytes) so the new entry is inserted
    # before the closing bracket, keeping the file valid JSON at all times.
    if [ "$(stat -c %s "$JSON_OUTPUT_FILE")" -le 4 ]; then
      truncate -s -2 "$JSON_OUTPUT_FILE"
      printf '  %s\n]\n' "$entry" >> "$JSON_OUTPUT_FILE"
    else
      truncate -s -2 "$JSON_OUTPUT_FILE"
      printf ', %s\n]\n' "$entry" >> "$JSON_OUTPUT_FILE"
    fi
  done < "$stderr_file"
  ) 9>"$JSON_OUTPUT_FILE.lock"
}

# Prints a confirmation message. The JSON array is kept valid throughout
# the run, so no additional writes are needed here.
_finalize_json_report() {
  [ -n "${JSON_OUTPUT_FILE:-}" ] || return 0
  rm -f "$JSON_OUTPUT_FILE.lock"
  printf 'JSON report written to %s\n' "$JSON_OUTPUT_FILE"
}

run_validate_mode() {
  local target="${1:-}"
  local page_json found failed err_file scan_root

  # JSON report target: read the file list now, before _init_json_report
  # overwrites the report file with an empty array.
  local _jt_files_tmp="" _jt_list=""
  if [ -n "${TARGET_JSON:-}" ]; then
    _jt_files_tmp="$(mktemp)"
    jq -r '.[].file' "$TARGET_JSON" | sort -u > "$_jt_files_tmp"

    _init_json_report

    found=0
    failed=0
    _jt_list="$(mktemp)"
    while IFS= read -r page_json; do
      [ -n "$page_json" ] || continue
      if [ ! -f "$page_json" ]; then
        echo "File from JSON report not found: $page_json" >&2
        continue
      fi
      found=1
      printf '%s\0' "$page_json" >> "$_jt_list"
    done < "$_jt_files_tmp"
    parallel_for_each _validate_report_page "$_jt_list" continue || failed=1
    rm -f "$_jt_list"
    rm -f "$_jt_files_tmp"
    _finalize_json_report
    [ "$failed" -eq 0 ] || exit 1
    return
  fi

  _init_json_report

  if [ -n "$target" ]; then
    if [ -f "$target" ]; then
      [ "$(basename "$target")" = "page.json" ] || {
        echo "--target file must be named page.json: $target" >&2
        _finalize_json_report
        exit 1
      }
      err_file="$(mktemp)"
      if validate_page_json_file "$target" 2>"$err_file"; then
        if $VERBOSE; then
          printf 'Validating %s - \033[32mOK\033[0m\n' "$target"
        fi
        failed=0
      else
        printf 'Validating %s - \033[31mERROR\033[0m\n' "$target"
        failed=1
      fi
      [ -s "$err_file" ] && cat "$err_file" >&2
      _append_errors_to_json_file "$err_file"
      rm -f "$err_file"
      _finalize_json_report
      [ "$failed" -eq 0 ] || exit 1
      return
    fi
    if [ -d "$target" ]; then
      scan_root="$target"
    else
      echo "Target not found: $target" >&2
      _finalize_json_report
      exit 1
    fi
  else
    [ -d "$OUTPUT_DIR" ] || {
      echo "Output dir not found: $OUTPUT_DIR" >&2
      _finalize_json_report
      exit 1
    }
    scan_root="$OUTPUT_DIR"
  fi

  found=0
  failed=0
  local list_file
  list_file="$(mktemp)"
  find "$scan_root" -type f -name 'page.json' -print0 > "$list_file"
  [ -s "$list_file" ] && found=1
  parallel_for_each _validate_report_page "$list_file" continue || failed=1
  rm -f "$list_file"

  if [ "$found" -ne 1 ]; then
    echo "No page.json files found under $scan_root" >&2
    _finalize_json_report
    exit 1
  fi

  _finalize_json_report
  [ "$failed" -eq 0 ] || exit 1
}
