#!/usr/bin/env bash
# Answers lib/sync_assets.py's questions about the config and the adapter's
# asset hooks, so the adapters keep their hooks in shell. Run from the repo
# root with the config file as the only argument.
#
# Requests and replies are NUL-terminated fields on stdin and stdout. Each
# request is a kind followed by three fields; each reply is one field:
#   var     <name> "" ""                 -> the variable's value
#   avatar  <post_id> <profile_id> <url> -> adapter_avatar_target_relpath
#   image   <post_id> <url> ""           -> adapter_image_target_relpath
#   wayback <url> "" ""                  -> 1 if adapter_asset_use_wayback, else 0
# The caller caches the replies per URL (and profile id), so the hooks must
# not depend on the post id.
set -u

source "$1"
source ./lib/common.sh
source ./lib/assets.sh
source ./lib/wayback_cdx.sh
source "./adapters/$ADAPTER.sh"

while IFS= read -r -d '' kind && IFS= read -r -d '' a && IFS= read -r -d '' b && IFS= read -r -d '' c; do
  case "$kind" in
    var) out="${!a-}" ;;
    avatar) out="$(adapter_avatar_target_relpath "$a" "$b" "$c")" || out="" ;;
    image) out="$(adapter_image_target_relpath "$a" "$b")" || out="" ;;
    wayback) if adapter_asset_use_wayback "$a"; then out=1; else out=0; fi ;;
    *) out="" ;;
  esac
  printf '%s\0' "$out"
done
