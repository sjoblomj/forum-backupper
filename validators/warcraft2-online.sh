# Strips the plain-text "Quote" header chrome (and matching footer)
# and the "Code: [Select]" code-header chrome from the validator's
# view of the raw post HTML, mirroring the converter's
# warcraft2_online_strip_quote_chrome / warcraft2_online_rewrite_code_blocks
# steps. Without this the in-order text-segment check in
# validate_html_to_markdown_files would look for "Quote" / "Code:" /
# "[Select]" words that the converter has intentionally dropped. The
# linked "Quote from: NAME" variant is left intact here because the
# converter turns it into a <p><a>…</a></p> that keeps the link text
# in the rendered markdown.
validator_prepare_html_for_post_default() {
  local post_id="${1:-}"
  sed -E '
    s#<div class="quoteheader"><div class="topslice_quote">[^<]*</div></div>##g
    s#<div class="quotefooter"><div class="botslice_quote">[[:space:]]*</div></div>##g
    s#<div class="codeheader">Code: <a [^>]*>\[Select\]</a></div>##g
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
    97011)
      # Mirrors the converter's per-post fix: SMF's "8 )" anti-smiley
      # space is collapsed back to "8)" and "N)" markers are rewritten
      # to "N." so the in-order segment search sees the same numbering
      # as the rendered markdown.
      validator_prepare_html_for_post_default "$post_id" \
        | sed -e 's|>8 ) |>8) |' \
        | sed -E 's|>([0-9]+)\) |>\1. |g'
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
    67144)
      validator_prepare_html_for_post_default "$post_id" \
        | sed -e 's|\[/color\]\[/font\]||g'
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
    *)
      validator_prepare_html_for_post_default "$post_id"
    ;;
  esac
}
