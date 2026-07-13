validator_prepare_html_for_post_default() {
  local post_id="${1:-}"
  cat
}

validator_prepare_html_for_post() {
  validator_prepare_html_for_post_default "$@"
}

validate_html_to_markdown_files() {
  local html_file="$1"
  local markdown_file="$2"
  local context="$3"

  python3 - "$html_file" "$markdown_file" "$context" <<'PY'
import html as html_lib
from html.parser import HTMLParser
import pathlib
import re
import subprocess
import sys

html_path, markdown_path, context = sys.argv[1:4]
html_text = pathlib.Path(html_path).read_text(encoding="utf-8", errors="surrogateescape")
markdown_text = pathlib.Path(markdown_path).read_text(encoding="utf-8", errors="surrogateescape")

def fail(message: str) -> None:
    print(f"{context}: {message}", file=sys.stderr)
    raise SystemExit(1)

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

if normalize_whitespace(markdown_text) == "":
    fail("markdown is empty")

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

stray_tags = re.findall(
    r"<(?:[A-Za-z][^>\n]*|/[A-Za-z][^>\n]*|![^>\n]*)>",
    strip_code_regions(markdown_text),
)
# GFM autolinks render <http://…>, <https://…>, <ftp://…> and <mailto:…>
# as the angle-bracket form. Pandoc emits them whenever the visible link
# text equals the href. They are valid markdown, not stray HTML.
AUTOLINK_RE = re.compile(r"^(?:https?|ftp|mailto):", re.IGNORECASE)
stray_tags = [tag for tag in stray_tags if not AUTOLINK_RE.match(tag[1:])]
if stray_tags:
    seen = []
    for tag in stray_tags:
        if tag not in seen:
            seen.append(tag)
    preview_limit = 10
    previews = [tag if len(tag) <= 80 else tag[:77] + "..." for tag in seen[:preview_limit]]
    extra = "" if len(seen) <= preview_limit else f" (+{len(seen) - preview_limit} more)"
    fail("markdown still contains HTML tags: " + ", ".join(repr(p) for p in previews) + extra)

plain = subprocess.run(
    ["pandoc", "--from=gfm", "--to=plain", "--wrap=none"],
    input=markdown_text,
    text=True,
    capture_output=True,
)
if plain.returncode != 0:
    fail(f"could not render markdown to plain text for validation: {plain.stderr.strip()}")

markdown_plain = normalize_whitespace(plain.stdout)
segments = [
    normalize_whitespace(html_lib.unescape(segment))
    for segment in re.split(r"<[^>]*>", html_text)
]
segments = [segment for segment in segments if segment]

HR_LINE_RE = re.compile(r"^(?:-{3,}|\*{3,}|_{3,}|={3,})[ \t]*$", re.MULTILINE)
HR_SEGMENT_RE = re.compile(r"^[-_=*]{4,}$")
markdown_has_hr = bool(HR_LINE_RE.search(markdown_text))

cursor = 0
for segment in segments:
    if HR_SEGMENT_RE.match(segment) and markdown_has_hr:
        # Pandoc converts a long run of `-`/`=`/`_`/`*` between block
        # boundaries into a markdown horizontal rule, which the plain
        # renderer prints as a fixed-width 72-char dash line. Treat the
        # segment as satisfied without advancing the cursor.
        continue
    position = markdown_plain.find(segment, cursor)
    if position < 0:
        preview = segment if len(segment) <= 120 else segment[:117] + "..."
        fail(f"markdown is missing HTML text segment in order: {preview!r}")
    cursor = position + len(segment)

collector = UrlCollector()
collector.feed(html_text)

missing_image_urls = [image_url for image_url in collector.image_urls if image_url not in markdown_text]
missing_link_urls = [link_url for link_url in collector.link_urls if link_url not in markdown_text]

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
PY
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

validate_page_json_file() {
  local json_file="$1"
  local rows_file post_count failed post_id orig markdown _hf _mf

  warn_bracketed_urls_in_page_json "$json_file"

  rows_file="$(mktemp)"
  if ! jq -c '.posts[] | select(.post.missing != true) | {post_id: .post.id, orig: .content.orig, markdown: .content.markdown}' "$json_file" > "$rows_file"; then
    rm -f "$rows_file"
    echo "Invalid page JSON: $json_file" >&2
    return 1
  fi

  post_count=0
  failed=0
  while IFS= read -r row; do
    [ -n "$row" ] || continue
    post_count=$((post_count + 1))
    post_id="$(printf '%s' "$row" | jq -r '.post_id')"
    orig="$(printf '%s' "$row" | jq -r '.orig')"
    markdown="$(printf '%s' "$row" | jq -r '.markdown')"

    _hf="$(mktemp)" _mf="$(mktemp)"
    printf '%s' "$orig" | validator_prepare_html_for_post "$post_id" > "$_hf"
    printf '%s' "$markdown" > "$_mf"

    if ! validate_html_to_markdown_files "$_hf" "$_mf" "$json_file post $post_id"; then
      failed=1
    fi

    rm -f "$_hf" "$_mf"
  done < "$rows_file"
  rm -f "$rows_file"

  [ "$post_count" -gt 0 ] || {
    echo "No posts found in $json_file" >&2
    return 1
  }

  [ "$failed" -eq 0 ]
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

run_validate_mode() {
  local page_json found failed err_file

  [ -d "$OUTPUT_DIR" ] || {
    echo "Output dir not found: $OUTPUT_DIR" >&2
    exit 1
  }

  found=0
  failed=0
  while IFS= read -r -d '' page_json; do
    found=1
    err_file="$(mktemp)"
    if validate_page_json_file "$page_json" 2>"$err_file"; then
      if $VERBOSE; then
        printf 'Validating %s - \033[32mOK\033[0m\n' "$page_json"
      fi
    else
      failed=1
      printf 'Validating %s - \033[31mERROR\033[0m\n' "$page_json"
    fi
    # Always surface anything the validator wrote to stderr: WARNING
    # lines (e.g. from warn_bracketed_urls_in_page_json) are informative
    # and must remain visible even when the file otherwise validates OK.
    [ -s "$err_file" ] && cat "$err_file" >&2
    rm -f "$err_file"
  done < <(find "$OUTPUT_DIR" -type f -name 'page.json' -print0)

  [ "$found" -eq 1 ] || {
    echo "No page.json files found under $OUTPUT_DIR" >&2
    exit 1
  }

  [ "$failed" -eq 0 ] || exit 1
}
