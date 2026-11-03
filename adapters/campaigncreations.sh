get_board_name() {
  board_id="$1"

  url="$(get_board_page_url "$board_id" 1)"
  html="$(fetch_forum_page "$url")" || return 1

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

# Route author avatars under assets/avatars/<profile_id>/ using the
# query-suffixed filename produced by asset_assets_relpath. phpBB's
# download/file.php?avatar=<id>.<ext> form yields a stable basename
# per user without colliding across profiles.
adapter_avatar_target_relpath() {
  local post_id="$1" profile_id="$2" url="$3" basename
  [ -n "$profile_id" ] || return 0
  basename="$(asset_url_filename_with_query "$url")"
  printf 'assets/avatars/%s/%s\n' "$profile_id" "$basename"
}

# Deduplicate this forum's own smileys under assets/smileys/<remainder>:
#   ./images/smilies/grin.gif                            (phpBB)
#   http://www.campaigncreations.org/forum/Smileys/classic/grin.gif (SMF)
# Everything else stays post-local, including smileys hotlinked from
# other sites, whose names could collide with the forum's own.
adapter_image_target_relpath() {
  local post_id="$1" url="$2"
  case "$url" in
    # phpBB renders Unicode emoji as Twemoji images from this CDN.
    //cdn.jsdelivr.net/gh/twitter/twemoji@*/assets/svg/*)
      asset_relpath_after_segment "$url" assets/smileys/twemoji svg || true
      return 0
    ;;
    ./images/smilies/*|images/smilies/*) ;;
    http://campaigncreations.org/forum/*|https://campaigncreations.org/forum/*) ;;
    http://www.campaigncreations.org/forum/*|https://www.campaigncreations.org/forum/*) ;;
    *) return 0 ;;
  esac
  asset_relpath_after_segment "$url" assets/smileys smilies smileys || true
}
