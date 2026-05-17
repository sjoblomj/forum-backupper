run_sync_mode() {
  for board_id in $BOARDS; do
    sync_board "$board_id"
  done
}

sync_board() {
  board_id="$1"

  ensure_dir "$OUTPUT_DIR"

  board_name="$(get_board_name "$board_id" | sanitize_filepath)"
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

  board_meta="$(get_metadata_path "$board_dir")"
  max_page_seen="$(metadata_get max_page_seen "$board_meta")"
  fully_synced=false; [ -n "$max_page_seen" ] && fully_synced=true
  page=1
  board_total_pages=""

  while :; do
    url="$(get_board_page_url "$board_id" "$page")"

    html="$(fetch_url "$url")"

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
      log_tree_line 1 1 "No threads found on page ${CLR_YELLOW}${page}${CLR_RESET} — stopping"
      break
    fi

    sync_count=0
    skip_ids=""
    while IFS='|' read -r tid activity; do
      stored_tag="$(metadata_get "$tid" "$board_meta")"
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

    while IFS='|' read -r tid activity; do
      existing_dir="$(find_thread_dir "$board_dir" "$tid")"
      if [ -n "$existing_dir" ]; then
        old_name="$(basename "$existing_dir")"
        new_name="$(echo "$old_name" | decode_html | sanitize_filepath)"
        if [ "$old_name" != "$new_name" ]; then
          mv "$existing_dir" "$board_dir/$new_name"
        fi
      fi

      stored_tag="$(metadata_get "$tid" "$board_meta")"
      if [ "$stored_tag" = "$activity" ]; then
        continue
      fi

      child_idx=$((child_idx + 1))
      is_last=0; [ "$child_idx" -eq "$total_children" ] && is_last=1
      sync_thread "$board_dir" "$tid" "$is_last"
      metadata_set "$tid" "$activity" "$board_meta"
    done <<EOF
$threads
EOF

    if $has_skip && $VERBOSE; then
      child_idx=$((child_idx + 1))
      is_last=0; [ "$child_idx" -eq "$total_children" ] && is_last=1
      log_tree_line 1 "$is_last" "${CLR_GREY}Skipping unchanged threads: ${skip_ids}${CLR_RESET}"
    fi

    if $will_stop; then
      log_tree_line 1 1 "No changes on page ${CLR_YELLOW}${page}${CLR_RESET} — stopping"
      break
    fi

    page=$((page + 1))
  done

  new_max="$((page - 1))"
  if [ -n "$max_page_seen" ] && [ "$max_page_seen" -gt "$new_max" ]; then
    new_max="$max_page_seen"
  fi
  metadata_set max_page_seen "$new_max" "$board_meta"
}

sync_thread() {
  board_dir="$1"
  thread_id="$2"
  is_last="$3"

  thread_url="$(get_thread_page_url "$thread_id" 1)"
  html_page1="$(fetch_url "$thread_url")"

  thread_title="$(get_thread_title "$html_page1" "$thread_id" | sanitize_filepath)"
  log_tree_line 1 "$is_last" "Syncing thread ${CLR_RED}${thread_id}${CLR_RESET} - ${CLR_WHITE}${thread_title}${CLR_RESET}"
  thread_desired_dir="$board_dir/$thread_id - $thread_title"

  thread_existing_dir="$(find_thread_dir "$board_dir" "$thread_id")"

  if [ -n "$thread_existing_dir" ]; then
    thread_dir="$thread_existing_dir"

    if [ "$thread_existing_dir" != "$thread_desired_dir" ]; then
      mv "$thread_existing_dir" "$thread_desired_dir"
      thread_dir="$thread_desired_dir"
    fi
  else
    thread_dir="$thread_desired_dir"
    ensure_dir "$thread_dir"
  fi

  meta="$(get_metadata_path "$thread_dir")"
  last_page="$(metadata_get last_page "$meta")"
  [ -z "$last_page" ] && last_page=1

  total_pages="$(echo "$html_page1" | parse_thread_total_pages)"
  [ -z "$total_pages" ] && total_pages=1

  if [ "$last_page" -gt "$total_pages" ]; then
    start_page="$total_pages"
  else
    start_page="$last_page"
  fi

  thread_page="$start_page"
  while [ "$thread_page" -le "$total_pages" ]; do
    is_last_page=0; [ "$thread_page" -eq "$total_pages" ] && is_last_page=1

    if [ "$thread_page" -eq 1 ]; then
      fetch_and_store_thread_page "$thread_dir" "$thread_id" "$thread_page" "$is_last_page" "$html_page1"
    else
      fetch_and_store_thread_page "$thread_dir" "$thread_id" "$thread_page" "$is_last_page"
    fi

    thread_page=$((thread_page + 1))
  done

  metadata_set last_page "$total_pages" "$meta"
}

fetch_and_store_thread_page() {
  thread_dir="$1"
  thread_id="$2"
  thread_page="$3"
  is_last="$4"
  html_override="${5:-}"

  page_dir="$thread_dir/$thread_page"
  page_file="$page_dir/page.html"
  ensure_dir "$page_dir"

  thread_url="$(get_thread_page_url "$thread_id" "$thread_page")"
  log_tree_line 2 "$is_last" "Thread ${CLR_RED}${thread_id}${CLR_RESET} page ${CLR_YELLOW}${thread_page}${CLR_RESET}"

  if [ -n "$html_override" ]; then
    thread_html="$html_override"
  else
    thread_html="$(fetch_url "$thread_url")"
  fi

  tmp_page_file="$(mktemp)"
  printf '%s' "$thread_html" > "$tmp_page_file"

  if [ -f "$page_file" ] && cmp -s "$tmp_page_file" "$page_file"; then
    rm -f "$tmp_page_file"
  else
    mv "$tmp_page_file" "$page_file"
    worklist_add_page_dir "$page_dir"
  fi

  attachments="$(echo "$thread_html" | parse_attachments)"
  missing_att_count="$(count_missing_attachments "$page_dir" "$attachments")"
  download_missing_attachments "$page_dir" "$attachments" "$missing_att_count"
}

count_missing_attachments() {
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

download_missing_attachments() {
  page_dir="$1"
  attachments="$2"
  missing_att_count="$3"

  att_idx=0
  while IFS='|' read -r att_url filename; do
    [ -z "$att_url" ] && continue
    [ -f "$page_dir/$filename" ] && continue
    att_idx=$((att_idx + 1))
    is_last_att=0; [ "$att_idx" -eq "$missing_att_count" ] && is_last_att=1
    log_tree_line 3 "$is_last_att" "Downloading attachment ${CLR_WHITE}${filename}${CLR_RESET}"
    curl -sL "$att_url" -o "$page_dir/$filename"
  done <<EOF
$attachments
EOF
}
