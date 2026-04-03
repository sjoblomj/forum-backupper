get_board_name() {
  board_id="$1"
  echo "Board-$board_id"
}

get_board_page_url() {
  board_id="$1"
  page="$2"

  if [ "$page" -eq 1 ]; then
    echo "$BASE_URL/forum/$board_id/"
  else
    echo "$BASE_URL/forum/$board_id/$((page-1))/"
  fi
}

parse_threads() {
  grep -Eo '/topic/[0-9]+' \
  | cut -d/ -f3 \
  | grep -E '^[0-9]+$' \
  | sort -u \
  | while read -r id; do
      echo "$id|Thread-$id"
    done
}

get_thread_page_url() {
  thread_id="$1"
  page="$2"

  if [ "$page" -eq 1 ]; then
    echo "$BASE_URL/topic/$thread_id/"
  else
    echo "$BASE_URL/topic/$thread_id/$((page-1))/"
  fi
}

parse_total_pages() {
  grep -Eo 'Page [0-9]+ of [0-9]+' | grep -Eo '[0-9]+$'
}

parse_attachments() {
  grep -Eo 'https://staredit.net/\?downloadAttachment=[0-9]+&key=[0-9]+'
}
