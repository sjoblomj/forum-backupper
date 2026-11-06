# Asset path helpers and the adapter hooks for --sync-assets. The path
# helpers are in lib/assets.py, which lib/sync_assets.py also uses, so the
# shell and the downloader always agree on where an asset goes.

ASSETS_PY="$(dirname "${BASH_SOURCE[0]}")/assets.py"

asset_post_local_filename() {
  python3 "$ASSETS_PY" post-local-filename "$1" "$2" "$3" "${4:-}"
}

asset_assets_relpath() {
  python3 "$ASSETS_PY" assets-relpath "$1"
}

asset_resolve_url() {
  local url="$1" base="${BASE_URL:-}"
  base="${base%/}"
  case "$url" in
    https://*|http://*) printf '%s\n' "$url" ;;
    //*) printf 'https:%s\n' "$url" ;;
    /*) printf '%s%s\n' "$base" "$url" ;;
    *) printf '%s/%s\n' "$base" "$url" ;;
  esac
}

# Emits the final path segment that asset_assets_relpath would produce
# for the given URL (i.e. the same query-suffixed, sanitized basename),
# stripped of the leading "assets/<host>/<dirs>/" prefix. Used by
# adapter avatar hooks that want the existing filename convention but
# rooted under a different directory.
asset_url_filename_with_query() {
  local relpath
  relpath="$(asset_assets_relpath "$1")"
  printf '%s\n' "${relpath##*/}"
}

# If the path of the given URL contains any of the listed marker
# segments (matched case-insensitively), prints "<root>/<sanitized
# remainder>" where the remainder is everything after the first marker
# hit. Returns 1 (and prints nothing) when no marker matches or the
# marker is the last segment. Sanitization mirrors asset_assets_relpath.
asset_relpath_after_segment() {
  python3 "$ASSETS_PY" relpath-after-segment "$@"
}

# Default per-adapter hooks. Adapters may override these to redirect
# assets into a shared layout under $OUTPUT_DIR/assets. Both return a
# path relative to $OUTPUT_DIR (no leading slash), or empty to fall
# back to the default storage classification in lib/sync_assets.py.
# --sync-assets runs them through lib/asset_hooks.sh and caches the
# answers per URL (and profile id), so they must not depend on the post id.
adapter_avatar_target_relpath() {
  :
}
adapter_image_target_relpath() {
  :
}

# Returns 0 when the asset at $1 should be fetched via the Wayback
# Machine rather than directly. The default returns 1, so adapters opt
# in by overriding this hook.
adapter_asset_use_wayback() {
  return 1
}

validate_and_queue_assets_page_dir() {
  local page_dir="$1"
  validate_page_dir "$page_dir"
  worklist_add_page_dir "$page_dir"
}

# Downloads the missing assets of the page directories in the worklist,
# emptying it. See lib/sync_assets.py.
sync_assets_worklist() {
  local batch_file rc=0

  [ -n "${WORKLIST_FILE:-}" ] || return 0
  [ -f "$WORKLIST_FILE" ] || return 0
  [ -s "$WORKLIST_FILE" ] || return 0

  batch_file="$(mktemp)"
  cat "$WORKLIST_FILE" > "$batch_file"
  : > "$WORKLIST_FILE"
  run_sync_assets_mode --page-dirs-from "$batch_file" || rc=$?
  rm -f "$batch_file"
  return "$rc"
}

# Downloads the missing assets of every page.json under $OUTPUT_DIR, or of
# the page directories given with --page-dirs-from. Extra arguments go to
# lib/sync_assets.py.
run_sync_assets_mode() {
  python3 ./lib/sync_assets.py --conf "$CONF" "$@"
}
