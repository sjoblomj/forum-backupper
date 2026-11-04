validator_prepare_html_for_post() {
  local post_id="$1"

  case "$post_id" in
    # Add validation-only overrides here when raw .content.orig text would
    # otherwise fail validation even though the produced markdown is acceptable.
    # Generic rank/profile cleanup is applied after this case block.
    #
    # Example shape:
    # 231176)
    #   validator_prepare_html_for_post_default "$post_id" \
    #   | sed -e 's|old raw-html fragment|expected validation text|g'
    # ;;
    *)
      validator_prepare_html_for_post_default "$post_id"
    ;;
  esac \
  | unescape_html_tag_quotes \
  | sed 's|<img[^>]*src="/skins/ranks/[^"]*"[^>]*>||g' \
  | sed -e 's|<a  class="member" href="/profile/[^"]*"[^>]*>|<a>|g' \
        -e 's|<a [^>]*href="javascript:load_ajax([^"]*"[^>]*>|<a>|g' \
        -e 's|<img class="col_icon_small"[^>]*>||g' \
        -e 's|\(<div class="collapse"[^>]*>\)Collapse Box<|\1<|g' \
        -e 's|<div class="codeboxheader">Code</div>||g'
}
