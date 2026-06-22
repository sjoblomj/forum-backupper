# wardraft-forums-specific validator hooks.
#
# The converter turns &gt; into a real gfm blockquote ('>' at line start) so
# quoted parent posts render as the original author intended. Pandoc's
# gfm -> plain pass strips the '>' markers from blockquote lines, so the
# validator's HTML-segment text ends up containing '>' characters that the
# rendered plain text does not. Strip those leading quote markers from the
# HTML before the generic validator looks at it.
#
# Old-forum convention used runs of dashes ('---------------') as visual
# dividers inside post bodies. Pandoc's gfm -> plain round-trip consumes
# them (as setext heading underlines or thematic breaks), so the segment
# search would miss them. Strip runs of 3+ dashes from the HTML so those
# decorative segments drop out before the check runs.
validator_prepare_html_for_post() {
  python3 -c '
import sys, re
text = sys.stdin.read()
text = re.sub(r"(<BR[^>]*>|<P[^>]*>|^)\s*(?:&gt;\s?)+", r"\1",
              text, flags=re.IGNORECASE)
text = re.sub(r"-{3,}", "", text)
sys.stdout.write(text)
'
}
