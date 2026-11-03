get_board_name() {
  board_id="$1"

  url="$(get_board_page_url "$board_id" 1)"
  html="$(fetch_forum_page "$url")" || return 1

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

# Route author avatars under assets/avatars/<profile_id>/ using the
# query-suffixed filename produced by asset_assets_relpath.
adapter_avatar_target_relpath() {
  local post_id="$1" profile_id="$2" url="$3" basename
  [ -n "$profile_id" ] || return 0
  basename="$(asset_url_filename_with_query "$url")"
  printf 'assets/avatars/%s/%s\n' "$profile_id" "$basename"
}

# Forum-served images live under /skins/global_images/smilies/ (smiley
# graphics) and /skins/ranks/ (rank icons). Deduplicate each under its
# own assets/ subtree so we do not copy them into every page directory
# that uses them. Other content images fall back to post-local handling,
# including smileys hotlinked from other sites, whose names could collide
# with the forum's own.
adapter_image_target_relpath() {
  local post_id="$1" url="$2" relpath
  case "$url" in
    //*) return 0 ;;
    /*) ;;
    http://staredit.net/*|https://staredit.net/*) ;;
    http://www.staredit.net/*|https://www.staredit.net/*) ;;
    *) return 0 ;;
  esac
  if relpath="$(asset_relpath_after_segment "$url" assets/smileys smileys smilies 2>/dev/null)"; then
    printf '%s\n' "$relpath"
    return 0
  fi
  if relpath="$(asset_relpath_after_segment "$url" assets/ranks ranks 2>/dev/null)"; then
    printf '%s\n' "$relpath"
    return 0
  fi
}
