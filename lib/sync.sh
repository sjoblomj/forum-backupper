# A sync carries on past a failed download, but leaves whatever failed
# marked as unfinished so that the next sync retries it. If this many
# downloads fail in a row, the forum is assumed to be down and the sync
# stops early instead of waiting out the retries for every remaining thread.
SYNC_MAX_CONSECUTIVE_FAILURES="${SYNC_MAX_CONSECUTIVE_FAILURES:-5}"
SYNC_FAILURES=""
SYNC_FAILURE_COUNT=0
SYNC_CONSECUTIVE_FAILURES=0
SYNC_ABORTED=false

sync_record_success() {
  SYNC_CONSECUTIVE_FAILURES=0
}

sync_record_failure() {
  SYNC_FAILURES="${SYNC_FAILURES}$1"$'\n'
  SYNC_FAILURE_COUNT=$((SYNC_FAILURE_COUNT + 1))
  SYNC_CONSECUTIVE_FAILURES=$((SYNC_CONSECUTIVE_FAILURES + 1))
  if [ "$SYNC_CONSECUTIVE_FAILURES" -ge "$SYNC_MAX_CONSECUTIVE_FAILURES" ]; then
    SYNC_ABORTED=true
  fi
}

# Prints what failed during the sync, and returns non-zero if anything did.
sync_report_failures() {
  [ "$SYNC_FAILURE_COUNT" -eq 0 ] && return 0

  printf "\n${CLR_RED}%s download(s) failed:${CLR_RESET}\n%s" "$SYNC_FAILURE_COUNT" "$SYNC_FAILURES" >&2
  if $SYNC_ABORTED; then
    printf "Stopped early after %s failures in a row.\n" "$SYNC_CONSECUTIVE_FAILURES" >&2
  fi
  printf "Run --sync again to retry them.\n" >&2
  return 1
}

run_sync_mode() {
  for board_id in $BOARDS; do
    sync_board "$board_id"
    if $SYNC_ABORTED; then
      break
    fi
  done
}

# Finds stored pages that are not real forum pages (see
# forum_page_error_reason) and rewinds each one's thread and board metadata
# so that the next --sync downloads them again. The stored pages stay in
# place until a good copy replaces them. Only threads still listed on their
# board get downloaded again. $1 is "true" to only list the pages.
run_reset_failed_mode() {
  local dry_run="$1" page_file page_dir page_no thread_dir thread_name board_dir reason
  local -A first_failed=()

  while IFS= read -r -d '' page_file; do
    page_dir="$(dirname "$page_file")"
    page_no="$(basename "$page_dir")"
    case "$page_no" in ''|*[!0-9]*) continue ;; esac

    # Discards bash's warning about any null bytes in old pages.
    { reason="$(forum_page_error_reason "$(cat "$page_file")")"; } 2>/dev/null
    [ -n "$reason" ] || continue

    printf '%s: %s\n' "$page_file" "$reason"
    thread_dir="$(dirname "$page_dir")"
    if [ -z "${first_failed[$thread_dir]:-}" ] || [ "$page_no" -lt "${first_failed[$thread_dir]}" ]; then
      first_failed[$thread_dir]="$page_no"
    fi
  done < <(find "$OUTPUT_DIR" -mindepth 4 -maxdepth 4 -type f -name page.html -print0 | sort -z)

  if [ "${#first_failed[@]}" -eq 0 ]; then
    echo "No failed pages found."
    return 0
  fi

  if [ "$dry_run" = "true" ]; then
    echo "Found failed pages in ${#first_failed[@]} thread(s). Nothing was changed."
    return 0
  fi

  for thread_dir in "${!first_failed[@]}"; do
    thread_name="$(basename "$thread_dir")"
    board_dir="$(dirname "$thread_dir")"
    sync_meta_set_last_page "$(get_metadata_path "$thread_dir")" "${first_failed[$thread_dir]}"
    sync_meta_clear_thread_tag "$(get_metadata_path "$board_dir")" "${thread_name%% -*}"
    sync_meta_clear_max_page_seen "$(get_metadata_path "$board_dir")"
  done
  echo "Reset ${#first_failed[@]} thread(s). Run --sync to download them again."
}

sync_board() {
  board_id="$1"

  ensure_dir "$OUTPUT_DIR"

  # Without a real name there is nothing safe to do; a wrong one would
  # rename the board's directory.
  if ! board_name="$(get_board_name "$board_id")"; then
    log_tree_line 1 1 "${CLR_RED}Failed to fetch board ${board_id}${CLR_RESET}"
    sync_record_failure "board $board_id"
    return 0
  fi
  board_name="$(printf '%s\n' "$board_name" | sanitize_filepath)"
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
  max_page_seen="$(sync_meta_get_max_page_seen "$board_meta")"
  fully_synced=false; [ -n "$max_page_seen" ] && fully_synced=true
  page=1
  board_total_pages=""
  # A later sync normally stops at the first board page without changes. A
  # board with unfinished threads must be walked in full instead, as they
  # can be listed further down than that.
  board_complete=true

  while :; do
    if [ -n "$board_total_pages" ] && [ "$page" -gt "$board_total_pages" ]; then
      break
    fi

    url="$(get_board_page_url "$board_id" "$page")"

    board_fetch_status=0
    html="$(fetch_forum_page "$url")" || board_fetch_status=$?
    if [ "$board_fetch_status" -ne 0 ]; then
      # Boards without pagination have no total, so we walk until the end.
      if [ "$board_fetch_status" -eq "$FETCH_RC_GONE" ] && [ "$page" -gt 1 ] && [ -z "$board_total_pages" ]; then
        break
      fi
      log_tree_line 1 1 "${CLR_RED}Failed to fetch board ${board_id} page ${page} — stopping${CLR_RESET}"
      sync_record_failure "board $board_id page $page"
      board_complete=false
      break
    fi
    sync_record_success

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
      # The board said it had this page, so this is an unrecognized error
      # page rather than the end of the board. Page 1 of an empty board is fine.
      if [ "$page" -gt 1 ] && [ -n "$board_total_pages" ]; then
        sync_record_failure "board $board_id page $page (no threads)"
        board_complete=false
      fi
      break
    fi

    sync_count=0
    skip_ids=""
    while IFS='|' read -r tid activity; do
      stored_tag="$(sync_meta_get_thread_tag "$board_meta" "$tid")"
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

      stored_tag="$(sync_meta_get_thread_tag "$board_meta" "$tid")"
      if [ "$stored_tag" = "$activity" ]; then
        continue
      fi

      child_idx=$((child_idx + 1))
      is_last=0; [ "$child_idx" -eq "$total_children" ] && is_last=1
      sync_thread "$board_dir" "$tid" "$is_last"
      if $THREAD_FINISHED; then
        sync_meta_set_thread_tag "$board_meta" "$tid" "$activity"
      else
        board_complete=false
      fi
      if $SYNC_ABORTED; then
        break
      fi
    done <<EOF
$threads
EOF

    if $SYNC_ABORTED; then
      break
    fi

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

  if ! $board_complete; then
    sync_meta_clear_max_page_seen "$board_meta"
    return 0
  fi

  new_max="$((page - 1))"
  if [ -n "$max_page_seen" ] && [ "$max_page_seen" -gt "$new_max" ]; then
    new_max="$max_page_seen"
  fi
  sync_meta_set_max_page_seen "$board_meta" "$new_max"
}

# Sets THREAD_FINISHED to whether the thread needs no further attention.
# This is a variable rather than a return status, since calling a function
# in a condition would turn off `set -e` for everything inside it.
sync_thread() {
  board_dir="$1"
  thread_id="$2"
  is_last="$3"
  THREAD_FINISHED=false

  thread_url="$(get_thread_page_url "$thread_id" 1)"
  thread_fetch_status=0
  html_page1="$(fetch_forum_page "$thread_url")" || thread_fetch_status=$?
  if [ "$thread_fetch_status" -eq "$FETCH_RC_GONE" ]; then
    # Retrying will not bring it back, and anything already stored is kept.
    log_tree_line 1 "$is_last" "${CLR_GREY}Thread ${thread_id} no longer exists — skipping${CLR_RESET}"
    sync_record_success
    THREAD_FINISHED=true
    return 0
  elif [ "$thread_fetch_status" -ne 0 ]; then
    log_tree_line 1 "$is_last" "${CLR_RED}Failed to fetch thread ${thread_id}${CLR_RESET}"
    sync_record_failure "thread $thread_id"
    return 0
  fi
  sync_record_success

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
  last_page="$(sync_meta_get_last_page "$meta")"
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

    if ! $THREAD_PAGE_STORED; then
      log_tree_line 2 "$is_last_page" "${CLR_RED}Failed to fetch thread ${thread_id} page ${thread_page}${CLR_RESET}"
      sync_record_failure "thread $thread_id page $thread_page"
      # The next sync resumes from the page that failed.
      sync_meta_set_last_page "$meta" "$thread_page"
      return 0
    fi

    thread_page=$((thread_page + 1))
  done

  sync_meta_set_last_page "$meta" "$total_pages"
  THREAD_FINISHED=true
}

# Sets THREAD_PAGE_STORED to whether the page was stored; a failed download
# leaves any previously stored copy of the page untouched.
fetch_and_store_thread_page() {
  thread_dir="$1"
  thread_id="$2"
  thread_page="$3"
  is_last="$4"
  html_override="${5:-}"

  page_dir="$thread_dir/$thread_page"
  page_file="$page_dir/page.html"
  THREAD_PAGE_STORED=false

  thread_url="$(get_thread_page_url "$thread_id" "$thread_page")"
  log_tree_line 2 "$is_last" "Thread ${CLR_RED}${thread_id}${CLR_RESET} page ${CLR_YELLOW}${thread_page}${CLR_RESET}"

  if [ -n "$html_override" ]; then
    thread_html="$html_override"
  else
    thread_html="$(fetch_forum_page "$thread_url")" || return 0
  fi

  ensure_dir "$page_dir"
  tmp_page_file="$(mktemp)"
  printf '%s' "$thread_html" > "$tmp_page_file"

  if [ -f "$page_file" ] && cmp -s "$tmp_page_file" "$page_file"; then
    rm -f "$tmp_page_file"
    # An interrupted sync can leave a stored page that was never converted.
    [ -s "$page_dir/page.json" ] || worklist_add_page_dir "$page_dir"
  else
    mv "$tmp_page_file" "$page_file"
    sync_meta_set_fetched_at "$(get_metadata_path "$page_dir")" "$(date +%FT%T%z)"
    worklist_add_page_dir "$page_dir"
  fi
  THREAD_PAGE_STORED=true
}
