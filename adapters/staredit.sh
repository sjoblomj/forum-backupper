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

thread_to_json() {
  html="$1"
  thread_id="$2"
  title="$(get_thread_title "$html" "$thread_id")"

  posts_json="$(echo "$html" | LC_ALL=C awk '
    # ── State flags ──────────────────────────────────────────────
    # in_header   : inside <div class="post_header">
    # in_content  : inside <div class="post_content"> up to post_bottom_border

    /class="post_header"/ {
      # flush the previous post (if any) before starting a new one
      if (post_id != "") {
        flush_post()    # TODO: emit one JSON object (see below)
      }
      in_header = 1
      timestamp_orig = ""; timestamp = ""; author = ""; author_id = ""; rank = ""; avatar_url = ""; signature = ""; post_url = ""; post_num = ""; content = ""; in_post_left = 0
    }

    # ── Header field extraction (each on its own line) ───────────
    in_header && /<span>[^<]/ {
      # First plain <span> in the header holds the timestamp
      if (timestamp_orig == "" && match($0, /<span>([^<]+)<\/span>/, m)) {
        timestamp_orig = m[1]
        timestamp = parse_timestamp(timestamp_orig)
      }
    }

    in_header && /class="member"/ {
      if (match($0, /class="member"[^>]*>([^<]+)<\/a>/, m))
        author = m[1]
      if (match($0, /href="\/profile\/([0-9]+)\/"/, m))
        author_id = m[1]
      if (match($0, /src="\/skins\/ranks\/[0-9]+\/([0-9]+)\.png"/, m))
        rank = m[1]
    }

    in_header && /class="right"/ {
      if (match($0, /Post <a href="([^"]+)">#([0-9]+)<\/a>/, m)) {
        post_url = m[1]
        post_num = m[2]
      }
    }

    # ── Post ID sits on the line just after the header closes ─────
    match($0, /id="post_id_([0-9]+)"/, m) {
      post_id  = m[1]
      in_header = 0
    }

    # ── post_left: avatar (first img inside the div) ─────────────
    /class="post_left"/ {
      in_post_left = 1
    }

    in_post_left && /uploads\/avatars/ {
      if (match($0, /src="([^"]+)"/, m))
        avatar_url = m[1]
      in_post_left = 0
    }

    # ── Content collection ────────────────────────────────────────
    /class="post_content"/ {
      in_content = 1
      in_post_left = 0
      next   # skip the opening tag line itself
    }

    in_content && /class="post_bottom_border"/ {
      in_content = 0
      gsub(/([[:space:]]|<br[[:space:]]*\/?>)+$/, "", content)
    }

    in_content {
      gsub(/^[[:space:]]+|[[:space:]]+$/, "")
      content = content $0 "\n"
    }

    /class=\x27signature_container\x27/ {
      if (match($0, /class=\x27signature_container\x27>(.+)<\/div>$/, m))
        signature = m[1]
    }

    END {
      if (post_id != "") flush_post()
    }

    function flush_post() {
      print post_id "\x01" post_num "\x01" post_url \
            "\x01" timestamp_orig "\x01" timestamp \
            "\x01" author "\x01" author_id "\x01" rank "\x01" avatar_url "\x01" signature \
            "\x01" content
      post_id = ""
    }

    function parse_timestamp(ts,    i, months, month_num, parts, date_part, time_part, dp, tp, ap, mon, day, year, hour, min, ampm) {
      split("Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec", months, " ")
      for (i = 1; i <= 12; i++) month_num[months[i]] = i

      split(ts, parts, ",")
      date_part = parts[1]
      time_part = parts[2]

      split(date_part, dp, " ")
      mon  = month_num[dp[1]]
      day  = dp[2] + 0
      year = dp[3] + 0

      gsub(/^[[:space:]]+/, "", time_part)
      split(time_part, tp, ":")
      hour = tp[1] + 0
      split(tp[2], ap, " ")
      min  = ap[1] + 0
      ampm = ap[2]

      if (ampm == "am" && hour == 12) hour = 0
      if (ampm == "pm" && hour != 12) hour += 12

      return sprintf("%04d-%02d-%02dT%02d:%02d:00", year, mon, day, hour, min)
    }
  ' | while IFS=$'\x01' read -r post_id post_num post_url timestamp_orig timestamp author author_id rank avatar_url signature content; do
        # jq handles all JSON string escaping safely
        jq -n \
          --arg pid            "$post_id"        \
          --arg pnum           "$post_num"        \
          --arg purl           "$post_url"        \
          --arg timestamp_orig "$timestamp_orig"  \
          --arg timestamp      "$timestamp"       \
          --arg author         "$author"          \
          --arg author_id      "$author_id"       \
          --arg rank           "$rank"            \
          --arg avatar_url     "$avatar_url"      \
          --arg signature      "$signature"       \
          --arg content        "$content"         \
          '{post: {id:$pid, num:$pnum, url:$purl},
            timestamp: {orig:$timestamp_orig, iso8601:$timestamp},
            author: {name:$author, profile_id:$author_id, rank:$rank, avatar_url:$avatar_url, signature:$signature},
            content: {orig:$content}}'
      done \
    | jq -s '.')"   # collect the stream of objects into an array

  jq -n \
    --arg  tid   "$thread_id" \
    --arg  title "$title"     \
    --argjson posts "$posts_json" \
    '{thread_id:$tid, title:$title, posts:$posts}'
}
