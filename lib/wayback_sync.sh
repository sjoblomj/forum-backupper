# Wayback Machine sync flow.
#
# Steps:
#   1. CDX prefix discovery -> filtered URL list (via filter_url).
#   2. Per-URL snapshot listing -> JSONL .metadata in $OUTPUT_DIR.
#   3. Sequential fetch of every snapshot whose status is not yet final.
#
# Adapter contract (in addition to get_board_name):
#   - extract_topic_id <url>     -> topic id (used as directory name).
#   - extract_reply_chain <url>  -> reply chain ('' for first post -> '0').
#   - filter_url <url>           -> exit 0 to keep, non-zero to skip.
#   - is_broken_page             -> reads body on stdin, exit 0 to discard.
#   - topic_dirname <topic_id>   -> on-disk basename for a freshly-fetched
#                                   topic dir inside $WB_BOARD_DIR.
#                                   Optional; defaults to the topic id.
#                                   Adapters may override this to add a
#                                   human-readable suffix (e.g.
#                                   "<id> - <title>") and are responsible
#                                   for any source/cache they need.
#   - topic_dirname_preload      -> optional one-shot hook called once in
#                                   the parent shell before any consumer
#                                   uses topic_dirname via $(...). Lets
#                                   adapters populate caches up-front so
#                                   subshells inherit them.
#   - topic_relpath <topic_dir>  -> optional. Given the absolute path of a
#                                   topic dir on disk, returns its desired
#                                   path relative to $OUTPUT_DIR (may
#                                   contain a '/' so the topic moves to a
#                                   different board dir). Empty stdout
#                                   means "leave it where it is". Default
#                                   keeps the topic under
#                                   $(basename "$WB_BOARD_DIR") and uses
#                                   topic_dirname for the basename.
#   - snapshot_relpath <url> <ts> -> optional. Path of the stored
#                                   capture relative to $WB_BOARD_DIR,
#                                   replacing the topic/chain layout
#                                   below, so extract_topic_id and
#                                   extract_reply_chain are not used.
#                                   For mirrors of whole sites.
#
# On-disk layout:
#   $OUTPUT_DIR/.metadata
#   $OUTPUT_DIR/<board_id> - <board_name>/<topic_dirname>/<chain-or-0>/<ts>.html
# Adapters that override topic_relpath may place topics under additional
# top-level "<id> - <name>" board dirs siblings to $WB_BOARD_DIR.

source "./lib/wayback_cdx.sh"
source "./lib/wayback_meta.sh"
source "./lib/wayback_fetch.sh"
source "./adapters/$ADAPTER.sh"

# Default topic_dirname returns the topic id verbatim. Adapters that
# want titled directories (e.g. "146 - Ore, A new Resource") override
# this after sourcing.
if ! command -v topic_dirname >/dev/null 2>&1; then
  topic_dirname() { printf '%s' "$1"; }
fi
if ! command -v topic_dirname_preload >/dev/null 2>&1; then
  topic_dirname_preload() { :; }
fi

# Default topic_relpath keeps the topic under the same board dir as the
# initial fetch ($WB_BOARD_DIR) and uses topic_dirname for the basename.
# Adapters that derive the board placement from per-snapshot content
# (e.g. an IPB breadcrumb) override this and may return a different
# top-level board dir, in which case wayback_place_topics will move the
# topic across board dirs under $OUTPUT_DIR.
if ! command -v topic_relpath >/dev/null 2>&1; then
  topic_relpath() {
    _tr_td="$1"
    _tr_name="$(basename "$_tr_td")"
    _tr_tid="${_tr_name%% - *}"
    printf '%s/%s' "$(basename "$WB_BOARD_DIR")" "$(topic_dirname "$_tr_tid")"
  }
fi

# Default normalize_url returns the URL verbatim. Adapters can override
# this to strip cosmetic query args (e.g. `view=getnewpost`) so that
# variants of the same logical URL collapse into a single metadata
# entry and a single on-disk file.
if ! command -v normalize_url >/dev/null 2>&1; then
  normalize_url() { printf '%s' "$1"; }
fi

run_wayback_sync_mode() {
  : "${WAYBACK_URL_PREFIX:?WAYBACK_URL_PREFIX is required for SYNC_MODE=wayback}"
  : "${OUTPUT_DIR:?OUTPUT_DIR is required}"
  : "${BOARDS:?BOARDS is required}"

  ensure_dir "$OUTPUT_DIR"

  board_id="$(echo "$BOARDS" | awk '{print $1}')"
  board_name="$(get_board_name "$board_id" | sanitize_filepath)"
  WB_BOARD_DIR="$OUTPUT_DIR/${board_id} - ${board_name}"
  ensure_dir "$WB_BOARD_DIR"

  WB_META="$OUTPUT_DIR/.metadata"

  trap 'wayback_meta_flush' EXIT

  if [ -f "$WB_META" ]; then
    echo "Resuming from existing $WB_META"
    wayback_meta_load
  else
    wayback_discover_snapshots
  fi

  wayback_place_topics

  wayback_fetch_pending

  # Re-run placement so adapters that derive titles or board info from
  # per-snapshot content (rather than a global index) get a chance to
  # place directories that only got their first snapshot in this run.
  wayback_place_topics

  wayback_meta_flush
  trap - EXIT
}

# Walk every "<digits> - *" top-level board dir under $OUTPUT_DIR and,
# for each numeric-id topic dir inside it, move the topic to whatever
# path topic_relpath returns (relative to $OUTPUT_DIR). The desired path
# may itself contain a "<digits> - *" board prefix, in which case the
# topic crosses board dirs. Adapters that stick with the default
# topic_relpath get the pre-existing behavior (rename in place under
# $WB_BOARD_DIR via topic_dirname). After moves, any "<digits> - *"
# board dir left empty is removed.
wayback_place_topics() {
  [ -d "$OUTPUT_DIR" ] || return 0

  topic_dirname_preload

  t0="$(date +%s%3N)"
  moved=0
  for bd in "$OUTPUT_DIR"/*/; do
    [ -d "$bd" ] || continue
    bname="$(basename "$bd")"
    case "$bname" in
      [0-9]*\ -\ *) ;;
      *) continue ;;
    esac
    for td in "$bd"*/; do
      [ -d "$td" ] || continue
      tname="$(basename "$td")"
      tid="${tname%% - *}"
      case "$tid" in
        ""|*[!0-9]*) continue ;;
      esac

      desired_rel="$(topic_relpath "${td%/}")"
      [ -z "$desired_rel" ] && continue

      current_rel="$bname/$tname"
      [ "$current_rel" = "$desired_rel" ] && continue

      target="$OUTPUT_DIR/$desired_rel"
      if [ -e "$target" ]; then
        echo "  WARN: cannot place '$current_rel' -> '$desired_rel' (target exists)" >&2
        continue
      fi
      ensure_dir "$(dirname "$target")"
      mv "${td%/}" "$target"
      # Initial placement (source basename is just the numeric tid) is
      # routine; renames of an already-titled topic dir signal that
      # either the title or its board changed between snapshots, which
      # is rare enough to warrant a one-line warning.
      if [ "$tname" = "$tid" ]; then
        echo "  Placed '$current_rel' -> '$desired_rel'"
      else
        echo "  WARN: renamed '$current_rel' -> '$desired_rel'" >&2
      fi
      moved=$((moved + 1))
    done
  done

  for bd in "$OUTPUT_DIR"/*/; do
    [ -d "$bd" ] || continue
    bname="$(basename "$bd")"
    case "$bname" in
      [0-9]*\ -\ *) rmdir "$bd" 2>/dev/null || true ;;
    esac
  done

  if [ "$moved" -gt 0 ]; then
    t1="$(date +%s%3N)"
    suffix=ies; [ "$moved" -eq 1 ] && suffix=y
    echo "Placed $moved topic director$suffix ($((t1 - t0)) ms)"
  fi
}

# Build the initial $WB_META using a single bulk CDX prefix query that
# returns (url, timestamp) pairs for every HTTP-200 capture under the
# configured prefix. This is dramatically faster than one query per URL.
wayback_discover_snapshots() {
  echo "Discovering snapshots under prefix: $WAYBACK_URL_PREFIX"
  total=0
  # Dedup `(url, ts)` rows after the adapter has had a chance to
  # canonicalize each URL via normalize_url. Without this, adapters that
  # collapse query-string variants would produce multiple metadata
  # entries for the same logical snapshot.
  while IFS=$'\t' read -r u ts; do
    [ -z "${u:-}" ] && continue
    [ -z "${ts:-}" ] && continue
    wayback_meta_append "$u" "$ts"
    total=$((total + 1))
    if [ $((total % 100)) -eq 0 ]; then
      printf '\r  Discovered %d snapshots' "$total"
    fi
  done < <(wayback_cdx_stream_snapshots | awk -F'\t' '!seen[$0]++')

  printf '\r  Discovered %d snapshots\n' "$total"
  wayback_meta_flush
  echo "Wrote $WB_META ($total snapshots)."
}
