# Fetch loop for the wayback sync flow.
#
# wayback_fetch_pending iterates the in-memory metadata, fetching every
# snapshot whose status is not yet final. Each fetched body is run
# through the adapter's is_broken_page filter. Successful, non-broken
# bodies are stored at
#   $WB_BOARD_DIR/<topic_id>[ - <title>]/<chain-or-0>/<ts>.html
# where the title suffix is whatever the adapter's topic_dirname returns.

WAYBACK_DELAY="${DELAY:-1}"
WAYBACK_DELAY_RETRY="${DELAY_RETRY:-30}"
WAYBACK_MAX_RETRIES="${MAX_RETRIES:-5}"
WAYBACK_USER_AGENT="${WAYBACK_USER_AGENT:-forum-backupper (+https://web.archive.org/)}"
WAYBACK_FETCH_TIMEOUT="${FETCH_TIMEOUT:-60}"
WAYBACK_FLUSH_INTERVAL="${FLUSH_INTERVAL:-5}"

wayback_fetch_pending() {
  total="${#WB_URLS[@]}"
  [ "$total" -eq 0 ] && return 0

  wayback_meta_flush

  i=0
  fetched=0
  fetched_since_flush=0

  while [ "$i" -lt "$total" ]; do
    status="${WB_STATUS[$i]}"
    if wayback_status_is_final "$status"; then
      i=$((i + 1))
      continue
    fi

    url="${WB_URLS[$i]}"
    ts="${WB_TS[$i]}"

    log_tree_line_nonl 1 0 "[$((i + 1))/$total] ${CLR_RED}${url}${CLR_RESET} @ ${CLR_YELLOW}${ts}${CLR_RESET}"

    new_status="$(wayback_fetch_one "$url" "$ts")"
    wayback_meta_set_status "$i" "$new_status"

    case "$new_status" in
      2*)    status_color="$CLR_GREEN" ;;
      3*|4*) status_color="$CLR_GREY" ;;
      *)     status_color="$CLR_RED" ;;
    esac
    printf ' -> %b%s%b\n' "$status_color" "$new_status" "$CLR_RESET"
    fetched=$((fetched + 1))
    fetched_since_flush=$((fetched_since_flush + 1))

    if [ "$fetched_since_flush" -ge "$WAYBACK_FLUSH_INTERVAL" ]; then
      wayback_meta_flush
      fetched_since_flush=0
    fi

    sleep "$WAYBACK_DELAY"
    i=$((i + 1))
  done

  log_tree_line 1 1 "Done: $fetched snapshot(s) processed this run."
}

# Fetch a single snapshot and return the resulting status string on
# stdout. Saves the body to disk on success (unless the broken-page
# filter rejects it, in which case "404" is returned and nothing is
# stored). Retries transient failures up to $WAYBACK_MAX_RETRIES.
wayback_fetch_one() {
  url="$1"
  ts="$2"

  if command -v snapshot_relpath >/dev/null 2>&1; then
    target_file="$WB_BOARD_DIR/$(snapshot_relpath "$url" "$ts")"
    target_dir="$(dirname "$target_file")"
  else
    topic="$(extract_topic_id "$url")"
    chain="$(extract_reply_chain "$url")"
    sub="${chain:-0}"

    topic_dir_name="$(topic_dirname "$topic")"
    target_dir="$WB_BOARD_DIR/$topic_dir_name/$sub"
    target_file="$target_dir/${ts}.html"
  fi

  fetch_url="https://web.archive.org/web/${ts}id_/${url}"

  attempt=0
  while :; do
    attempt=$((attempt + 1))
    body_tmp="$(mktemp)"

    http_code="$(curl -sL \
      -A "$WAYBACK_USER_AGENT" \
      -o "$body_tmp" \
      -w '%{http_code}' \
      --max-time "$WAYBACK_FETCH_TIMEOUT" \
      "$fetch_url" 2>/dev/null)" || http_code=""
    [ -z "$http_code" ] && http_code="000"

    case "$http_code" in
      0*|5*)
        rm -f "$body_tmp"
        if [ "$attempt" -ge "$WAYBACK_MAX_RETRIES" ]; then
          echo "$http_code"
          return 0
        fi
        sleep "$WAYBACK_DELAY_RETRY"
        continue
        ;;
      2*)
        if is_broken_page < "$body_tmp"; then
          rm -f "$body_tmp"
          echo "404"
          return 0
        fi
        ensure_dir "$target_dir"
        mv "$body_tmp" "$target_file"
        echo "$http_code"
        return 0
        ;;
      *)
        rm -f "$body_tmp"
        echo "$http_code"
        return 0
        ;;
    esac
  done
}
