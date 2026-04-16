CLR_WHITE='\033[1;37m'
CLR_GREY='\033[0;90m'
CLR_RED='\033[0;31m'
CLR_YELLOW='\033[0;33m'
CLR_RESET='\033[0m'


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
  tr '/' '-' \
  | tr -d '\r' \
  | sed -E 's/[<>:"\\|?*]/_/g'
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

sync_board() {
  board_id="$1"

  board_name="$(get_board_name "$board_id" | sanitize_filename)"
  desired_dir="$OUTPUT_DIR/${board_id} - ${board_name}"

  existing_dir="$(find_board_dir "$board_id")"

  if [ -n "$existing_dir" ]; then
    board_dir="$existing_dir"

    if [ "$existing_dir" != "$desired_dir" ]; then
      echo "Renaming board dir:"
      echo "  ${CLR_WHITE}$existing_dir${CLR_RESET}"
      echo "-> ${CLR_WHITE}$desired_dir${CLR_RESET}"
      mv "$existing_dir" "$desired_dir"
      board_dir="$desired_dir"
    fi
  else
    board_dir="$desired_dir"
    ensure_dir "$board_dir"
  fi

  board_meta="$(metadata_file "$board_dir")"
  last_board_page="$(get_meta last_board_page "$board_meta")"
  [ -z "$last_board_page" ] && last_board_page=0
  page=1

  while :; do
    url="$(get_board_page_url "$board_id" "$page")"
    printf "Board ${CLR_RED}%s${CLR_RESET} page ${CLR_YELLOW}%s${CLR_RESET}" "$board_id" "$page"

    html="$(fetch "$url")"

    threads="$(echo "$html" | parse_threads || true)"

    echo " - threads count: $(echo "$threads" | wc -l)"

    if [ -z "$threads" ]; then
      printf "\n${CLR_RED}No threads found on page ${CLR_RESET}${CLR_YELLOW}%s${CLR_RESET}${CLR_RED} — stopping${CLR_RESET}\n" "$page"
      break
    fi

    page_has_changes="$board_dir/.page_changes"
    skipped_threads="$board_dir/.skipped_threads"
    rm -f "$page_has_changes" "$skipped_threads"

    echo "$threads" | while IFS='|' read -r tid activity; do
      # Rename existing dir if name needs updating (e.g. HTML entity decoding)
      existing_dir="$(find_thread_dir "$board_dir" "$tid")"
      if [ -n "$existing_dir" ]; then
        old_name="$(basename "$existing_dir")"
        new_name="$(echo "$old_name" | decode_html | sanitize_filename)"
        if [ "$old_name" != "$new_name" ]; then
          echo "  Renaming thread dir:"
          echo "    ${CLR_WHITE}$existing_dir${CLR_RESET}"
          echo " -> ${CLR_WHITE}$board_dir/$new_name${CLR_RESET}"
          mv "$existing_dir" "$board_dir/$new_name"
        fi
      fi

      stored_tag="$(get_meta "$tid" "$board_meta")"
      if [ "$stored_tag" = "$activity" ]; then
        echo "$tid" >> "$skipped_threads"
        continue
      fi

      touch "$page_has_changes"
      sync_thread "$board_dir" "$tid"
      set_meta "$tid" "$activity" "$board_meta"
    done

    if [ -f "$skipped_threads" ]; then
      printf "${CLR_GREY}  Skipping unchanged threads: %s${CLR_RESET}\n" "$(paste -sd',' "$skipped_threads" | sed 's/,/, /g')"
      rm -f "$skipped_threads"
    fi

    if [ ! -f "$page_has_changes" ] && [ "$page" -ge "$last_board_page" ]; then
      printf "No changes on page ${CLR_YELLOW}%s${CLR_RESET} — stopping\n" "$page"
      break
    fi
    rm -f "$page_has_changes"

    page=$((page + 1))
  done

  set_meta last_board_page "$((page - 1))" "$board_meta"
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

  # Fetch page 1 (needed for title + pagination)
  url="$(get_thread_page_url "$thread_id" 1)"
  html_page1="$(fetch "$url")"

  # Extract title
  thread_title="$(get_thread_title "$html_page1" "$thread_id" | sanitize_filename)"
  printf "  Syncing thread ${CLR_RED}%s${CLR_RESET} - ${CLR_WHITE}%s${CLR_RESET}\n" "$thread_id" "$thread_title"
  desired_dir="$board_dir/$thread_id - $thread_title"

  # Find existing directory (by ID only)
  existing_dir="$(find_thread_dir "$board_dir" "$thread_id")"

  if [ -n "$existing_dir" ]; then
    thread_dir="$existing_dir"

    # Rename if title changed
    if [ "$existing_dir" != "$desired_dir" ]; then
      echo "  Renaming thread dir:"
      echo "    ${CLR_WHITE}$existing_dir${CLR_RESET}"
      echo " -> ${CLR_WHITE}$desired_dir${CLR_RESET}"
      mv "$existing_dir" "$desired_dir"
      thread_dir="$desired_dir"
    fi
  else
    thread_dir="$desired_dir"
    ensure_dir "$thread_dir"
  fi

  # Metadata
  meta="$(metadata_file "$thread_dir")"
  last_page="$(get_meta last_page "$meta")"
  [ -z "$last_page" ] && last_page=1

  # Detect total pages
  total_pages="$(echo "$html_page1" | parse_total_pages)"
  [ -z "$total_pages" ] && total_pages=1

  # Determine start page
  if [ "$last_page" -gt "$total_pages" ]; then
    start_page="$total_pages"
  else
    start_page="$last_page"
  fi

  # Fetch pages
  page="$start_page"
  while [ "$page" -le "$total_pages" ]; do

    if [ "$page" -eq 1 ]; then
      fetch_thread_page "$thread_dir" "$thread_id" "$page" "$html_page1"
    else
      fetch_thread_page "$thread_dir" "$thread_id" "$page"
    fi

    page=$((page + 1))
  done

  # Save metadata
  set_meta last_page "$total_pages" "$meta"
}

fetch_thread_page() {
  thread_dir="$1"
  thread_id="$2"
  page="$3"
  html_override="${4:-}"

  page_dir="$thread_dir/$page"
  ensure_dir "$page_dir"

  url="$(get_thread_page_url "$thread_id" "$page")"
  printf "    Thread ${CLR_RED}%s${CLR_RESET} page ${CLR_YELLOW}%s${CLR_RESET}\n" "$thread_id" "$page"

  if [ -n "$html_override" ]; then
    html="$html_override"
  else
    html="$(fetch "$url")"
  fi

  echo "$html" > "$page_dir/page.html"

  echo "$html" | parse_attachments | while IFS='|' read -r url filename; do
    [ -z "$url" ] && continue

    out="$page_dir/$filename"

    [ -f "$out" ] && continue

    printf "      Downloading attachment ${CLR_WHITE}%s${CLR_RESET}\n" "$filename"
    curl -sL "$url" -o "$out"
  done
}
