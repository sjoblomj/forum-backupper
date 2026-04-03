fetch() {
  url="$1"
  curl -sL "$url"
}

ensure_dir() {
  mkdir -p "$1"
}

thread_meta_file() {
  echo "$1/.thread_meta"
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

sync_board() {
  board_id="$1"

  board_name="$(get_board_name "$board_id")"
  board_dir="$OUTPUT_DIR/${board_id} - ${board_name}"
  ensure_dir "$board_dir"

  page=1

  while :; do
    url="$(get_board_page_url "$board_id" "$page")"
    echo "Board $board_id page $page"

    html="$(fetch "$url")"

    threads="$(echo "$html" | parse_threads)"

    [ -z "$threads" ] && break

    echo "$threads" | while IFS='|' read -r tid title; do
      sync_thread "$board_dir" "$tid"
    done

    page=$((page + 1))
  done
}

sync_thread() {
  board_dir="$1"
  thread_id="$2"

  thread_dir="$board_dir/$thread_id"
  ensure_dir "$thread_dir"

  meta="$(thread_meta_file "$thread_dir")"
  last_page="$(get_meta last_page "$meta")"
  [ -z "$last_page" ] && last_page=1

  # Always re-fetch last page
  start_page="$last_page"

  url="$(get_thread_page_url "$thread_id" "$start_page")"
  html="$(fetch "$url")"

  total_pages="$(echo "$html" | parse_total_pages)"
  [ -z "$total_pages" ] && total_pages=1

  # If new pages exist, extend range
  end_page="$total_pages"

  page="$start_page"

  while [ "$page" -le "$end_page" ]; do
    fetch_thread_page "$thread_dir" "$thread_id" "$page"
    page=$((page + 1))
  done

  set_meta last_page "$total_pages" "$meta"
}

fetch_thread_page() {
  thread_dir="$1"
  thread_id="$2"
  page="$3"

  page_dir="$thread_dir/$page"
  ensure_dir "$page_dir"

  url="$(get_thread_page_url "$thread_id" "$page")"
  echo "  Thread $thread_id page $page"

  html="$(fetch "$url")"
  echo "$html" > "$page_dir/page.html"

  echo "$html" | parse_attachments | while read -r att; do
    [ -z "$att" ] && continue

    file="$(basename "$att")"
    out="$page_dir/$file"

    [ -f "$out" ] && continue

    echo "    Downloading attachment $file"
    curl -sL "$att" -o "$out"
  done
}
