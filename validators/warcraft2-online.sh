# Strips the plain-text "Quote" header chrome (and matching footer)
# and the "Code: [Select]" code-header chrome from the validator's
# view of the raw post HTML, mirroring the converter's
# warcraft2_online_strip_quote_chrome / warcraft2_online_rewrite_code_blocks
# steps. Without this the in-order text-segment check in
# validate_html_to_markdown_files would look for "Quote" / "Code:" /
# "[Select]" words that the converter has intentionally dropped. The
# linked "Quote from: NAME" variant is left intact here because the
# converter turns it into a <p><a>…</a></p> that keeps the link text
# in the rendered markdown. The "no '<'" character class is widened to
# also accept <br /> tags in the header text, and a second footer rule
# handles a truncated "<div class="quotefooter"><div class="botslice_
# quote"></div>" (missing outer </div>) at the very end of post
# content, mirroring warcraft2_online_strip_quote_chrome.
#
# The "i=TOKEN" rule strips the stray share-link tracking text (see
# warcraft2_online_rewrite_youtube_embeds in converters/warcraft2-online.sh
# for the full explanation) that SMF leaves right after a YouTube embed,
# mirroring the converter dropping the same text when it rewrites the
# embed to a plain link.
validator_prepare_html_for_post_default() {
  local post_id="${1:-}"
  sed -E '
    s#<div class="quoteheader"><div class="topslice_quote">([^<]|<br[[:space:]]*/?>)*</div></div>##g
    s#<div class="quotefooter"><div class="botslice_quote">[[:space:]]*</div></div>##g
    s#<div class="quotefooter"><div class="botslice_quote">[[:space:]]*</div>$##
    s#<div class="codeheader">Code: <a [^>]*>\[Select\]</a></div>##g
    s#(</iframe></div></div>)i=[A-Za-z0-9_-]{6,20}#\1#g
    s#!(<a)#! \1#g
    s#<a href="([^"]*\([^"]*)"[^>]*>([^<]*)</a>\)#<a href="\1)">\2)</a>#g
    s|<a href="http://\[tweet" class="bbc_link" target="_blank" rel="noopener noreferrer">([0-9]+)\[/tweet\]\]</a>|<a href="https://twitter.com/i/web/status/\1">https://twitter.com/i/web/status/\1</a>|g
    s|<a href="http://\[tweet" class="bbc_link" target="_blank" rel="noopener noreferrer">([0-9]+)|<a href="https://twitter.com/i/web/status/\1">\1|g
    s|Invalid Tweet ID\[/url\]||g
  '
}

validator_prepare_html_for_post() {
  local post_id="$1"

  case "$post_id" in
    # Add validation-only overrides here when raw .content.orig text would
    # otherwise fail validation even though the produced markdown is acceptable.
    #
    # Example shape:
    # 12345)
    #   validator_prepare_html_for_post_default "$post_id" \
    #   | sed -e 's|old raw-html fragment|expected validation text|g'
    # ;;
    60)
      # Mirrors the converter's per-post strip: a YouTube playlist
      # embed's "list=" ID is truncated by SMF's embed BBCode parsing,
      # leaving the tail of the ID ("QguZw") as a stray text node
      # directly after the yt-wrapper div.
      validator_prepare_html_for_post_default "$post_id" \
        | sed -e 's|</div></div>QguZw<br />|</div></div><br />|'
    ;;
    101478)
      # Mirrors the converter's per-post strip: a stray "[/url" BBCode
      # tail was authored inside the href value of a dropbox link, so
      # HTMLParser would otherwise extract the URL with the tail glued on.
      validator_prepare_html_for_post_default "$post_id" \
        | sed -e 's|\[/url||g'
    ;;
    101615)
      # Mirrors the converter's per-post strip: a stray
      # "[url=http://Provincal Bloodshed.pud" BBCode head was authored
      # inside the href value of a dropbox link.
      validator_prepare_html_for_post_default "$post_id" \
        | sed -e 's|\[url=http://Provincal Bloodshed.pud||g'
    ;;
    43235)
      # Mirrors the converter's per-post strip: a stray "[/b]" BBCode
      # tail was authored inside the src value of an <img> tag.
      validator_prepare_html_for_post_default "$post_id" \
        | sed -e 's|\[/b\]||g'
    ;;
    56130)
      # Mirrors the converter's per-post rewrite: a malformed <img>
      # had a second image's "[img]http://…RJ4DcAe.jpg" glued inside
      # the first src and a duplicate "/img]" tail, both of which
      # would surface as a stray text segment and as a broken extracted
      # image URL.
      validator_prepare_html_for_post_default "$post_id" \
        | sed -e 's|<img src=\"http://i.imgur.com/SF264Hu.jpg/img\]<br /><br />\[img\]http://i.imgur.com/RJ4DcAe.jpg\" alt=\"\" class=\"bbc_img\" />|<img src=\"http://i.imgur.com/SF264Hu.jpg\" alt=\"\" class=\"bbc_img\" /><br /><br /><img src=\"http://i.imgur.com/RJ4DcAe.jpg\" alt=\"\" class=\"bbc_img\" />|'
    ;;
    55892)
      # Mirrors the converter's per-post rewrite: two <img> tags each
      # carry a "[img]http://" prefix inside src and a trailing "[/img]"
      # text after the tag.
      validator_prepare_html_for_post_default "$post_id" \
        | sed -e 's|<img src="http://\[img\]http://i.imgur.com/4BYRSrC.jpg" alt="" class="bbc_img" />\[/img\]<br /><br /><img src="http://\[img\]http://i.imgur.com/2WIRYBV.jpg" alt="" class="bbc_img" />\[/img\]|<img src="http://i.imgur.com/4BYRSrC.jpg" alt="" class="bbc_img" /><br /><br /><img src="http://i.imgur.com/2WIRYBV.jpg" alt="" class="bbc_img" />|'
    ;;
    56000|57729)
      # Mirrors the converter's per-post rewrite: an <img> carries a
      # "[img]http://" prefix inside src and a trailing "[/img]" tail.
      validator_prepare_html_for_post_default "$post_id" \
        | sed -e 's|<img src="http://\[img\]http://i.imgur.com/98RSQ1J.jpg" alt="" class="bbc_img" />\[/img\]|<img src="http://i.imgur.com/98RSQ1J.jpg" alt="" class="bbc_img" />|'
    ;;
    82507|82508|82509|82510|82511)
      # Mirrors the converter's per-post rewrite: a stray
      # "[url=…]…[/url]" BBCode was authored inside the src value of
      # an <img> tag, so the extracted image URL would otherwise be
      # the malformed BBCode-wrapped form.
      validator_prepare_html_for_post_default "$post_id" \
        | sed -e 's|<img src="http://\[url=https://www.noelshack.com/2019-33-5-1565933950-correct-version-for-polish.png\]https://www.noelshack.com/2019-33-5-1565933950-correct-version-for-polish.png\[/url\]" alt="" class="bbc_img" />|<img src="https://www.noelshack.com/2019-33-5-1565933950-correct-version-for-polish.png" alt="" class="bbc_img" />|g'
    ;;
    43126)
      # Mirrors the converter's per-post strip: a trailing "]" was
      # authored inside the src value of an <img> tag.
      validator_prepare_html_for_post_default "$post_id" \
        | sed -e 's|<img src="http://i65.tinypic.com/2eb4i6u.jpg\]" alt="" class="bbc_img" />|<img src="http://i65.tinypic.com/2eb4i6u.jpg" alt="" class="bbc_img" />|'
    ;;
    37285)
      # Mirrors the converter's per-post rewrite: the image URL was
      # duplicated inside the src value, separated by a stray "]".
      validator_prepare_html_for_post_default "$post_id" \
        | sed -e 's|<img src="http://i68.tinypic.com/28but1k.jpg\]http://i68.tinypic.com/28but1k.jpg" alt="" class="bbc_img" />|<img src="http://i68.tinypic.com/28but1k.jpg" alt="" class="bbc_img" />|'
    ;;
    97011|96218|96229)
      # Mirrors the converter's per-post fix: SMF's "8 )" anti-smiley
      # space is collapsed back to "8)" and "N)" markers are rewritten
      # to "N." so the in-order segment search sees the same numbering
      # as the rendered markdown.
      validator_prepare_html_for_post_default "$post_id" \
        | sed -e 's|>8 ) |>8) |' \
        | sed -E 's|>([0-9]+)\) |>\1. |g'
    ;;
    74589)
      # Mirrors the converter's per-post fix: the missing "8)" list
      # marker (source text is "8 Change PIN") is restored so the
      # in-order segment search sees the same numbering as the
      # rendered markdown.
      validator_prepare_html_for_post_default "$post_id" \
        | sed -e 's|8 Change PIN|8) Change PIN|'
    ;;
    51205)
      # Mirrors the converter's per-post replacement: a leading "+ "
      # in plain text is rewritten to "plus " so the segment check
      # does not look for the original "+" prefix.
      validator_prepare_html_for_post_default "$post_id" \
        | sed -e 's|+ some other cool covers on YT too|plus some other cool covers on YT too|'
    ;;
    103146|103147|107369)
      # Mirrors the converter's per-post replacement: a "[<span …>√</span>]"
      # BBCode-coloured check marker is rewritten to literal "[x]" / "[v]"
      # so the segment check does not look for the Unicode "√" that the
      # produced markdown no longer contains.
      validator_prepare_html_for_post_default "$post_id" \
        | sed -e 's|\[<span style=\"color: red;\" *class=\"bbc_color\"><sup>√</sup></span>\]|[x]|g' \
              -e 's|\[<span style=\"color: blue;\" class=\"bbc_color\"><sup>√</sup></span>\]|[v]|g'
    ;;
    47934)
      # Mirrors the converter's per-post rewrite: the source href contained
      # literal spaces ("Warcraft II:Battle.net Edition") that pandoc would
      # otherwise emit URL-encoded as "Warcraft%20II:Battle.net%20Edition";
      # the canonical Wikipedia path uses underscores instead, and the
      # rewrite to that form lets the link-URL check see the same href in
      # both the prepared HTML and the produced markdown.
      validator_prepare_html_for_post_default "$post_id" \
        | sed -e 's|https://en.wikipedia.org/wiki/Warcraft II:Battle.net Edition|https://en.wikipedia.org/wiki/Warcraft_II:_Battle.net_Edition|g'
    ;;
    102256|102257|103546)
      # Mirrors the converter's per-post rewrite: broken BBCode
      # ("[member=3431]dannyldd[/member]") was interleaved with an
      # HTML <a> tag and a stray nested <a href="…?action=profile;u=3431">
      # mention, leaving "dannyldd[/member]]http://www.youtube.com/" text
      # in the source. The converter collapses the whole tangle to a
      # single <a href="http://www.youtube.com/@dannyldd">…</a>; mirror
      # that here so the segment/URL checks see the same shape.
      validator_prepare_html_for_post_default "$post_id" \
        | sed -E 's|<a href="http://www\.youtube\.com/\[member=3431" class="bbc_link" target="_blank" rel="noopener noreferrer">dannyldd\[/member\]\]http://www\.youtube\.com/<a href="https://forum\.warcraft2\.online/index\.php\?(PHPSESSID=[A-Za-z0-9]+&amp;)?action=profile;u=3431" class="mention">@dannyldd</a></a>|<a href="http://www.youtube.com/@dannyldd" class="bbc_link" target="_blank" rel="noopener noreferrer">http://www.youtube.com/@dannyldd</a>|g'
    ;;
    40702)
      # Mirrors the converter's per-post fix: a duplicated "5." list
      # marker was renumbered to "6." so the markdown reads 1..6; do
      # the same on the validation side so the segment search finds
      # the renumbered line.
      validator_prepare_html_for_post_default "$post_id" \
        | sed -e 's|5. Controller for the slot|6. Controller for the slot|'
    ;;
    48047)
      # Mirrors the converter's per-post rewrite (see the matching case in
      # converters/warcraft2-online.sh): the source has an outer
      # <em>...</em> wrapping a sentence that itself contains a nested
      # <em>via the server</em>, plus a literal "*theoretically*" written
      # as plain text (not a tag) inside that sentence. Left as-is, the
      # directly-nested <em> would trigger normalize_underline_to_bold_italic's
      # nesting warning. The converter instead drops the outer <em> and
      # turns the literal asterisks into their own <em>theoretically</em>,
      # so "theoretically" ends up delimited by a real emphasis tag rather
      # than literal asterisk characters. Mirror that here so the in-order
      # segment search looks for "theoretically" as its own HTML text
      # segment instead of the literal "*theoretically*" string.
      validator_prepare_html_for_post_default "$post_id" \
        | sed -e 's|<em>This <strong>could</strong> \*theoretically\*|This <strong>could</strong> <em>theoretically</em>|' \
              -e 's|joining player.</em>|joining player.|'
    ;;
    91759)
      # This post is deliberately excluded from the converter's
      # warcraft2_online_fix_ordered_list_numbering (its numbering is a
      # "Top 10" countdown, 10 down to 1, not a conversion artifact), so
      # the markdown keeps the original descending digits. A markdown
      # reader takes only the *first* item's number as the list start and
      # then auto-increments, so the rendered plain text counts 10..19
      # instead. Apply the same renumbering here so the in-order segment
      # search looks for the numbers the rendered markdown actually has.
      validator_prepare_html_for_post_default "$post_id" \
        | sed -e 's|<br />9) |<br />11) |g' \
              -e 's|<br />8\.) |<br />12) |g' \
              -e 's|<br />7) |<br />13) |g' \
              -e 's|<br />6) |<br />14) |g' \
              -e 's|<br />5) |<br />15) |g' \
              -e 's|<br />4) |<br />16) |g' \
              -e 's|<br />3) |<br />17) |g' \
              -e 's|<br />2) |<br />18) |g' \
              -e 's|<br />1) |<br />19) |g'
    ;;
    94006)
      # Excluded from warcraft2_online_fix_ordered_list_numbering: the
      # author themselves typed two changelog items out of order
      # ("… 4) 6) 7) 5)"), which is not a conversion artifact, so the
      # markdown keeps those digits. A markdown reader renumbers the run
      # consecutively from the first item, so the rendered plain text
      # reads 5) 6) 7) in positional order. Mirror that here.
      validator_prepare_html_for_post_default "$post_id" \
        | sed -e 's|<br />6) Hadgar|<br />5) Hadgar|' \
              -e 's|<br />7) Teron|<br />6) Teron|' \
              -e 's|<br />5) Added|<br />7) Added|'
    ;;
    94603)
      # Excluded from warcraft2_online_fix_ordered_list_numbering for the
      # same reason as 94006: the author swapped two adjacent changelog
      # numbers ("1) 3) 2)"), so the rendered plain text renumbers them
      # to 1) 2) 3) in positional order. Mirror that here.
      validator_prepare_html_for_post_default "$post_id" \
        | sed -e 's|<br />3) fixed some grapfical bug|<br />2) fixed some grapfical bug|' \
              -e 's|<br />2) fixed some other bugs|<br />3) fixed some other bugs|'
    ;;
    8866|8949)
      # Works around a pandoc plain-text rendering quirk: an escaped
      # underscore in "industrial_complex" that sits immediately after
      # a link with no separating space is not correctly unescaped by
      # `pandoc --to=plain`, so it renders as "industrial\_complex"
      # (with a literal backslash) in the generated markdown's plain
      # text. Insert the same backslash here so the in-order segment
      # search finds the literal escaped form.
      validator_prepare_html_for_post_default "$post_id" \
        | sed -e 's|industrial_complex|industrial\\_complex|'
    ;;
    66715)
      # Works around the same pandoc plain-text rendering quirk as
      # 8866/8949: an escaped backtick in "yah`mon" that sits
      # immediately after a link with no separating space is not
      # correctly unescaped, so the caption text following each
      # rewritten video link renders as "yah\`mon" (with a literal
      # backslash) in the generated markdown's plain text. Insert the
      # same backslash here, but only for the post-link occurrences
      # (those following "</div>"); the pre-link occurrences render
      # without a backslash and must stay untouched.
      validator_prepare_html_for_post_default "$post_id" \
        | sed -E 's#(</div>ViRuZ [0-9]+ v yah)`(mon)#\1\\`\2#g'
    ;;
    103575)
      # Mirrors the converter's per-post rewrite: each YouTube link was
      # authored as "https:// <a href=\"http://www.youtube\">www.youtube</a>. com/watch?v=ID"
      # (with stray spaces added by the forum to defeat URL detection).
      # The converter rebuilds these into proper <a>-wrapped URLs and
      # drops the explanatory "This forum screw the links up…" sentence;
      # mirror both so the segment search does not look for the stray
      # ". com/watch?v=ID" tails or the dropped sentence.
      validator_prepare_html_for_post_default "$post_id" \
        | sed -e 's|https:// <a href="http://www.youtube" class="bbc_link" target="_blank" rel="noopener noreferrer">www.youtube</a>. com/watch?v=\([^<]*\)<br />|<a href="https://www.youtube.com/watch?v?=\1" class="bbc_link" target="_blank" rel="noopener noreferrer">https://www.youtube.com/watch?v?=\1</a><br />|g' \
            -e 's|This forum screw the links up to Youtube, so need to remove empty space for .com and www<br />||'
    ;;
    42291)
      # Mirrors the converter's per-post strip: a stray "[/url" BBCode
      # tail was authored inside the href value, so the URL collector
      # would otherwise extract the malformed 'http://wap52[/url' href.
      validator_prepare_html_for_post_default "$post_id" \
        | sed -e 's|<a href="http://wap52\[/url" class="bbc_link" target="_blank" rel="noopener noreferrer">||'
    ;;
    65435)
      # Mirrors the converter's per-post strip: SMF misclassified a
      # plain forum URL as an email address ("bbc_email"), giving it a
      # "mailto:" href prefix. The converter drops the bogus prefix so
      # the link renders as a normal URL; mirror that here so the URL
      # collector extracts the same href the generated markdown
      # actually contains.
      validator_prepare_html_for_post_default "$post_id" \
        | sed -e 's|mailto:||'
    ;;
    6185|6188)
      # Mirrors the converter's per-post rewrite: an <img> src contains
      # a "[url=URL]URL[/url]" BBCode blob so the URL collector would
      # otherwise extract the whole blob as the image URL.
      validator_prepare_html_for_post_default "$post_id" \
        | sed -e 's|<img src="http://\[url=\([^]]*\)\]\1\[/url\]" alt="" class="bbc_img" />|<img src="\1" />|g'
    ;;
    20226|49117|33626|51588)
      # Mirrors the converter's per-post rewrite: an <img> src contains
      # "URL]URL" (URL duplicated with a ']' separator) so the URL
      # collector would otherwise extract the doubled form.
      validator_prepare_html_for_post_default "$post_id" \
        | sed -e 's|<img src="\([^]]*\)\]\1" alt="" class="bbc_img" />|<img src="\1" />|g'
    ;;
    83099|83142)
      # Mirrors the converter's per-post rewrite: the xcJPeQo.jpg <img>
      # src contains the URL twice (separated by ']') so the URL
      # collector would otherwise extract the doubled form.
      validator_prepare_html_for_post_default "$post_id" \
        | sed -e 's|<img src="http://i.imgur.com/xcJPeQo.jpg\]http://i.imgur.com/xcJPeQo.jpg" alt="" class="bbc_img" />|<img src="http://i.imgur.com/xcJPeQo.jpg" />|g'
    ;;
    55522|55523|55524|55534|55557|55559|55893)
      # Mirrors the converter's per-post rewrite: each <img> carries a
      # "[img]http://" prefix inside src and a trailing "[/img]" text
      # after the tag, so the URL collector would otherwise extract the
      # malformed "http://[img]http://..." src value.
      validator_prepare_html_for_post_default "$post_id" \
        | sed -e 's|<img src="http://\[img\]\([^"]*\)" alt="[^"]*" class="bbc_img" />\[/img\]|<img src="\1" />|g'
    ;;
    67144)
      validator_prepare_html_for_post_default "$post_id" \
        | sed -e 's|\[/color\]\[/font\]||g'
    ;;
    101590)
      validator_prepare_html_for_post_default "$post_id" \
        | sed -e 's|\[url=http://Garden of War RU.pud||g'
    ;;
    38710|103194)
      # Plain-text "+ word" runs in the source (e.g. "+ yeah the bnet
      # part…", "+ Added button…") survive pandoc's html→gfm conversion
      # verbatim. GFM then parses them as bullet list items, and the
      # validator's plain re-render emits them as "- word". Rewrite the
      # leading "+ " here so the in-order segment search lines up with
      # the rendered "- " form.
      validator_prepare_html_for_post_default "$post_id" \
        | sed -e 's|<br />+ |<br />+|g'
    ;;
    13999)
      # Mirrors the converter's per-post strip: a garbled leftover
      # "[table][tr]" BBCode fragment sits directly inside a quoted
      # "Quote from: NAME" link text (immediately before the "[td]"
      # fragment that the converter leaves in place), and a second
      # garbled "[/td][/tr][/table]" footer sits directly after the
      # real closing </table> near the end of the post. The converter
      # drops both; mirror that here so the in-order segment search
      # does not look for text the converter intentionally removed.
      validator_prepare_html_for_post_default "$post_id" \
        | sed -e 's|\[table\]\[tr\]||' \
              -e 's|<table class="bbc_table"><tr><td>Claw</td></tr></table>\[/td\]\[/tr\]\[/table\]|[td]Claw|'
    ;;
    93137)
      # Mirrors the converter's per-post rewrite (see the matching case
      # in converters/warcraft2-online.sh for the full explanation): two
      # malformed [b]/[/b] BBCode tags were interleaved with a
      # surrounding [color=red] span's own tags, crossing tag
      # boundaries. Applying the same uncrossing here keeps the raw-HTML
      # text segments consistent with what the converter actually
      # emits, instead of leaving the "[/b", "b]" and "[/color]" BBCode
      # debris in place as if they were still present in the markdown.
      validator_prepare_html_for_post_default "$post_id" \
        | sed -e 's|\[/b</span>\]|</strong></span>|g' \
              -e 's|\[<span style="color: red;" class="bbc_color">b\]|<span style="color: red;" class="bbc_color"><strong>|' \
              -e 's|</span></strong>\[/color\]|</strong></span>|'
    ;;
    *)
      validator_prepare_html_for_post_default "$post_id"
    ;;
  esac
}
