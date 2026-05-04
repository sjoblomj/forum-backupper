get_board_name() {
  board_id="$1"

  url="$(get_board_page_url "$board_id" 1)"
  html="$(fetch "$url")"

  name="$(echo "$html" \
    | tr '\n' ' ' \
    | LC_ALL=C sed -nE 's/.*<div class="titleBox">[[:space:]]*<[^>]+>[[:space:]]*([^<]+).*/\1/p' \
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
    | LC_ALL=C grep -oE '<div class="titleBox">[[:space:]]*<[^>]+>[[:space:]]*[^<]+' \
    | head -1 \
    | LC_ALL=C sed -E 's#.*<div class="titleBox">[[:space:]]*<[^>]+>[[:space:]]*##' \
    | LC_ALL=C sed -E 's/^[[:space:]]+|[[:space:]]+$//')"

  [ -z "$title" ] && title="Thread-$thread_id"

  echo "$title" | decode_html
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
  tr '\n' ' ' \
  | grep -oE '<a href="/topic/[0-9]+/last/[^"]*"[^>]*>[[:space:]]*[^<]+' \
  | while read -r match; do

      thread_id="$(echo "$match" \
        | grep -oE '/topic/[0-9]+' \
        | grep -oE '[0-9]+')"

      last_tag="$(echo "$match" \
        | sed -E 's#.*>##' \
        | sed -E 's/^[[:space:]]+|[[:space:]]+$//')"

      echo "$thread_id|$last_tag"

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

parse_board_total_pages() {
  max="$(grep -Eo '/forum/[0-9]+/[0-9]+/' \
    | sed -E 's#.*/([0-9]+)/$#\1#' \
    | sort -n \
    | tail -1)"

  echo "${max:-0}" | awk '{print $1 + 1}'
}

parse_thread_total_pages() {
  grep -Eo '/topic/[0-9]+/[0-9]+/' \
  | sed -E 's#.*/([0-9]+)/$#\1#' \
  | sort -n \
  | tail -1 \
  | awk '{print $1 + 1}' \
  || true
}

parse_attachments() {
  LC_ALL=C awk '
    # Detect post start
    match($0, /id="post_id_([0-9]+)"/, m) {
      post_id = m[1]
    }

    # Detect attachment
    match($0, /href="(https:\/\/staredit\.net\/\?downloadAttachment=[0-9]+&key=[0-9]+)"/, u) {
      url = u[1]

      # Extract filename
      if (match($0, />([^<]+)<\/a>/, f)) {
        filename = f[1]

        # sanitize filename
        gsub(/^[ \t]+|[ \t]+$/, "", filename)
        gsub(/\//, "-", filename)
        gsub(/[<>:"\\|?*]/, "_", filename)

        if (post_id != "") {
          print url "|" post_id "-" filename
        }
      }
    }
  '
}

source "$(dirname "${BASH_SOURCE[0]}")/../converters/staredit.sh"
