CLR_WHITE='\033[1;37m'
CLR_GREY='\033[0;90m'
CLR_RED='\033[0;31m'
CLR_YELLOW='\033[0;33m'
CLR_RESET='\033[0m'

# Prefix inherited by children at each nesting level.
# Set automatically by tree_line when printing a connector.
_lvl2_pre=""
_lvl3_pre=""

# Print a tree-formatted line.
#   $1 = nesting level (1, 2 or 3)
#   $2 = is_last (1 if last child, 0 otherwise)
#   remaining args = message (interpreted by printf %b)
tree_line() {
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

fetch() {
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

sanitize_filename() {
  LC_ALL=C tr '/' '-' \
  | LC_ALL=C tr -d '\r' \
  | LC_ALL=C sed -E 's/[<>:"\\|?*]/_/g' \
  | LC_ALL=C tr -c '[:print:]\n' '_'
}

metadata_file() {
  echo "$1/.metadata"
}

get_meta() {
  key="$1"
  file="$2"

  [ -f "$file" ] || return 0

  grep "^$key=" "$file" 2>/dev/null | cut -d= -f2 || true
}

set_meta() {
  key="$1"
  value="$2"
  file="$3"
  grep -v "^$key=" "$file" 2>/dev/null > "$file.tmp" || true
  echo "$key=$value" >> "$file.tmp"
  mv "$file.tmp" "$file"
}

run_backup() {
  for board_id in $BOARDS; do
    sync_board "$board_id"
  done
}

convert_backup() {
  [ -d "$OUTPUT_DIR" ] || {
    echo "Output dir not found: $OUTPUT_DIR" >&2
    exit 1
  }

  type thread_to_json >/dev/null 2>&1 || {
    echo "Adapter '$ADAPTER' does not define thread_to_json" >&2
    exit 1
  }

  find "$OUTPUT_DIR" -type f -name 'page.html' -print0 \
    | while IFS= read -r -d '' page_file; do
        page_dir="$(dirname "$page_file")"
        thread_dir="$(dirname "$page_dir")"
        thread_name="$(basename "$thread_dir")"
        thread_id="${thread_name%% -*}"
        json_file="$page_dir/page.json"

        printf 'Converting %s\n' "$page_file"
        thread_to_json "$(cat "$page_file")" "$thread_id" > "$json_file"
      done
}

sync_board() {
  board_id="$1"

  ensure_dir "$OUTPUT_DIR"

  board_name="$(get_board_name "$board_id" | sanitize_filename)"
  desired_dir="$OUTPUT_DIR/${board_id} - ${board_name}"

  existing_dir="$(find_board_dir "$board_id")"

  if [ -n "$existing_dir" ]; then
    board_dir="$existing_dir"

    if [ "$existing_dir" != "$desired_dir" ]; then
      printf "Renaming board dir:\n"
      printf "  ${CLR_WHITE}%s${CLR_RESET}\n" "$existing_dir"
      printf -- "-> ${CLR_WHITE}%s${CLR_RESET}\n" "$desired_dir"
      mv "$existing_dir" "$desired_dir"
      board_dir="$desired_dir"
    fi
  else
    board_dir="$desired_dir"
    ensure_dir "$board_dir"
  fi

  board_meta="$(metadata_file "$board_dir")"
  max_page_seen="$(get_meta max_page_seen "$board_meta")"
  fully_synced=false; [ -n "$max_page_seen" ] && fully_synced=true
  page=1
  board_total_pages=""

  while :; do
    url="$(get_board_page_url "$board_id" "$page")"

    html="$(fetch "$url")"

    if [ -z "$board_total_pages" ]; then
      board_total_pages="$(echo "$html" | parse_board_total_pages)"
    fi
    if [ -n "$board_total_pages" ] && [ "$page" -gt "$board_total_pages" ]; then
      break
    fi

    printf "Board ${CLR_RED}%s${CLR_RESET} page ${CLR_YELLOW}%s${CLR_RESET}" "$board_id" "$page"

    threads="$(echo "$html" | parse_threads || true)"

    echo " - threads count: $(printf '%s' "$threads" | awk 'END{print NR}')"

    if [ -z "$threads" ]; then
      tree_line 1 1 "No threads found on page ${CLR_YELLOW}${page}${CLR_RESET} — stopping"
      break
    fi

    # Count how many threads need syncing vs are unchanged
    sync_count=0
    skip_ids=""
    while IFS='|' read -r tid activity; do
      stored_tag="$(get_meta "$tid" "$board_meta")"
      if [ "$stored_tag" = "$activity" ]; then
        skip_ids="${skip_ids:+$skip_ids, }$tid"
      else
        sync_count=$((sync_count + 1))
      fi
    done <<EOF
$threads
EOF

    has_skip=false; [ -n "$skip_ids" ] && has_skip=true
    will_stop=false
    [ "$sync_count" -eq 0 ] && $fully_synced && will_stop=true

    total_children=$sync_count
    $has_skip && total_children=$((total_children + 1))
    $will_stop && total_children=$((total_children + 1))
    child_idx=0

    # Process threads
    while IFS='|' read -r tid activity; do
      # Rename existing dir if name needs updating (e.g. HTML entity decoding)
      existing_dir="$(find_thread_dir "$board_dir" "$tid")"
      if [ -n "$existing_dir" ]; then
        old_name="$(basename "$existing_dir")"
        new_name="$(echo "$old_name" | decode_html | sanitize_filename)"
        if [ "$old_name" != "$new_name" ]; then
          mv "$existing_dir" "$board_dir/$new_name"
        fi
      fi

      stored_tag="$(get_meta "$tid" "$board_meta")"
      if [ "$stored_tag" = "$activity" ]; then
        continue
      fi

      child_idx=$((child_idx + 1))
      is_last=0; [ "$child_idx" -eq "$total_children" ] && is_last=1
      sync_thread "$board_dir" "$tid" "$is_last"
      set_meta "$tid" "$activity" "$board_meta"
    done <<EOF
$threads
EOF

    if $has_skip && $VERBOSE; then
      child_idx=$((child_idx + 1))
      is_last=0; [ "$child_idx" -eq "$total_children" ] && is_last=1
      tree_line 1 "$is_last" "${CLR_GREY}Skipping unchanged threads: ${skip_ids}${CLR_RESET}"
    fi

    if $will_stop; then
      tree_line 1 1 "No changes on page ${CLR_YELLOW}${page}${CLR_RESET} — stopping"
      break
    fi

    page=$((page + 1))
  done

  new_max="$((page - 1))"
  if [ -n "$max_page_seen" ] && [ "$max_page_seen" -gt "$new_max" ]; then
    new_max="$max_page_seen"
  fi
  set_meta max_page_seen "$new_max" "$board_meta"
}

find_thread_dir() {
  board_dir="$1"
  thread_id="$2"

  find "$board_dir" -mindepth 1 -maxdepth 1 -type d -name "$thread_id - *" | head -1
}

find_board_dir() {
  find "$OUTPUT_DIR" -mindepth 1 -maxdepth 1 -type d -name "$1 - *" | head -1
}

sync_thread() {
  board_dir="$1"
  thread_id="$2"
  is_last="$3"

  # Fetch page 1 (needed for title + pagination)
  thread_url="$(get_thread_page_url "$thread_id" 1)"
  html_page1="$(fetch "$thread_url")"

  # Extract title
  thread_title="$(get_thread_title "$html_page1" "$thread_id" | sanitize_filename)"
  tree_line 1 "$is_last" "Syncing thread ${CLR_RED}${thread_id}${CLR_RESET} - ${CLR_WHITE}${thread_title}${CLR_RESET}"
  thread_desired_dir="$board_dir/$thread_id - $thread_title"

  # Find existing directory (by ID only)
  thread_existing_dir="$(find_thread_dir "$board_dir" "$thread_id")"

  if [ -n "$thread_existing_dir" ]; then
    thread_dir="$thread_existing_dir"

    # Rename if title changed
    if [ "$thread_existing_dir" != "$thread_desired_dir" ]; then
      mv "$thread_existing_dir" "$thread_desired_dir"
      thread_dir="$thread_desired_dir"
    fi
  else
    thread_dir="$thread_desired_dir"
    ensure_dir "$thread_dir"
  fi

  # Metadata
  meta="$(metadata_file "$thread_dir")"
  last_page="$(get_meta last_page "$meta")"
  [ -z "$last_page" ] && last_page=1

  # Detect total pages
  total_pages="$(echo "$html_page1" | parse_thread_total_pages)"
  [ -z "$total_pages" ] && total_pages=1

  # Determine start page
  if [ "$last_page" -gt "$total_pages" ]; then
    start_page="$total_pages"
  else
    start_page="$last_page"
  fi

  # Fetch pages
  thread_page="$start_page"
  while [ "$thread_page" -le "$total_pages" ]; do
    is_last_page=0; [ "$thread_page" -eq "$total_pages" ] && is_last_page=1

    if [ "$thread_page" -eq 1 ]; then
      fetch_thread_page "$thread_dir" "$thread_id" "$thread_page" "$is_last_page" "$html_page1"
    else
      fetch_thread_page "$thread_dir" "$thread_id" "$thread_page" "$is_last_page"
    fi

    thread_page=$((thread_page + 1))
  done

  # Save metadata
  set_meta last_page "$total_pages" "$meta"
}

fetch_thread_page() {
  thread_dir="$1"
  thread_id="$2"
  thread_page="$3"
  is_last="$4"
  html_override="${5:-}"

  page_dir="$thread_dir/$thread_page"
  ensure_dir "$page_dir"

  thread_url="$(get_thread_page_url "$thread_id" "$thread_page")"
  tree_line 2 "$is_last" "Thread ${CLR_RED}${thread_id}${CLR_RESET} page ${CLR_YELLOW}${thread_page}${CLR_RESET}"

  if [ -n "$html_override" ]; then
    thread_html="$html_override"
  else
    thread_html="$(fetch "$thread_url")"
  fi

  echo "$thread_html" > "$page_dir/page.html"

  attachments="$(echo "$thread_html" | parse_attachments)"
  new_att_count="$(count_new_attachments "$page_dir" "$attachments")"
  download_new_attachments "$page_dir" "$attachments" "$new_att_count"
}


count_new_attachments() {
  page_dir="$1"
  attachments="$2"

  count=0
  while IFS='|' read -r att_url filename; do
    [ -z "$att_url" ] && continue
    [ -f "$page_dir/$filename" ] && continue
    count=$((count + 1))
  done <<EOF
$attachments
EOF
  echo "$count"
}

download_new_attachments() {
  page_dir="$1"
  attachments="$2"
  new_att_count="$3"

  att_idx=0
  while IFS='|' read -r att_url filename; do
    [ -z "$att_url" ] && continue
    [ -f "$page_dir/$filename" ] && continue
    att_idx=$((att_idx + 1))
    is_last_att=0; [ "$att_idx" -eq "$new_att_count" ] && is_last_att=1
    tree_line 3 "$is_last_att" "Downloading attachment ${CLR_WHITE}${filename}${CLR_RESET}"
    curl -sL "$att_url" -o "$page_dir/$filename"
  done <<EOF
$attachments
EOF
}
