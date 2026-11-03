# SMF serves this page when it cannot reach its database. Matches the
# heading rather than the title, as a thread may be titled the same.
adapter_page_error_reason() {
  if printf '%s' "$1" | LC_ALL=C grep -q '<h3>Connection Problems</h3>'; then
    echo 'SMF "Connection Problems" page'
  fi
}

get_board_name() {
  board_id="$1"

  url="$(get_board_page_url "$board_id" 1)"
  html="$(fetch_forum_page "$url")" || return 1

  name="$(echo "$html" \
    | LC_ALL=C sed -nE 's#.*<title>([^<]+)</title>.*#\1#p' \
    | head -1 \
    | LC_ALL=C sed -E 's/^[[:space:]]+|[[:space:]]+$//')"

  [ -z "$name" ] && name="Board-$board_id"

  echo "$name" | decode_html
}

get_thread_title() {
  html="$1"
  thread_id="$2"

  title="$(echo "$html" \
    | LC_ALL=C sed -nE 's#.*<title>([^<]+)</title>.*#\1#p' \
    | head -1 \
    | LC_ALL=C sed -E 's/^[[:space:]]+|[[:space:]]+$//')"

  [ -z "$title" ] && title="Thread-$thread_id"

  echo "$title" | decode_html
}

get_board_page_url() {
  board_id="$1"
  page="$2"

  echo "${BASE_URL}/index.php?board=${board_id}.$(( (page - 1) * 25 ))"
}

get_thread_page_url() {
  thread_id="$1"
  page="$2"

  echo "${BASE_URL}/index.php?topic=${thread_id}.$(( (page - 1) * 15 ))"
}

parse_threads() {
  LC_ALL=C awk '
    /<td class="subject/                                              { in_subject = 1; tid = ""; have_tid = 0 }
    in_subject && tid == "" && match($0, /[?&;]topic=([0-9]+)\./, m)  { tid = m[1] }
    in_subject && /<\/td>/                                            { in_subject = 0; have_tid = 1 }

    /<td class="lastpost/ { in_lastpost = 1; date = "" }
    in_lastpost {
      if (date == "") {
        line = $0
        gsub(/<[^>]*>/, "", line)
        gsub(/&[#a-zA-Z0-9]+;/, "", line)
        gsub(/^[[:space:]]+|[[:space:]]+$/, "", line)
        if (line != "" && line !~ /^by / && line !~ /^Last post/) date = line
      }
      if (/<\/td>/) {
        in_lastpost = 0
        if (have_tid && tid != "" && date != "") print tid "|" date
        tid = ""; date = ""; have_tid = 0
      }
    }
  '
}

parse_board_total_pages() {
  max="$(grep -oE 'class="navPages" href="[^"]*[?&;]board=[0-9]+\.[0-9]+"[^>]*>[0-9]+</a>' \
    | grep -oE '>[0-9]+</a>' \
    | grep -oE '[0-9]+' \
    | sort -n \
    | tail -1)"

  echo "${max:-1}"
}

parse_thread_total_pages() {
  grep -oE 'class="navPages" href="[^"]*[?&;]topic=[0-9]+\.[0-9]+"[^>]*>[0-9]+</a>' \
  | grep -oE '>[0-9]+</a>' \
  | grep -oE '[0-9]+' \
  | sort -n \
  | tail -1 \
  || true
}

# Route every author avatar (SMF dlattach URLs and the occasional
# cross-site URL alike) under assets/avatars/<profile_id>/, keeping the
# query-suffixed sanitized filename produced by asset_assets_relpath.
adapter_avatar_target_relpath() {
  local post_id="$1" profile_id="$2" url="$3" basename
  [ -n "$profile_id" ] || return 0
  basename="$(asset_url_filename_with_query "$url")"
  printf 'assets/avatars/%s/%s\n' "$profile_id" "$basename"
}

# SMF on this forum serves smileys from a fixed host/path. Deduplicate
# them under assets/smileys/<remainder> so the same GIFs are not copied
# into every page directory that uses them. All other content images
# fall back to the default (post-local) handling.
adapter_image_target_relpath() {
  local post_id="$1" url="$2"
  case "$url" in
    http://forum.war2.ru/Smileys/*|https://forum.war2.ru/Smileys/*)
      asset_relpath_after_segment "$url" assets/smileys Smileys
    ;;
  esac
}
