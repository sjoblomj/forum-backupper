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

fetch_url() {
  url="$1"
  curl -sL "$url"
}

ensure_dir() {
  mkdir -p "$1"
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

metadata_get() {
  key="$1"
  file="$2"

  [ -f "$file" ] || return 0

  grep "^$key=" "$file" 2>/dev/null | cut -d= -f2 || true
}

metadata_set() {
  key="$1"
  value="$2"
  file="$3"
  grep -v "^$key=" "$file" 2>/dev/null > "$file.tmp" || true
  echo "$key=$value" >> "$file.tmp"
  mv "$file.tmp" "$file"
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

images = image_pattern.findall(text)
links = link_pattern.findall(text)

for url in autolink_pattern.findall(text):
    links.append(url)

json.dump({"images": images, "links": links}, sys.stdout, ensure_ascii=False)
'
}
