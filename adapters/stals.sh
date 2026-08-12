# Adapter for the Stals.CoM Warcraft 2 WWWboard, fetched via the Wayback
# Machine. The board is a flat-id Matt Wright WWWBoard: every message is
# its own .html file under wwwboard/messages/<id>.html, with a globally
# unique numeric id and no chain encoded in the URL. We model it as one
# synthetic board (id "0"), and reconstruct the reply tree by parsing
# the board index.html (which carries a nested <ul> with
# <!--top: ID--> ... <!--end: ID--> markers).
#
# Chain encoding mirrors the wardraft layout:
#   - Root post: topic_id=<root_id>, chain="<root_id>"
#   - Reply:     topic_id=<root_id>, chain="<root_id>_<a1>_..._<self_id>"
# i.e. chain segments are post ids from the root down to self, joined
# by underscores. Sort key is tuple-of-ints, so chains sort in DFS
# preorder (this relies on WWWBoard's monotonically increasing ids:
# a reply always has a higher id than its parent).

get_board_name() {
  echo "Stals.CoM Warcraft 2 WWWboard"
}

# CDX returns URLs like
#   http://www.stals.com:80/war2/wwwboard/messages/100.html
# but the configured prefix matches any port. Accept both ":80" and
# bare-host forms, and only keep numeric message files (drop faq.html,
# index.html, etc.).
filter_url() {
  case "$1" in
    *://www.stals.com/war2/wwwboard/messages/[0-9]*.html) ;;
    *://www.stals.com:[0-9]*/war2/wwwboard/messages/[0-9]*.html) ;;
    *) return 1 ;;
  esac
  tail="${1##*/messages/}"
  case "${tail%.html}" in
    ""|*[!0-9]*) return 1 ;;
    *) return 0 ;;
  esac
}

extract_post_id() {
  tail="${1##*/messages/}"
  echo "${tail%.html}"
}

extract_topic_id() {
  _st_load_index_once
  pid="$(extract_post_id "$1")"
  if [ -n "${_st_topic[$pid]:-}" ]; then
    echo "${_st_topic[$pid]}"
  else
    echo "$pid"
  fi
}

extract_reply_chain() {
  _st_load_index_once
  pid="$(extract_post_id "$1")"
  echo "${_st_chain[$pid]:-$pid}"
}

# Matt Wright's wwwboard.pl serves a generic "No such message" page
# when the id is gone; archived 404s and IA's "Document not found"
# stub also pop up in the captures we have. Drop any of them.
is_broken_page() {
  if grep -qiE '(No such message|Document not found|<title>404 Not Found</title>)'; then
    return 0
  fi
  return 1
}

# Per-post metadata derived from the board index.html. The index is the
# only place that carries the reply tree (each post page only links to
# its immediate parent at best), so we parse it once and cache it under
# the .metadata .adapter field. Maps:
#   _st_titles   <topic_id> -> <title>       (top-level only)
#   _st_authors  <post_id>  -> <author>
#   _st_dates_orig / _st_dates_iso <post_id> -> raw / ISO 8601 date
#   _st_topic    <post_id>  -> <topic_id>
#   _st_chain    <post_id>  -> "0" for root, "<a1>_..._<self>" otherwise
_ST_INDEX_URL="http://www.stals.com/war2/wwwboard/index.html"
declare -A _st_titles=()
declare -A _st_authors=()
declare -A _st_dates_orig=()
declare -A _st_dates_iso=()
declare -A _st_topic=()
declare -A _st_chain=()
_st_index_load_attempted=0

# Convert Stals index-page date strings ("15:19:34 6/08/97") to ISO
# 8601 UTC. Reads TSV from stdin whose last field is the raw date and
# emits the same TSV with an appended ISO 8601 field.
stals_date_to_iso8601() {
  python3 -c '
import sys
from datetime import datetime, timezone
sys.stdin.reconfigure(encoding="utf-8", errors="surrogateescape")
sys.stdout.reconfigure(encoding="utf-8", errors="surrogateescape")
for line in sys.stdin:
    line = line.rstrip("\n")
    if not line:
        continue
    parts = line.split("\t")
    date_orig = parts[-1]
    iso = ""
    for fmt in ("%H:%M:%S %m/%d/%y", "%H:%M:%S %m/%d/%Y"):
        try:
            iso = datetime.strptime(date_orig, fmt) \
                .replace(tzinfo=timezone.utc).isoformat()
            break
        except ValueError:
            pass
    print("\t".join(parts + [iso]))
'
}

adapter_meta_load() {
  while IFS=$'\t' read -r tid title; do
    [ -z "$tid" ] && continue
    _st_titles["$tid"]="$title"
  done < <(jq -r '(.titles // {}) | to_entries[] | [.key, .value] | @tsv' "$1")

  while IFS=$'\t' read -r pid author date_orig date_iso topic chain; do
    [ -z "$pid" ] && continue
    _st_authors["$pid"]="$author"
    _st_dates_orig["$pid"]="$date_orig"
    _st_dates_iso["$pid"]="$date_iso"
    _st_topic["$pid"]="$topic"
    _st_chain["$pid"]="$chain"
  done < <(jq -r '
    (.postinfo // {}) | to_entries[]
    | [.key, (.value.author // ""), (.value.date_orig // ""),
       (.value.date_iso8601 // ""), (.value.topic_id // ""),
       (.value.chain // "")]
    | @tsv
  ' "$1")
}

adapter_meta_save() {
  [ "${#_st_titles[@]}" -eq 0 ] && [ "${#_st_authors[@]}" -eq 0 ] && return 0
  titles_tmp="$(mktemp)"
  postinfo_tmp="$(mktemp)"
  {
    for tid in "${!_st_titles[@]}"; do
      printf '%s\t%s\n' "$tid" "${_st_titles[$tid]}"
    done
  } | jq -R -s '
    split("\n") | map(select(length > 0) | split("\t") |
      {key: .[0], value: .[1]}) | from_entries
  ' > "$titles_tmp"
  {
    for pid in "${!_st_authors[@]}"; do
      printf '%s\t%s\t%s\t%s\t%s\t%s\n' \
        "$pid" "${_st_authors[$pid]}" \
        "${_st_dates_orig[$pid]:-}" "${_st_dates_iso[$pid]:-}" \
        "${_st_topic[$pid]:-}" "${_st_chain[$pid]:-}"
    done
  } | jq -R -s '
    split("\n") | map(select(length > 0) | split("\t") |
      {key: .[0], value: {author: .[1], date_orig: .[2], date_iso8601: .[3],
                          topic_id: .[4], chain: .[5]}})
    | from_entries
  ' > "$postinfo_tmp"
  jq -n --slurpfile t "$titles_tmp" --slurpfile p "$postinfo_tmp" \
    '{titles: $t[0], postinfo: $p[0]}'
  rm -f "$titles_tmp" "$postinfo_tmp"
}

# Walk the board index.html at $1, using the <!--top: ID--> /
# <!--end: ID--> comment pairs as an open/close stream. The stack of
# currently-open ids gives us the path from the topic root down to the
# current post; the bottom of the stack is the topic id. Author/title/
# date for each <!--top--> are read from the trailing
#   <a href="messages/ID.html">TITLE</a> - <b>NAME</b> <i>HH:MM:SS m/d/yy</i>
# fragment that follows the comment on the same logical line.
_st_parse_index() {
  src_file="$1"
  flat_tmp="$(mktemp)"
  LC_ALL=C tr '\n' ' ' < "$src_file" > "$flat_tmp"

  rows_tmp="$(mktemp)"
  python3 -c '
import sys, re
src = open(sys.argv[1], encoding="utf-8", errors="surrogateescape").read()
ROW_RE = re.compile(
    r"<!--top:\s*(?P<id>\d+)\s*-->\s*<li>\s*"
    r"<a\s+href=\"messages/(?P=id)\.html\">(?P<title>[^<]*)</a>"
    r"\s*-\s*<b>(?P<author>[^<]*)</b>\s*<i>(?P<date>[^<]*)</i>",
    re.IGNORECASE,
)
END_RE = re.compile(r"<!--end:\s*(\d+)\s*-->", re.IGNORECASE)
events = []
for m in ROW_RE.finditer(src):
    events.append((m.start(), "open", m.group("id"),
                   m.group("title"), m.group("author"), m.group("date")))
for m in END_RE.finditer(src):
    events.append((m.start(), "close", m.group(1), "", "", ""))
events.sort(key=lambda e: e[0])
stack = []
out = sys.stdout
out.reconfigure(encoding="utf-8", errors="surrogateescape")
for _, kind, pid, title, author, date in events:
    if kind == "open":
        stack.append(pid)
        topic_id = stack[0]
        chain = "_".join(stack)
        out.write("\t".join([pid, topic_id, chain, title, author, date]) + "\n")
    else:
        if stack and stack[-1] == pid:
            stack.pop()
' "$flat_tmp" > "$rows_tmp"

  while IFS=$'\t' read -r pid topic chain title author date_orig date_iso; do
    [ -z "$pid" ] && continue
    _st_topic["$pid"]="$topic"
    _st_chain["$pid"]="$chain"
    _st_authors["$pid"]="$author"
    _st_dates_orig["$pid"]="$date_orig"
    _st_dates_iso["$pid"]="$date_iso"
    [ "$chain" = "$pid" ] && _st_titles["$pid"]="$title"
  done < <(decode_html < "$rows_tmp" | stals_date_to_iso8601)

  rm -f "$flat_tmp" "$rows_tmp"
}

_st_load_index_once() {
  [ "$_st_index_load_attempted" -eq 1 ] && return 0
  _st_index_load_attempted=1

  cached_titles="${#_st_titles[@]}"
  cached_posts="${#_st_authors[@]}"
  if [ "$cached_titles" -gt 0 ] && [ "$cached_posts" -gt 0 ]; then
    echo "Loaded $cached_titles topic title(s) and $cached_posts post info entry(ies) from .metadata cache"
    return 0
  fi

  echo "Loading reply tree from index.html (CDX)..."
  t0="$(date +%s%3N)"
  ts="$(wayback_cdx_list_snapshots "$_ST_INDEX_URL" | tail -1)"
  t1="$(date +%s%3N)"
  echo "  CDX query done ($((t1 - t0)) ms)"
  if [ -z "$ts" ]; then
    echo "  WARN: no index.html capture found; topic tree unknown" >&2
    return 0
  fi

  echo "Fetching index.html @ $ts..."
  t2="$(date +%s%3N)"
  fetch_url="https://web.archive.org/web/${ts}id_/${_ST_INDEX_URL}"
  body_tmp="$(mktemp)"
  code="$(curl -sL --retry 3 --retry-connrefused --connect-timeout 15 \
    -A "${WAYBACK_USER_AGENT:-forum-backupper}" \
    -o "$body_tmp" \
    -w '%{http_code}' \
    --max-time "${WAYBACK_FETCH_TIMEOUT:-60}" \
    "$fetch_url" 2>/dev/null || echo 000)"
  t3="$(date +%s%3N)"
  echo "  Fetch done ($((t3 - t2)) ms)"

  if [ "$code" != "200" ]; then
    echo "  WARN: index.html @ $ts returned HTTP $code" >&2
    rm -f "$body_tmp"
    return 0
  fi

  decode_to_utf8 "$body_tmp"
  _st_parse_index "$body_tmp"
  rm -f "$body_tmp"
  echo "Discovered ${#_st_titles[@]} topic title(s) and ${#_st_authors[@]} post info entry(ies) from index.html @ $ts"
  { [ "${#_st_titles[@]}" -gt 0 ] || [ "${#_st_authors[@]}" -gt 0 ]; } && wayback_meta_mark_dirty
}

topic_dirname_preload() {
  _st_load_index_once
}

topic_dirname() {
  _st_load_index_once
  tid="$1"
  if [ -n "${_st_titles[$tid]:-}" ]; then
    safe_title="$(printf '%s' "${_st_titles[$tid]}" | sanitize_filepath)"
    printf '%s - %s' "$tid" "$safe_title"
  else
    printf '%s' "$tid"
  fi
}
