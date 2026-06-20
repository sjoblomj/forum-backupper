get_board_name() {
  board_id="$1"

  url="$(get_board_page_url "$board_id" 1)"
  html="$(fetch_url "$url")"

  name="$(echo "$html" \
    | tr '\n' ' ' \
    | LC_ALL=C sed -nE 's/.*<h2 class="forum-title"><a [^>]+>([^<]+)<\/a>.*/\1/p' \
    | head -1 \
    | LC_ALL=C sed -E 's/^[[:space:]]+|[[:space:]]+$//')"

  [ -z "$name" ] && name="Board-$board_id"

  echo "$name" | decode_html
}

get_thread_title() {
  html="$1"
  thread_id="$2"

  title="$(echo "$html" \
    | tr '\n' ' ' \
    | LC_ALL=C sed -nE 's/.*<h2 class="topic-title"><a [^>]+>([^<]+)<\/a>.*/\1/p' \
    | head -1 \
    | LC_ALL=C sed -E 's/^[[:space:]]+|[[:space:]]+$//')"

  [ -z "$title" ] && title="Thread-$thread_id"

  echo "$title" | decode_html
}

get_board_page_url() {
  board_id="$1"
  page="$2"

  if [ "$page" -eq 1 ]; then
    echo "${BASE_URL}viewforum.php?f=$board_id"
  else
    echo "${BASE_URL}viewforum.php?f=$board_id&start=$(( ($page - 1) * 20 ))"
  fi
}

parse_threads() {
  html="$(cat)"

  ids="$(echo "$html" \
    | grep -oE 'href="[^"]*[?&]t=[0-9]+[^"]*" class="topictitle"' \
    | grep -oE '[?&]t=[0-9]+' \
    | grep -oE '[0-9]+')"

  [ -z "$ids" ] && return

  datetimes="$(echo "$html" \
    | grep -oE 'title="Go to last post"><time datetime="[^"]+"' \
    | LC_ALL=C sed -E 's/.*datetime="([^"]+)".*/\1/')"

  paste -d'|' <(echo "$ids") <(echo "$datetimes")
}

get_thread_page_url() {
  thread_id="$1"
  page="$2"

  if [ "$page" -eq 1 ]; then
    echo "${BASE_URL}viewtopic.php?t=$thread_id"
  else
    echo "${BASE_URL}viewtopic.php?t=$thread_id&start=$(( ($page - 1) * 15 ))"
  fi
}

parse_board_total_pages() {
  max="$(grep -oE '<li><a class="button" href="[^"]*start=[0-9]+[^"]*" role="button">[0-9]+</a></li>' \
    | grep -oE '>[0-9]+</a>' \
    | grep -oE '[0-9]+' \
    | sort -n \
    | tail -1)"

  echo "${max:-1}"
}

parse_thread_total_pages() {
  grep -oE '<li><a class="button" href="[^"]*start=[0-9]+[^"]*" role="button">[0-9]+</a></li>' \
  | grep -oE '>[0-9]+</a>' \
  | grep -oE '[0-9]+' \
  | sort -n \
  | tail -1 \
  || true
}
