campaigncreations_normalize_text_bytes() {
  cat
}

# Per-post Markdown fixups applied before pandoc.
# Add a case arm here only for posts that need treatment beyond what the
# generic s9e mediaembed rewriter (campaigncreations_strip_s9e_embeds) can
# do — e.g. non-default link text or rewriting surrounding text. The default
# arm is a no-op pass-through.
campaigncreations_pre_markdown_fixes() {
  local post_id="$1"
  case "$post_id" in
    57955)
        sed -e 's|this (<iframe data-s9e-mediaembed="pastebin" allowfullscreen="" loading="lazy" scrolling="" src="//pastebin.com/embed_iframe.php?i=h3ESV50N" style="border:0;height:300px;resize:vertical;width:100%"></iframe>|<a href="https://pastebin.com/embed_iframe.php?i=h3ESV50N">this</a> (|'
    ;;
    61199)
      sed -e 's|<iframe data-s9e-mediaembed="steamstore" allowfullscreen="" loading="lazy" scrolling="no" src="//store.steampowered.com/widget/335670" style="border:0;height:190px;max-width:900px;width:100%"></iframe>|<a href="https://store.steampowered.com/widget/335670">this</a>|'
    ;;
    25262)
      sed -e 's|<div style="text-align:center">Adjustments to any Details are in <span style="text-decoration:underline"><em class="text-italics">italic underline</em></span><em class="text-italics">.</em></div><em class="text-italics">|Adjustments to any Details are in <strong class="text-strong"><em class="text-italics">bold italic</em></strong>.|' \
          -e 's|<span style="text-decoration:underline"><em class="text-italics">and may involve any period between the four years. (You may use time lapse such as "one year later" in your story to pace through the timeline.)</em></span><em class="text-italics">|<strong class="text-strong"><em class="text-italics">and may involve any period between the four years. (You may use time lapse such as "one year later" in your story to pace through the timeline.)</em></strong>|' \
          -e 's|<span style="text-decoration:underline"><em class="text-italics"><strong class="text-strong">The overall project must involve sometime directly related to an occurance within the four years, and may, if you wish, be established by using the Brood War timeline, and may, if you wish, be concluded using the StarCraft II timeline.</strong><em class="text-italics"></em></em></span><em class="text-italics"><em class="text-italics"><br>|<strong class="text-strong"><em class="text-italics">The overall project must involve sometime directly related to an occurance within the four years, and may, if you wish, be established by using the Brood War timeline, and may, if you wish, be concluded using the StarCraft II timeline.</em></strong><br>|' \
          -e 's|<li><em class="text-italics"><em class="text-italics"><em class="text-italics"><em class="text-italics">|<li>|g' \
          -e 's|</em></em></em></em></li>|</li>|g' \
          -e 's|</ul><em class="text-italics"><em class="text-italics"><em class="text-italics"><em class="text-italics"><br>|</ul><br>|' \
          -e 's|</em></em></em></em></div>|</div>|'
    ;;
    25777|25788|8658|51301|1554|18985|48764)  # UI  -> SI
      sed -e 's|<span style="text-decoration:underline"><em class="text-italics">\([^<]*\)</em></span>|<strong class="text-strong"><em class="text-italics">\1</em></strong>|g'
    ;;
    54372|44145|238)         # UI  -> I
      sed -e 's|<span style="text-decoration:underline"><em class="text-italics">\([^<]*\)</em></span>|<em class="text-italics">\1</em>|'
    ;;
    894|2439|35894|1514)     # UIS -> SI
      sed -e 's|<span style="text-decoration:underline"><em class="text-italics"><strong class="text-strong">\([^<]*\)</strong></em></span>|<strong class="text-strong"><em class="text-italics">\1</em></strong>|g'
    ;;
    4203)                    # USI -> SI
      sed -e 's|<span style="text-decoration:underline"><strong class="text-strong"><em class="text-italics">\([^<]*\)</em></strong></span>|<strong class="text-strong"><em class="text-italics">\1</em></strong>|g'
    ;;
    9782|50477|10929|10114)        # SIU -> SI
      sed -e 's|<strong class="text-strong"><em class="text-italics"><span style="text-decoration:underline">\([^<]*\)</span></em></strong>|<strong class="text-strong"><em class="text-italics">\1</em></strong>|g'
    ;;
    66841|23726|23723) # SUI -> SI
      sed -e 's|<strong class="text-strong"><span style="text-decoration:underline"><em class="text-italics">\([^<]*\)</em></span></strong>|<strong class="text-strong"><em class="text-italics">\1</em></strong>|g'
    ;;
    56047)             # IUS -> SI
      sed -e 's|<em class="text-italics"><span style="text-decoration:underline"><strong class="text-strong">\([^<]*\)</strong></span></em>|<strong class="text-strong"><em class="text-italics">\1</em></strong>|g'
    ;;
    8708)              # ISU -> SI
      sed -e 's|<em class="text-italics"><strong class="text-strong"><span style="text-decoration:underline">\([^<]*\)</span></strong></em>|<strong class="text-strong"><em class="text-italics">\1</em></strong>|g'
    ;;
    51209|44153)       # IU -> I
      sed -e 's|<em class="text-italics"><span style="text-decoration:underline">\([^<]*\)</span></em>|<em class="text-italics">\1</em>|g'
    ;;
    54140)       # IU -> SI
      sed -e 's|<em class="text-italics"><span style="text-decoration:underline">\([^<]*\)</span></em>|<strong class="text-strong"><em class="text-italics">\1</em></strong>|g'
    ;;
    10614)
      sed -e 's|<strong class="text-strong"><em class="text-italics"><span style="text-decoration:underline">\([^<]*\)</span></em></strong>|<strong class="text-strong"><em class="text-italics">\1</em></strong>|g' \
          -e 's|<span style="text-decoration:underline"><em class="text-italics"><strong class="text-strong">\([^<]*\)</strong></em></span>|<strong class="text-strong"><em class="text-italics">\1</em></strong>|g'
    ;;
    32441)
      sed -e 's|<span style="text-decoration:underline"><strong class="text-strong">\([^<]*\)</strong></span>|<strong class="text-strong">\1</strong>|g' \
          -e 's|<strong class="text-strong"><span style="text-decoration:underline">\([^<]*\)</span></strong>|<strong class="text-strong">\1</strong>|g'

    ;;
    26793)
      sed -e 's|<marquee><span style="filter:shadow(color=);height:20"><span style="font-size:990%;line-height:116%"><span style="filter: Glow(color={COLOR, strength=2); height:20"><span style="text-decoration:underline"><strong class="text-strong"><em class="text-italics">I</em></strong></span></span></span></span></marquee>|<strong class="text-strong"><em class="text-italics">I</em></strong>|'
    ;;
    63974)
      sed -e 's|<em class="text-italics">"Give the gift of <span style="text-decoration:underline">Overwatch®</span> (Save 40%)"</em>|<em class="text-italics">"Give the gift of <strong class="text-strong">Overwatch®</strong> (Save 40%)"</em>|'
    ;;
    18192)
      sed -e 's|<strong class="text-strong"><em class="text-italics"><span class="abbc3_strike" style="text-decoration:line-through"><span style="text-decoration:underline">***********</span></span></em></strong>|<strong class="text-strong"><em class="text-italics">***********</em></strong>|'
    ;;
    405)
      sed -e 's|<span style="color:blue"><strong class="text-strong"><em class="text-italics"><span style="text-decoration:underline">\([^<]*\)</span></em></strong></span>|<strong class="text-strong"><em class="text-italics">\1</em></strong>|g'
    ;;
    35372)
      sed -e 's|<span class="abbc3_strike" style="text-decoration:line-through"><span style="text-decoration:underline"><em class="text-italics"><strong class="text-strong">Dustin Browder</strong></em></span></span>|<span style="text-decoration:line-through"><em class="text-italics"><strong class="text-strong">Dustin Browder</strong></em></span>|'
    ;;
    34813)
      sed -e 's|<span style="text-decoration:underline">re</span>liable|<strong class="text-strong">re</strong>liable|'
    ;;
    44861)
      sed -e 's|<span style="text-decoration:underline">\([^<]*\)</span>|<strong class="text-strong">\1</strong>|g'
    ;;
    57219)
      sed -e 's|<span style="text-decoration:underline">exclusive, <em class="text-italics"><strong class="text-strong">irrevocable</strong></em>, royalty-free, assignable, sublicensable, unlimited right to use</span>|<em class="text-italics">exclusive, <strong class="text-strong">irrevocable</strong>, royalty-free, assignable, sublicensable, unlimited right to use</em>|' \
          -e 's|<span style="text-decoration:underline">\([^<]*\)</span>|<strong class="text-strong">\1</strong>|g'
    ;;
    55819)
      sed -e 's|<span style="font-size:200%;line-height:116%"><span style="text-decoration:underline"><em class="text-italics">HotS Masochist Edition:  A Preview of Things to Come.</em></span></span>|<h1>HotS Masochist Edition: A Preview of Things to Come.</h1>|'
    ;;
    1557)
      sed -e 's|<strong class="text-strong"><span style="text-decoration:underline">SEGMENT 42a</span></strong><span style="text-decoration:underline"> - AI editing|<h2>SEGMENT 42a - AI editing</h2>|'
    ;;
    53941)
      sed -e 's|<span style="text-decoration:underline"><em class="text-italics"><span style="font-size:150%;line-height:116%"><span style="color:#FF4000">The</span> <span style="color:#00BF40">NOMAD</span> <span style="color:#FF4000">Saga</span> Universe</span></em></span><br>\n<em class="text-italics"><span style="font-size:130%;line-height:116%">Main Campaigns</span></em>|<h2>The NOMAD Saga Universe</h2><br><h3>Main Campaigns</h3><br>|' \
          -e 's|<em class="text-italics"><span style="font-size:130%;line-height:116%">Extended Universe</span></em>|<h3>Extended Universe</h3>|' \
          -e 's|<span style="text-decoration:underline"><em class="text-italics"><span style="font-size:150%;line-height:116%"><span style="color:#80BF40">StarCraft: Gas</span> Universe</span></em></span>|<h2>StarCraft: Gas Universe</h2>|' \
          -e 's|<span style="text-decoration:underline"><em class="text-italics"><span style="font-size:150%;line-height:116%">Standalone Projects</span></em></span>|<h2>Standalone Projects</h2>|' \
          -e 's|<span style="text-decoration:underline"><em class="text-italics"><span style="font-size:150%;line-height:116%">The Archives</span></em></span>|<h2>The Archives</h2>|'
    ;;
    27197)
      sed -e 's|<marquee><span style="filter: Glow(color={COLOR, strength=2); height:20"><span style="text-decoration:underline"><em class="text-italics"><strong class="text-strong"><span style="font-size:990%;line-height:116%">meh</span> </strong> </em></span></span></marquee>  |<strong class="text-strong"><em class="text-italics">meh</em></strong>|'
    ;;
    52345)
      sed -e 's|<span style="text-decoration:underline">and more discussion will grant <em class="text-italics">further</em> points</span>|<em class="text-italics">and more discussion will grant <strong class="text-strong">further</strong> points</em>|' \
          -e 's|<span style="text-decoration:underline">\([^<]*\)</span>|<em class="text-italics">\1</em>|g'
    ;;
    51319)
      sed -e 's|<span style="text-decoration:underline"><em class="text-italics">italic underline</em></span>|<strong class="text-strong"><em class="text-italics">bold italic</em></strong>|' \
          -e 's|<span style="text-decoration:underline"><em class="text-italics">\([^<]*\)</em></span>|<strong class="text-strong"><em class="text-italics">\1</em></strong>|'
    ;;
    51325)
      sed -e 's|<blockquote><div><cite>Campaign Creations wrote:</cite>Contest Ends: July 31st,<em class="text-italics"><span style="text-decoration:underline"> 2011</span></em></div></blockquote>heh <em class="text-italics">edit: dammit, beaten by raynor</em><br>\n<br>\nalso wtf is a prize pac<span style="text-decoration:underline"><em class="text-italics">t</em></span>|<blockquote><cite>Campaign Creations wrote:</cite>Contest Ends: July 31st, <strong class="text-strong">2011</strong></blockquote>heh <em class="text-italics">edit: dammit, beaten by raynor</em><br>\n<br>\nalso wtf is a prize pac<strong class="text-strong"><em class="text-italics">t</em></strong>|'
    ;;
    51326)
      sed -e 's|<blockquote><div><cite>Taeradun wrote:</cite><blockquote><div><cite>Campaign Creations wrote:</cite>Contest Ends: July 31st,<em class="text-italics"><span style="text-decoration:underline"> 2011</span></em></div></blockquote>heh\n</div></blockquote>|<blockquote><cite>Taeradun wrote:</cite><blockquote><cite>Campaign Creations wrote:</cite>Contest Ends: July 31st, <strong class="text-strong">2011</strong></blockquote>heh\n</blockquote>|'
    ;;
    65292)
      sed -e 's|<em class="text-italics">Colorspaces are traps, are traps are <span style="text-decoration:underline">gay</span></em>|<em class="text-italics">Colorspaces are traps, are traps are <strong class="text-strong">gay</strong></em>|'
    ;;
    *)  cat ;;
  esac
}

campaigncreations_image_inclusions() {
  sed -e 's|\[imgwh [0-9]*x[0-9]*\]<*\([^\[>]*\)>*\[/imgwh\]|<img src="\1" />|g' \
      -e 's|\[imgwh [0-9]*x[0-9]*\]<a href="\([^"]*\)" class="postlink">[^<]*</a>\[/imgwh\]|<img src="\1" />|g'
}

# Replace any s9e mediaembed element with a plain <a href="...">link</a>.
# Handles both shapes seen in the source HTML:
#   * <iframe data-s9e-mediaembed="X" ... src="Y" ...></iframe>
#   * <span data-s9e-mediaembed="X" ...><span ...><iframe ... src="Y" ...></iframe></span></span>
# Protocol-relative URLs (//foo) are normalized to https://foo. For YouTube
# embeds the src is rewritten from .../embed/<ID> to .../watch?v=<ID> and the
# link text becomes "YouTube".
campaigncreations_strip_s9e_embeds() {
  LC_ALL=C perl -0pe '
    sub _emit {
      my ($prov, $src) = @_;
      $src = "https:$src" if $src =~ m{^//};
      if ($prov eq "youtube") {
        $src =~ s{^(https?://(?:www\.)?youtube\.com)/embed/(.*)$}{$1/watch?v=$2};
        return qq(<a href="$src">YouTube</a>);
      }
      return qq(<a href="$src">link</a>);
    }
    s{<span\b[^>]*\bdata-s9e-mediaembed="([^"]+)"[^>]*>\s*<span\b[^>]*>\s*<iframe\b[^>]*\bsrc="([^"]+)"[^>]*></iframe>\s*</span>\s*</span>}{_emit($1, $2)}gse;
    s{<iframe\b[^>]*\bdata-s9e-mediaembed="([^"]+)"[^>]*></iframe>}{
      my ($prov, $tag) = ($1, $&);
      my ($src) = $tag =~ /\bsrc="([^"]+)"/;
      defined $src ? _emit($prov, $src) : $tag
    }gse;
  '
}

campaigncreations_strip_blockquote_div_wrapper() {
  # Iterate inside-out so nested quotes unwrap correctly. The tempered
  # subpattern forbids another <blockquote …><div> inside the matched span,
  # ensuring each pass only collapses leaf wrappers; the loop repeats until
  # the outermost wrapper has been stripped.
  LC_ALL=C perl -0pe '
    1 while s{<blockquote(\s[^>]*)?><div>((?:(?!<blockquote(?:\s[^>]*)?><div>).)*?)</div></blockquote>}{<blockquote$1>$2</blockquote>}gs;
  '
}

# Strip <img> attributes that GFM cannot represent (class, width, height).
# When any of these are present pandoc keeps the <img> as raw HTML instead of
# emitting ![alt](src "title"), which also keeps the image out of the
# extracted images list in extract_content_media_json.
campaigncreations_normalize_img_attrs() {
  LC_ALL=C perl -0pe 's{(<img\b[^>]*>)}{ my $t=$1; $t =~ s/\s+(?:class|width|height)="[^"]*"//g; $t }gse'
}

# Simplify <span> wrappers that have no GFM equivalent:
#   * <span style="color:…">…</span>            → unwrap (drop the wrapper)
#   * <span style="text-decoration:underline">…</span>
#                                                → <em>…</em>, unless the
#                                                  content is already italic
#                                                  (i.e. tightly wrapped by
#                                                  <em>…</em> on either side),
#                                                  in which case just unwrap.
# Other span flavours (spoiler-title, abbc3_strike, responsive-hide, the s9e
# mediaembed wrappers, etc.) are left alone.
campaigncreations_simplify_spans() {
  LC_ALL=C perl -0pe '
    s{<em(\s[^>]*)?><span\s+style="text-decoration:underline">(.*?)</span></em>}{<em$1>$2</em>}gs;
    s{<span\s+style="text-decoration:underline">(<em(?:\s[^>]*)?>)(.*?)</em></span>}{$1$2</em>}gs;
    1 while s{<span\s+style="(color:[^"]+|text-decoration:underline)">((?:(?!<span\b).)*?)</span>}{
      my ($style, $content) = ($1, $2);
      $style =~ /^text-decoration:/ ? "<em>$content</em>" : $content
    }gse;
  '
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
          | campaigncreations_image_inclusions \
          | campaigncreations_strip_s9e_embeds \
          | campaigncreations_strip_blockquote_div_wrapper \
          | sed 's/ class="postlink"//g' \
          | campaigncreations_normalize_img_attrs \
          | campaigncreations_simplify_spans \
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
