validator_post_may_be_empty() {
  case "$1" in
    # The post's content div is empty on the forum itself.
    7565) return 0 ;;
    *)    return 1 ;;
  esac
}

validator_page_may_have_no_posts() {
  case "$1" in
    # These board listings have an entry for thread ID 0, but the page saved
    # for it is the forum's "The requested topic does not exist." message.
    */"4 - StarCraft Discussion/0 - Thread-0/1/page.json"|\
    */"47 - StarCraft Mini-Campaign Contest/0 - Thread-0/1/page.json")
      return 0
    ;;
    *)  return 1 ;;
  esac
}

validator_prepare_html_for_post() {
  local post_id="$1"

  case "$post_id" in
    # Add validation-only overrides here when raw .content.orig text would
    # otherwise fail validation even though the produced markdown is acceptable.
    25262|51319)
      validator_prepare_html_for_post_default "$post_id" \
        | sed -e 's|italic underline|bold italic|'
    ;;
    44893)
      # Mirrors the converter's per-post fix in
      # campaigncreations_pre_markdown_fixes: hand-typed bullet markers
      # (* / o / + / #) at the start of each <br>-delimited line are
      # stripped from the raw HTML so the in-order text-segment check
      # does not look for marker prefixes that the converter has
      # rewritten into proper <ul>/<li> nesting.
      validator_prepare_html_for_post_default "$post_id" \
        | LC_ALL=C perl -0pe 's{(<br\s*/?>)\s*[*o+#]\s+}{$1}gs;'
    ;;
    51796)
      # Mirrors the converter's per-post fix in
      # campaigncreations_pre_markdown_fixes: two <img> tags whose src
      # attributes contain garbled URL-encoded BBCode (not real image URLs)
      # are stripped. The converter removes/rewrites them; strip them here
      # so the image-URL check does not go looking for the garbled non-URLs
      # in the produced markdown.
      validator_prepare_html_for_post_default "$post_id" \
        | sed \
            -e 's|<img src="%5B/quote%5D[^>]*>||' \
            -e 's|<img src="%5Bi%5D%5Balign=center%5DZeus%3A[^>]*>||'
    ;;
    38941|38851|34703|38459)
      # Mirrors the converter's per-post fix in
      # campaigncreations_pre_markdown_fixes: leaked BBCode "[li]" /
      # "[/li]" markers (mixed with real <ul>/<li> tags in the original
      # HTML) are stripped so the in-order text-segment check does not
      # look for prefixes like "[li]Hellion" that the converter has
      # already removed.
      validator_prepare_html_for_post_default "$post_id" \
        | sed -e 's|\[/*li\]||g'
    ;;
    25910|56259|28781|23601|23794|24497|24512|25264|58326|24077)
      # Mirrors the converter's per-post fix in
      # campaigncreations_pre_markdown_fixes: standalone "- - - … -<br>"
      # pseudo-rulers (optionally wrapped in <strong class="text-strong">)
      # are rewritten to <hr /><br>. The dash run survives as a text
      # segment ("- - - - -") that the in-order check would otherwise
      # look for in the markdown, where pandoc has already rendered the
      # <hr /> as a horizontal rule. Drop the line entirely so the
      # segment never enters the comparison.
      validator_prepare_html_for_post_default "$post_id" \
        | sed -E '/^(<strong class="text-strong">)?(- ){3,}-? *(<\/strong>)?<br>$/d'
    ;;
    30072|10244|6719|59526|36434|582|47070|1154|65479|65632|65845|66078)
      # Mirrors the converter's per-post fix in
      # campaigncreations_pre_markdown_fixes: contiguous "-----…-<br>"
      # pseudo-rulers (and the bare-line and </div></details>-on-same-
      # line variants) are rewritten to <hr /><br>. The dash run
      # survives as a text segment that the in-order check would
      # otherwise look for in the markdown. Drop the line entirely, or
      # strip just the dashes when there are closing tags on the same
      # line, so the segment never enters the comparison.
      validator_prepare_html_for_post_default "$post_id" \
        | sed -E \
            -e 's|^-{2,}(</div></details>)$|\1|' \
            -e '/^-{2,}<br>$/d' \
            -e '/^-{2,}$/d'
    ;;
    36413|36452|36458)
      # Mirrors the converter's per-post fix in
      # campaigncreations_pre_markdown_fixes
      validator_prepare_html_for_post_default "$post_id" \
        | sed -e 's|dog%5B9%5D|dog|'
    ;;
    54181|54484|54485)
      # Mirrors the converter's per-post fix in
      # campaigncreations_pre_markdown_fixes
      validator_prepare_html_for_post_default "$post_id" \
        | sed -e 's|\[/youtube\]||g'
    ;;
    15617)
      # Mirrors the converter's per-post fix in
      # campaigncreations_pre_markdown_fixes
      validator_prepare_html_for_post_default "$post_id" \
        | sed -e "s|-<br>|N/A<br>|g"
    ;;
    9137)
      # Mirrors the converter's per-post fix in
      # campaigncreations_pre_markdown_fixes: the "3a-" / "3b-" heading
      # elements inline their first bullet as "heading: - item<br>".
      # The converter rewrites these into "<h3>heading</h3><br>item<br>",
      # stripping the "- " prefix. Mirror those rewrites so the in-order
      # text-segment check looks for "Several dynamic cutscenes;" (etc.)
      # rather than "- Several dynamic cutscenes;".
      validator_prepare_html_for_post_default "$post_id" \
        | sed \
            -e 's|<strong class="text-strong"><span style="color:limegreen">\([0-9]*[a-z]*- *\)<strong class="text-strong">\([^<]*\)</strong> *</span> *</strong> *- *\([^<]*\)<br>|<h3>\1\2</h3><br>\3<br>|g' \
            -e 's|<strong class="text-strong"><span style="color:limegreen">\([0-9]*[a-z]*- *\)</strong> *</span> *- *\([^<]*\)<br>|<h3>\1</h3><br>\2<br>|g'
    ;;

    52992|66905)
      # Pandoc (html→gfm) normalises "+" list markers to "-". These posts
      # use "+" as an authorial bullet at the start of a line; the converter
      # post_markdown_fixes escapes the resulting "-" to "\-" so plain text
      # preserves a literal "-". But the validator would look for "+" (from
      # the original HTML) while the plain text has "-". Mirror pandoc's
      # normalisation here: replace a leading "+ " with "- " so the
      # in-order segment check looks for the same "- …" that appears in
      # the plain text.
      validator_prepare_html_for_post_default "$post_id" \
        | sed 's/^+ /- /'
    ;;
    41760)
      # Mirrors the converter's per-post fix in
      # campaigncreations_pre_markdown_fixes
      validator_prepare_html_for_post_default "$post_id" \
        | sed -e "s|'<br>|<br>|"
    ;;
    35656)
      # Mirrors the converter's per-post fix in
      # campaigncreations_pre_markdown_fixes: a hand-typed broken BBCode
      # close ("[/B]" with the leading "[" lost) leaves a literal "/B]"
      # trailing the section title. The converter strips it; mirror the
      # strip here so the in-order text-segment check looks for
      # "D12) Spawn terrain" rather than "D12) Spawn terrain/B]".
      validator_prepare_html_for_post_default "$post_id" \
        | sed -e 's|D12) Spawn terrain/B\]|D12) Spawn terrain|'
    ;;
    26915)
      validator_prepare_html_for_post_default "$post_id" \
        | sed -e 's|\* \* \*||'
    ;;
    41871)
      # Mirrors the converter's per-post fix in
      # campaigncreations_pre_markdown_fixes: a <br> is inserted before the
      # first inline-attachment div that directly follows "screenshots" so that
      # the validator's in-order segment check sees the attachment on its own
      # segment rather than merged with the preceding text.
      validator_prepare_html_for_post_default "$post_id" \
        | sed -e 's|screenshots<div class="inline-attachment"|screenshots<br><div class="inline-attachment"|'
    ;;
    54377)
      # Mirrors the converter's per-post fix in
      # campaigncreations_pre_markdown_fixes: a <br> is inserted after the
      # closing </div> of the inline-attachment that directly precedes "I'm
      # attaching" so that the validator's in-order segment check sees the
      # attachment on its own segment rather than merged with the following text.
      validator_prepare_html_for_post_default "$post_id" \
        | sed -e 's|</div>I'\''m attaching|</div><br>I'\''m attaching|'
    ;;
    918)
      # Mirrors the converter's per-post fix in
      # campaigncreations_pre_markdown_fixes: the malformed list marker
      # "3 (Optional). " is corrected to "3. (Optional) " so pandoc
      # recognises it as an ordered-list continuation. Mirror the same
      # rewrite here so the in-order text-segment check looks for
      # "3. (Optional) You can use StarDraft" rather than the original
      # "3 (Optional). You can use StarDraft".
      validator_prepare_html_for_post_default "$post_id" \
        | sed -e 's|3 (Optional)\. |3. (Optional) |'
    ;;
    20134)
      # Mirrors the converter's post_markdown_fixes for post 20134: item
      # 5's marker "5.What" (no space) is corrected to "5. What" so the
      # in-order text-segment check looks for what the corrected plain
      # text contains.
      validator_prepare_html_for_post_default "$post_id" \
        | sed -e 's/5\.What Protoss/5. What Protoss/'
    ;;
    28006)
      # Mirrors the converter's per-post fix in
      # campaigncreations_pre_markdown_fixes: the dragon slayer list uses
      # zero-padded N) markers (01) through 16)). Strip the leading zero
      # and convert ) to . so the in-order text-segment check looks for
      # N. Name rather than 0N) Name.
      validator_prepare_html_for_post_default "$post_id" \
        | perl -pe 's/\b0*([1-9][0-9]*)\) /$1. /g'
    ;;
    42187)
      # Mirrors the converter's per-post fix in
      # campaigncreations_pre_markdown_fixes: the tracklist uses
      # zero-padded N. markers (01. through 09.). Strip the leading zero
      # so the in-order text-segment check looks for N. Name rather than
      # 0N. Name.
      validator_prepare_html_for_post_default "$post_id" \
        | sed -E 's/0([1-9])\. /\1. /g'
    ;;
    43505)
      # Mirrors the converter's per-post fix in
      # campaigncreations_pre_markdown_fixes: the phpBB cool-face emoji
      # (<img alt="8)">) is replaced with literal "8)" and all N)
      # markers are converted to N. so the in-order text-segment check
      # sees the corrected numbering.
      validator_prepare_html_for_post_default "$post_id" \
        | sed -E \
            -e 's|<img [^>]*alt="8\)"[^>]*>|8)|' \
            -e 's/([0-9]+)\) /\1. /g'
    ;;
    52301)
      # Mirrors the converter's per-post fix in
      # campaigncreations_pre_markdown_fixes: the duplicate 4) is
      # corrected to 5) and all N) markers are converted to N. so the
      # in-order text-segment check sees the corrected numbering.
      validator_prepare_html_for_post_default "$post_id" \
        | sed -E \
            -e 's/4\) Another fix attempt/5) Another fix attempt/' \
            -e 's/([0-9]+)\) /\1. /g'
    ;;
    65733|68669|68672|68673|68679|68680|68681|68925|68928|68929|59470|63306|68688|68691|68694|68695|68752|68761|68815|68882|68904|68916|65199|67579|68649|68805|68879|68891|68900|68902|68903|68905|68909|68913|68914|68915|68917|68922|68924|65198|59879|68648|64679|65260|68811|68813|68814|68816|68817|68819|68836|68866|68873|68876|63305|59468|64036|68650|67580)
      # Mirrors the converter's per-post fix in
      # campaigncreations_pre_markdown_fixes: the "www." is dropped from
      # "www.wos.campaigncreations.org" images and links, so the checks
      # look for the rewritten URLs in the produced markdown.
      validator_prepare_html_for_post_default "$post_id" \
        | sed -e 's|www\.wos\.campaigncreations\.org|wos.campaigncreations.org|g'
    ;;
    *)
      validator_prepare_html_for_post_default "$post_id"
    ;;
  esac \
  | sed -e 's|\[imgwh [0-9]*x[0-9]*\]<a href="\([^"]*\)" class="postlink">[^<]*</a>\[/imgwh\]|<img src="\1" />|g' \
        -e 's|\[imgwh [0-9]*x[0-9]*\]<*\([^\[>]*\)>*\[/imgwh\]|<img src="\1" />|g' \
  | LC_ALL=C perl -0pe '
      # Rewrite the inline-attachment placeholder to the same
      # "[ATTACHMENT: FILENAME]" tombstone the converter emits (see
      # campaigncreations_strip_inline_attachments). Stripping the whole
      # <div> would merge the text on either side into a single
      # in-order segment, which the produced markdown breaks apart with
      # the tombstone in the middle.
      s{<div\s+class="inline-attachment">\s*<!--\s*ia\d+\s*-->\s*([^<]*?)\s*<!--\s*ia\d+\s*-->\s*</div>}{[ATTACHMENT: $1]}gs;
      # Drop the codebox header chrome ("<p>Code: <a ...>Select all</a></p>")
      # and the spoiler-button span ("<span class="spoilbtn" ...>► Show Spoiler
      # </span>"). The converter rewrites the surrounding box into a fenced
      # code block / "**Spoiler:**" + blockquote and intentionally omits the
      # original button labels, so the in-order text-segment check would
      # otherwise look for "Code:" / "► Show Spoiler" text that no longer
      # exists in the produced markdown.
      s{<p>\s*Code:\s*<a\s[^>]*>[^<]*</a>\s*</p>}{}gs;
      s{<span\s+class="spoilbtn"[^>]*>[^<]*</span>}{}gs;
      # Drop the legacy CC dark-blue spoiler box toggle anchor
      # (<a href="#" onclick="return false;">show</a> / hide). The
      # converter unwraps the entire title chrome (see the "legacy"
      # branch of campaigncreations_convert_boxed_content) so neither
      # "show" nor "hide" survives into the markdown.
      s{<a\s+href="#"\s+onclick="return false;">[^<]*</a>}{}gs;
    ' \
  | LC_ALL=C perl -0e '
      local $/; my $s = <STDIN>;
      my (@stack, @kill);
      while ($s =~ m{<div\b[^>]*>|</div>}gc) {
        my ($tag, $start, $end) = ($&, $-[0], $+[0]);
        if ($tag eq "</div>") {
          my $opener = pop @stack;
          next unless $opener;
          push @kill, [$opener->[0], $opener->[1]], [$start, $end] if $opener->[2];
        } else {
          my $is_center = ($tag =~ m{\btext-align:center\b}) ? 1 : 0;
          push @stack, [$start, $end, $is_center];
        }
      }
      for my $k (sort { $b->[0] <=> $a->[0] } @kill) {
        substr($s, $k->[0], $k->[1] - $k->[0]) = "";
      }
      print $s;
    '
}
