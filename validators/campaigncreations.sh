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
    *)
      validator_prepare_html_for_post_default "$post_id"
    ;;
  esac
}
