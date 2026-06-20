campaigncreations_normalize_text_bytes() {
  cat
}

# Per-post Markdown fixups applied before pandoc.
# Add a case arm for each post ID that needs special treatment;
# the default arm is a no-op pass-through.
campaigncreations_pre_markdown_fixes() {
  local post_id="$1"
  case "$post_id" in
    *)  cat ;;
  esac
}

# Pipeline filter applied after pandoc on each post's markdown.
campaigncreations_post_markdown_fixes() {
  awk '
    /^<div class="codebox">$/ { print "```"; in_cb=1; saw_code=0; buf=""; next }
    in_cb && /^<\/div>$/      { print "```"; in_cb=0; buf=""; next }
    in_cb && /^    /          { saw_code=1; printf "%s", buf; buf=""; print substr($0,5); next }
    in_cb && saw_code         { buf=buf "\n"; next }
    in_cb                     { next }
    { print }
  '
}

parse_poll() {
  local html="$1"
  local poll_data question total_votes options_json

  poll_data="$(printf '%s' "$html" | LC_ALL=C awk '
    /class="topic_poll"/ { in_poll = 1 }
    in_poll && /class="poll-title"/ {
      if (match($0, /class="poll-title"[^>]*>([^<]+)</, m))
        question = m[1]
    }
    in_poll && /class="poll_total_vote_cnt"/ {
      if (match($0, /class="poll_total_vote_cnt"[^>]*>([0-9]+)</, m))
        total_votes = m[1] + 0
    }
    in_poll && /data-poll-option-id=/ {
      in_row = 1; cur_answer = ""; cur_votes = 0; cur_pct = ""
    }
    in_row && /<dt[^>]*>/ {
      if (match($0, /<dt[^>]*>([^<]*)</, m))
        cur_answer = m[1]
    }
    in_row && /class="pollbar/ {
      if (match($0, /class="pollbar[0-9]+"[^>]*>([0-9]+)</, m))
        cur_votes = m[1] + 0
    }
    in_row && /class="poll_option_percent"/ {
      if (match($0, /class="poll_option_percent"[^>]*>([0-9]+%)</, m))
        cur_pct = m[1]
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", cur_answer)
      if (cur_answer != "") print cur_answer "\x01" cur_votes "\x01" cur_pct
      in_row = 0
    }
    in_poll && /<\/form>/ { in_poll = 0 }
    END {
      if (question != "") print "METADATA\x01" question "\x01" total_votes
    }
  ')"

  question="$(printf '%s' "$poll_data" | grep '^METADATA' | cut -d$'\x01' -f2)"
  [ -z "$question" ] && { echo "null"; return; }
  total_votes="$(printf '%s' "$poll_data" | grep '^METADATA' | cut -d$'\x01' -f3)"

  options_json="$(printf '%s' "$poll_data" | grep -v '^METADATA' | \
    while IFS=$'\x01' read -r answer votes pct; do
      jq -n --arg a "$answer" --argjson v "${votes:-0}" --arg p "$pct" \
        '{answer:$a, votes:$v, percentage:$p}'
    done | jq -s '.')"

  jq -n \
    --arg    q    "$question"         \
    --argjson tv  "${total_votes:-0}" \
    --argjson opts "$options_json"    \
    '{question:$q, total_votes:$tv, options:$opts}'
}

thread_to_json() {
  html="$1"
  thread_id="$2"
  html="$(printf '%s' "$html" | campaigncreations_normalize_text_bytes)"
  title="$(get_thread_title "$html" "$thread_id")"
  poll_json="$(parse_poll "$html")"

  posts_json="$(echo "$html" | LC_ALL=C awk '
    # ── State flags ───────────────────────────────────────────────
    # in_content   : inside <div class="content">, depth-tracked
    # in_signature : inside <div ... class="signature">, depth-tracked

    BEGIN { post_count = 0 }

    # ── New post ──────────────────────────────────────────────────
    match($0, /id="p([0-9]+)" class="post/, m) {
      if (post_id != "") flush_post()
      post_count++
      post_id   = m[1]
      post_num  = post_count
      post_url  = ""; timestamp = ""; timestamp_orig = ""
      author    = ""; author_id = ""; rank = ""; avatar_url = ""; signature = ""
      location  = ""; total_posts = ""
      content   = ""; in_content = 0; content_depth = 0
      in_signature = 0; sig_depth = 0
      edit_count = 0; edit_ts_orig = ""; edit_ts = ""; edit_author = ""; edit_reason = ""
    }

    # ── Avatar ────────────────────────────────────────────────────
    post_id != "" && /class="avatar" src=/ {
      if (avatar_url == "" && match($0, /<img class="avatar" src="([^"]+)"/, m))
        avatar_url = m[1]
    }

    # ── Rank ──────────────────────────────────────────────────────
    post_id != "" && /class="profile-rank"/ {
      if (match($0, /class="profile-rank">([^<]+)</, m))
        rank = m[1]
    }

    # ── Total posts ───────────────────────────────────────────────
    post_id != "" && /class="profile-posts"/ {
      if (match($0, /class="profile-posts"><strong>Posts:<\/strong> ([0-9]+)/, m))
        total_posts = m[1]
    }

    # ── Location ──────────────────────────────────────────────────
    post_id != "" && /profile-phpbb_location/ {
      if (match($0, /profile-phpbb_location[^>]*><strong>Location:<\/strong> (.+)$/, m)) {
        location = m[1]
        sub(/<\/dd>.*$/, "", location)
      }
    }

    # ── Post URL ──────────────────────────────────────────────────
    post_id != "" && /class="unread"/ {
      if (post_url == "" && match($0, /class="unread" href="([^"]+)"/, m))
        post_url = m[1]
    }

    # ── Author, profile ID, timestamps (all on the "by ... time" line) ──
    post_id != "" && /class="username/ && /datetime=/ {
      if (match($0, /class="username[^"]*">([^<]+)<\/a>/, m))
        author = m[1]
      if (match($0, /viewprofile&amp;u=([0-9]+)/, m))
        author_id = m[1]
      if (match($0, /datetime="([^"]+)"/, m))
        timestamp = m[1]
      if (match($0, /<time[^>]*>([^<]+)<\/time>/, m))
        timestamp_orig = m[1]
    }

    # ── Content: open ─────────────────────────────────────────────
    post_id != "" && /class="content"/ && !in_content {
      in_content    = 1
      content_depth = 1
      line = $0
      sub(/^.*class="content">/, "", line)
      content_depth += count_pattern(line, "<div[ >]") - count_pattern(line, "</div>")
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", line)
      if (content_depth <= 0) {
        sub(/<\/div>[^<]*$/, "", line)
        content    = line
        in_content = 0
      } else {
        content = line "\n"
      }
      next
    }

    # ── Content: collect ──────────────────────────────────────────
    in_content {
      line = $0
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", line)
      content_depth += count_pattern(line, "<div[ >]") - count_pattern(line, "</div>")
      if (content_depth <= 0) {
        sub(/<\/div>[^<]*$/, "", line)
        gsub(/^[[:space:]]+|[[:space:]]+$/, "", line)
        if (line != "") content = content line "\n"
        gsub(/([[:space:]]|<br[[:space:]]*\/?>)+$/, "", content)
        in_content = 0
      } else {
        content = content line "\n"
      }
    }

    # ── Edit notice (sibling of content, before next post) ────────
    # The opening <div class="notice"> and the body text live on
    # separate lines, so trigger on the body text directly — that
    # phrase only appears inside the notice div.
    post_id != "" && /Last edited by/ {
      if (match($0, /Last edited by[^<]*<[^>]+>([^<]+)<\/(a|span)>[^<]*on ([A-Za-z]+ [A-Za-z]+ [0-9]+, [0-9]+ [0-9]+:[0-9]+ [ap]m), edited ([0-9]+) time(s)? in total/, m)) {
        edit_author  = m[1]
        edit_ts_orig = m[3]
        edit_count   = m[4] + 0
        edit_ts      = parse_phpbb_timestamp(edit_ts_orig)
      }
    }
    post_id != "" && /Reason:/ && edit_author != "" && edit_reason == "" {
      if (match($0, /Reason: ?([^<]+)</, m)) {
        edit_reason = m[1]
        gsub(/^[[:space:]]+|[[:space:]]+$/, "", edit_reason)
      }
    }

    # ── Signature: open ───────────────────────────────────────────
    post_id != "" && /class="signature"/ && !in_signature {
      in_signature = 1
      sig_depth    = 1
      line = $0
      sub(/^.*class="signature">/, "", line)
      sig_depth += count_pattern(line, "<div[ >]") - count_pattern(line, "</div>")
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", line)
      if (sig_depth <= 0) {
        sub(/<\/div>.*$/, "", line)
        signature    = line
        in_signature = 0
      } else {
        signature = line "\n"
      }
      next
    }

    # ── Signature: collect ────────────────────────────────────────
    in_signature {
      line = $0
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", line)
      sig_depth += count_pattern(line, "<div[ >]") - count_pattern(line, "</div>")
      if (sig_depth <= 0) {
        sub(/<\/div>.*$/, "", line)
        gsub(/^[[:space:]]+|[[:space:]]+$/, "", line)
        if (line != "") signature = signature line
        gsub(/([[:space:]]|<br[[:space:]]*\/?>)+$/, "", signature)
        in_signature = 0
      } else {
        signature = signature line "\n"
      }
    }

    END {
      if (post_id != "") flush_post()
    }

    function flush_post(    safe_content, safe_sig) {
      safe_content = content
      gsub(/\n/, "\x02", safe_content)
      safe_sig = signature
      gsub(/\n/, "\x02", safe_sig)
      print post_id "\x01" post_num "\x01" post_url \
            "\x01" timestamp_orig "\x01" timestamp \
            "\x01" author "\x01" author_id "\x01" rank "\x01" avatar_url "\x01" safe_sig \
            "\x01" location "\x01" total_posts \
            "\x01" safe_content \
            "\x01" edit_count "\x01" edit_ts_orig "\x01" edit_ts "\x01" edit_author "\x01" edit_reason
      post_id = ""
    }

    function parse_phpbb_timestamp(ts,    i, months, month_num, m, mon, day, year, hour, min, ampm) {
      split("Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec", months, " ")
      for (i = 1; i <= 12; i++) month_num[months[i]] = i
      if (!match(ts, /([A-Za-z]+) ([0-9]+), ([0-9]+) ([0-9]+):([0-9]+) ([ap]m)/, m))
        return ""
      mon  = month_num[m[1]]
      day  = m[2] + 0
      year = m[3] + 0
      hour = m[4] + 0
      min  = m[5] + 0
      ampm = m[6]
      if (ampm == "am" && hour == 12) hour = 0
      if (ampm == "pm" && hour != 12) hour += 12
      return sprintf("%04d-%02d-%02dT%02d:%02d:00", year, mon, day, hour, min)
    }

    function count_pattern(str, pat,    n, tmp) {
      n = 0
      tmp = str
      while (match(tmp, pat)) {
        n++
        tmp = substr(tmp, RSTART + RLENGTH)
      }
      return n
    }
  ' | while IFS=$'\x01' read -r post_id post_num post_url timestamp_orig timestamp author author_id rank avatar_url signature location total_posts content edit_count edit_ts_orig edit_ts edit_author edit_reason; do
        content="$(printf '%s' "$content" | tr '\002' '\n')"
        signature="$(printf '%s' "$signature" | tr '\002' '\n')"

        markdown="$(printf '%s' "$content" \
          | campaigncreations_pre_markdown_fixes "$post_id" \
          | sed 's/ class="postlink"//g' \
          | sed 's/ class="postimage"//g' \
          | pandoc --from=html --to=gfm --wrap=none \
          | campaigncreations_post_markdown_fixes)"

        content_media_json="$(printf '%s' "$markdown" | extract_content_media_json)"

        # Use temp files for large fields to avoid ARG_MAX limits
        _cf="$(mktemp)" _mf="$(mktemp)"
        printf '%s' "$content"  > "$_cf"
        printf '%s' "$markdown" > "$_mf"

        jq -n \
          --arg pid            "$post_id"         \
          --arg pnum           "$post_num"        \
          --arg purl           "$post_url"        \
          --arg timestamp_orig "$timestamp_orig"  \
          --arg timestamp      "$timestamp"       \
          --arg author         "$author"          \
          --arg author_id      "$author_id"       \
          --arg rank           "$rank"            \
          --arg avatar_url     "$avatar_url"      \
          --arg signature      "$signature"       \
          --arg location       "$location"        \
          --arg total_posts    "$total_posts"     \
          --rawfile content    "$_cf"             \
          --rawfile markdown   "$_mf"             \
          --arg edit_count     "$edit_count"      \
          --arg edit_ts_orig   "$edit_ts_orig"    \
          --arg edit_ts        "$edit_ts"         \
          --arg edit_author    "$edit_author"     \
          --arg edit_reason    "$edit_reason"     \
          --argjson content_media "$content_media_json" \
          '{post: {id:$pid, num:$pnum, url:$purl},
            timestamp: {orig:$timestamp_orig, iso8601:$timestamp},
            author: {name:$author, profile_id:$author_id, rank:$rank, avatar_url:$avatar_url,
                     location:$location, total_posts:$total_posts, signature:$signature},
            content: {orig:$content, markdown:$markdown, images:$content_media.images, links:$content_media.links,
              edited: (if $edit_author != "" then {count: ($edit_count | tonumber), timestamp: {orig: $edit_ts_orig, iso8601: $edit_ts}, editor: $edit_author, reason: (if $edit_reason != "" then $edit_reason else null end)} else null end)}}'

        rm -f "$_cf" "$_mf"
      done \
    | jq -s '.')"

  jq -n \
    --arg    tid   "$thread_id" \
    --arg    title "$title"     \
    --argjson poll "$poll_json" \
    '{thread_id:$tid, title:$title, poll:$poll, posts: input}' <<< "$posts_json"
}
