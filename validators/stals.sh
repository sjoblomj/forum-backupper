# stals-specific validator hooks.
#
# The converter rewrites WWWBoard's ": "-style line-prefix quotes into
# standard gfm '>' blockquotes so quoted parent posts render as the
# original author intended. Pandoc's gfm -> plain pass strips the '>'
# markers from blockquote lines, so the validator's HTML-segment text
# would still carry the ": " prefixes that the rendered plain text does
# not. Strip those leading quote markers from the HTML before the
# generic validator looks at it.
validator_prepare_html_for_post() {
  python3 -c '
import sys, re
text = sys.stdin.read()
text = re.sub(r"(<BR[^>]*>|<P[^>]*>|^)\s*(?:: )+", r"\1",
              text, flags=re.IGNORECASE)
sys.stdout.write(text)
'
}
