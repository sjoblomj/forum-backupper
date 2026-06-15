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
#   - topic_dirname <topic_id>   -> on-disk directory name for a topic.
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
#
# On-disk layout:
#   $OUTPUT_DIR/.metadata
#   $OUTPUT_DIR/<board_id> - <board_name>/<topic_dirname>/<chain-or-0>/<ts>.html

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

  wayback_apply_topic_dirnames

  wayback_fetch_pending
  wayback_meta_flush
  trap - EXIT
}

# Rename any top-level numeric-id directory under $WB_BOARD_DIR to
# whatever the adapter's topic_dirname currently returns. No-op when
# the adapter sticks with the default (id-only) implementation, since
# the desired name then equals the existing one.
wayback_apply_topic_dirnames() {
  [ -d "$WB_BOARD_DIR" ] || return 0

  topic_dirname_preload

  t0="$(date +%s%3N)"
  renamed=0
  for d in "$WB_BOARD_DIR"/*/; do
    [ -d "$d" ] || continue
    name="$(basename "$d")"
    tid="${name%% - *}"
    case "$tid" in
      ""|*[!0-9]*) continue ;;
    esac

    desired="$(topic_dirname "$tid")"
    [ "$name" = "$desired" ] && continue

    target="$WB_BOARD_DIR/$desired"
    if [ -e "$target" ]; then
      echo "  WARN: cannot rename '$name' -> '$desired' (target exists)" >&2
      continue
    fi
    mv "$WB_BOARD_DIR/$name" "$target"
    renamed=$((renamed + 1))
  done
  if [ "$renamed" -gt 0 ]; then
    t1="$(date +%s%3N)"
    suffix=ies; [ "$renamed" -eq 1 ] && suffix=y
    echo "Renamed $renamed topic director$suffix ($((t1 - t0)) ms)"
  fi
}

# Build the initial $WB_META using a single bulk CDX prefix query that
# returns (url, timestamp) pairs for every HTTP-200 capture under the
# configured prefix. This is dramatically faster than one query per URL.
wayback_discover_snapshots() {
  echo "Discovering snapshots under prefix: $WAYBACK_URL_PREFIX"
  total=0
  while IFS=$'\t' read -r u ts; do
    [ -z "${u:-}" ] && continue
    [ -z "${ts:-}" ] && continue
    wayback_meta_append "$u" "$ts"
    total=$((total + 1))
    if [ $((total % 100)) -eq 0 ]; then
      printf '\r  Discovered %d snapshots' "$total"
    fi
  done < <(wayback_cdx_stream_snapshots)

  printf '\r  Discovered %d snapshots\n' "$total"
  wayback_meta_flush
  echo "Wrote $WB_META ($total snapshots)."
}
