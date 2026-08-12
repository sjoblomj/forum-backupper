CLR_WHITE='\033[1;37m'
CLR_GREY='\033[0;90m'
CLR_RED='\033[0;31m'
CLR_GREEN='\033[0;32m'
CLR_YELLOW='\033[0;33m'
CLR_RESET='\033[0m'

# Prefix inherited by children at each nesting level.
# Set automatically by log_tree_line when printing a connector.
_lvl2_pre=""
_lvl3_pre=""

# Print a tree-formatted line.
#   $1 = nesting level (1, 2 or 3)
#   $2 = is_last (1 if last child, 0 otherwise)
#   remaining args = message (interpreted by printf %b)
log_tree_line() {
  _tl_level="$1"; _tl_last="$2"; shift 2
  if [ "$_tl_last" -eq 1 ]; then
    _tl_conn='└── '; _tl_cont='    '
  else
    _tl_conn='├── '; _tl_cont='│   '
  fi
  case "$_tl_level" in
    1) printf "${_tl_conn}%b\n" "$*";                      _lvl2_pre="$_tl_cont" ;;
    2) printf "${_lvl2_pre}${_tl_conn}%b\n" "$*";          _lvl3_pre="${_lvl2_pre}${_tl_cont}" ;;
    3) printf "${_lvl3_pre}${_tl_conn}%b\n" "$*" ;;
  esac
}

# Same as log_tree_line, but emits no trailing newline so the caller can
# append a suffix (e.g. a result code) to the same line later.
log_tree_line_nonl() {
  _tl_level="$1"; _tl_last="$2"; shift 2
  if [ "$_tl_last" -eq 1 ]; then
    _tl_conn='└── '; _tl_cont='    '
  else
    _tl_conn='├── '; _tl_cont='│   '
  fi
  case "$_tl_level" in
    1) printf "${_tl_conn}%b" "$*";                        _lvl2_pre="$_tl_cont" ;;
    2) printf "${_lvl2_pre}${_tl_conn}%b" "$*";            _lvl3_pre="${_lvl2_pre}${_tl_cont}" ;;
    3) printf "${_lvl3_pre}${_tl_conn}%b" "$*" ;;
  esac
}

# Fetches a URL, retrying a bounded number of times on transient
# problems (timeouts, connection-refused, and the HTTP 408/429/500/
# 502/503/504 codes curl treats as retryable). curl backs off between
# attempts on its own (1s, 2s, 4s, ...) and honors a Retry-After
# response header if the server sends one, so this stays polite rather
# than hammering the server. A failure that survives all retries is
# reported on stderr and the caller still fails via the non-zero exit
# (scripts run with `set -eu`).
fetch_url() {
  url="$1"
  err_file="$(mktemp)"
  curl -sS -L --retry 3 --retry-connrefused --retry-max-time 120 \
    --connect-timeout 15 --max-time 60 "$url" 2>"$err_file"
  rc=$?
  if [ "$rc" -ne 0 ]; then
    printf 'fetch_url: failed to fetch %s after retries (curl exit %d): %s\n' \
      "$url" "$rc" "$(cat "$err_file")" >&2
  fi
  rm -f "$err_file"
  return "$rc"
}

ensure_dir() {
  mkdir -p "$1"
}

# Re-encode the file at $1 to valid UTF-8, in place. Wayback captures of
# late-90s/early-2000s pages are often served without a charset and are
# frequently actually Windows-1252, not UTF-8 (curly quotes, accented
# letters typed straight from a Windows editor); try utf-8 first so
# genuinely UTF-8 pages are left alone, then cp1252, then latin-1 (which
# never fails) as a last resort. This matters beyond display: jq's -R (raw
# string) input mode silently replaces any invalid UTF-8 byte with U+FFFD
# rather than erroring, so anything parsed here that later flows through
# adapter_meta_save's jq pipeline into .metadata would otherwise lose data
# permanently and unrecoverably (unlike page.json, .metadata has no raw
# HTML fallback to re-derive the original byte from later).
decode_to_utf8() {
  python3 -c '
import sys
path = sys.argv[1]
data = open(path, "rb").read()
for enc in ("utf-8", "cp1252"):
    try:
        text = data.decode(enc)
        break
    except UnicodeDecodeError:
        continue
else:
    text = data.decode("latin-1")
open(path, "w", encoding="utf-8").write(text)
' "$1"
}

decode_html() {
  sed -E \
    -e 's/&#0*39;/'"'"'/g' \
    -e 's/&quot;/"/g' \
    -e 's/&#0*34;/"/g' \
    -e 's/&gt;/>/g' \
    -e 's/&#0*62;/>/g' \
    -e 's/&lt;/</g' \
    -e 's/&#0*60;/</g' \
    -e 's/&#0*92;/\\/g' \
    -e 's/&#0*37;/%/g' \
    -e 's/&amp;/\&/g' \
    -e 's/&#0*38;/\&/g'
}

sanitize_filepath() {
  LC_ALL=C tr '/' '-' \
  | LC_ALL=C tr -d '\r' \
  | LC_ALL=C sed -E 's/[<>:"\\|?*]/_/g' \
  | LC_ALL=C tr -c '[:print:]\n' '_'
}

get_metadata_path() {
  echo "$1/.metadata"
}

find_thread_dir() {
  board_dir="$1"
  thread_id="$2"

  find "$board_dir" -mindepth 1 -maxdepth 1 -type d -name "$thread_id - *" | head -1
}

find_board_dir() {
  find "$OUTPUT_DIR" -mindepth 1 -maxdepth 1 -type d -name "$1 - *" | head -1
}

extract_content_media_json() {
  python3 -c '
import json
import re
import sys

text = sys.stdin.read()

image_pattern = re.compile(r"!\[[^\]]*\]\(([^)\s]+)(?:\s+\"[^\"]*\")?\)")
link_pattern = re.compile(r"(?<!\!)\[[^\]]*\]\(([^)\s]+)(?:\s+\"[^\"]*\")?\)")
autolink_pattern = re.compile(r"<(https?://[^>]+)>")

images = list(dict.fromkeys(image_pattern.findall(text)))
links = list(dict.fromkeys(
    link_pattern.findall(text) + autolink_pattern.findall(text)
))

json.dump({"images": images, "links": links}, sys.stdout, ensure_ascii=False)
'
}
