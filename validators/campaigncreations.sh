validator_prepare_html_for_post() {
  local post_id="$1"

  case "$post_id" in
    # Add validation-only overrides here when raw .content.orig text would
    # otherwise fail validation even though the produced markdown is acceptable.
    25262)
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
