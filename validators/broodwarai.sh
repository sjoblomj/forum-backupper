# Validator hooks for the broodwarai adapter.
#
# The converter rewrites IPB's quote, code, spoiler and attachment chrome
# into shapes that pandoc can render natively (blockquotes, sentinel-
# fenced code blocks, "Spoiler:" labels and "[ATTACHMENT: name]"
# tombstones). The generic html_to_markdown validator looks for every
# text segment of the raw post HTML in the produced markdown in order,
# so we must run the same chrome rewrites on the validation-side HTML
# before the segment-order check; otherwise the validator would still
# look for the snapback link text, the "QUOTE(name @ date)" attribution
# inside the quotetop div, the "Number of downloads: N" count, the
# "Show / Hide" button label, etc.
#
# Re-using the converter helpers (rather than duplicating each rewrite
# here) keeps the two sides in lockstep. The converter file only
# defines functions, so sourcing it has no side effects, and the
# validator-side pipeline is identical to the pre-pandoc segment of
# the converter pipeline.
. ./converters/broodwarai.sh

validator_prepare_html_for_post_default() {
  local post_id="${1:-}"
  broodwarai_strip_edit_markers \
    | broodwarai_strip_empty_inline_tags \
    | broodwarai_rewrite_image_anchors \
    | broodwarai_rewrite_youtube_embeds \
    | broodwarai_rewrite_code_blocks \
    | broodwarai_convert_quotes \
    | broodwarai_convert_spoilers \
    | broodwarai_strip_attachment_chrome \
    | broodwarai_unwrap_layout_divs \
    | broodwarai_strip_bbc_attrs \
    | sed -e 's/__FORUM_FENCE_OPEN__//g' \
          -e 's/__FORUM_FENCE_CLOSE__//g'
}

validator_prepare_html_for_post() {
  local post_id="$1"
  case "$post_id" in
    6503)
      # Mirrors the converter's per-post swap of "<<...>>" for "[[...]]".
      validator_prepare_html_for_post_default "$post_id" \
        | sed -e 's|&lt;&lt;UPDATED for 1.16.1 now&gt;&gt;|[[UPDATED for 1.16.1 now]]|'
    ;;
    67)
      # Mirrors the converter's per-post relabelling of the spoiler.
      validator_prepare_html_for_post_default "$post_id" \
        | perl -0pe 's{Click Here for more details:\s*<p><b>Spoiler:</b></p>}{<p><b>More details:</b></p>}'
    ;;
    *)  validator_prepare_html_for_post_default "$post_id" ;;
  esac
}
