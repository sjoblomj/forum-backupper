#!/usr/bin/env bash
set -eu
#set -x

VERBOSE=false
JSON_OUTPUT=false
MODE="sync"
CONF=""
TARGET=""
TARGET_JSON=""
DRY_RUN=false
BACKFILL_MANIFEST=false

usage() {
  echo "Usage: $0 [--sync|--convert|--validate|--sync-assets|--reset-failed] [--verbose] [--json] [--dry-run] [--backfill-manifest] [--target <path>] <config-file>"
  echo
  echo "Options:"
  echo "  -h, --help        Show this help message and exit"
  echo "  --sync            Sync/download the forum (default mode)"
  echo "  --convert         Convert existing page.html files into page.json"
  echo "  --validate        Validates that page.json is correct"
  echo "  --sync-assets     Download missing assets referenced by page.json. Each"
  echo "                    file stored is recorded in OUTPUT_DIR/assets-manifest.jsonl"
  echo "                    (one JSON object per line: url, source, path, ...)"
  echo "  --backfill-manifest  With --sync-assets: download nothing, only add the"
  echo "                    assets already on disk to assets-manifest.jsonl"
  echo "  --reset-failed    Find stored pages that are empty or error pages, and"
  echo "                    make the next --sync download them again"
  echo "  --dry-run         Only list what --reset-failed would reset, or what"
  echo "                    --sync-assets would download"
  echo "  --verbose         Enable verbose output"
  echo "  --json            Write validation failures to a JSON report file"
  echo "                    named validation-<config>-<timestamp>.json"
  echo "                    (only valid with --validate)"
  echo "  --target <path>   Limit --convert/--validate to a single page.html/page.json"
  echo "                    file, a directory walked recursively, or a validation JSON"
  echo "                    report file produced by --json. When a JSON report is given,"
  echo "                    only the files listed in it are processed, and --validate"
  echo "                    overwrites it with fresh results."
  echo "                    With --sync-assets, <path> is a failure log"
  echo "                    (log/assets-*.log): its assets that are still missing"
  echo "                    are tried again, on their live URL and then in the"
  echo "                    Wayback Machine."
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    -h|--help)
      usage
      exit 0
      ;;
    --sync) MODE="sync" ;;
    --convert) MODE="convert" ;;
    --validate) MODE="validate" ;;
    --sync-assets) MODE="sync-assets" ;;
    --reset-failed) MODE="reset-failed" ;;
    --dry-run) DRY_RUN=true ;;
    --backfill-manifest) BACKFILL_MANIFEST=true ;;
    --verbose) VERBOSE=true ;;
    --json) JSON_OUTPUT=true ;;
    --target)
      if [ "$#" -lt 2 ]; then
        echo "--target requires a path argument" >&2
        exit 1
      fi
      shift
      TARGET="$1"
      ;;
    --target=*) TARGET="${1#--target=}" ;;
    *) CONF="$1" ;;
  esac
  shift
done

if [ -z "$CONF" ]; then
  usage >&2
  exit 1
fi

# Detect whether --target points to a validation JSON report (a JSON array
# produced by a previous --validate --json run). If so, promote it to
# TARGET_JSON so the modes can read the file list from it and (for
# --validate) overwrite it in-place, while TARGET is cleared so the
# ordinary page.html / page.json / directory handling is not triggered.
if [ -n "$TARGET" ] && [ -f "$TARGET" ]; then
  _tbn="$(basename "$TARGET")"
  if [ "$_tbn" != "page.json" ] && [ "$_tbn" != "page.html" ] && \
     [[ "$_tbn" == *.json ]] && \
     jq -e 'type == "array"' "$TARGET" >/dev/null 2>&1; then
    TARGET_JSON="$TARGET"
    TARGET=""
  fi
  unset _tbn
fi
export TARGET_JSON

if [ -n "$TARGET_JSON" ] && ! jq -e 'length > 0' "$TARGET_JSON" >/dev/null 2>&1; then
  echo "Warning: JSON report is empty, nothing to $MODE: $TARGET_JSON" >&2
  exit 0
fi

if { [ -n "$TARGET" ] || [ -n "$TARGET_JSON" ]; } && \
   [ "$MODE" != "convert" ] && [ "$MODE" != "validate" ] && [ "$MODE" != "sync-assets" ]; then
  echo "--target is only supported with --convert, --validate or --sync-assets" >&2
  exit 1
fi

if [ "$MODE" = "sync-assets" ] && [ -n "$TARGET$TARGET_JSON" ] && [ ! -f "$TARGET" ]; then
  echo "--target with --sync-assets must be a failure log (log/assets-*.log)" >&2
  exit 1
fi

if $BACKFILL_MANIFEST && { [ "$MODE" != "sync-assets" ] || [ -n "$TARGET$TARGET_JSON" ] || $DRY_RUN; }; then
  echo "--backfill-manifest is only supported with --sync-assets, without --target or --dry-run" >&2
  exit 1
fi

if $JSON_OUTPUT && [ "$MODE" != "validate" ]; then
  echo "--json is only supported with --validate" >&2
  exit 1
fi

if $DRY_RUN && [ "$MODE" != "reset-failed" ] && [ "$MODE" != "sync-assets" ]; then
  echo "--dry-run is only supported with --reset-failed and --sync-assets" >&2
  exit 1
fi

export VERBOSE

source "$CONF"

# Must stay ahead of the adapter: lib/assets.sh defines default hooks
# (adapter_asset_use_wayback, adapter_image_target_relpath, ...) that
# adapters override, and sourcing it later would undo those overrides.
source "./lib/assets.sh"
source "./adapters/$ADAPTER.sh"

case "$MODE" in
  sync)
    source "./lib/common.sh"

    if [ "${SYNC_MODE:-}" = "wayback" ]; then
      source "./lib/wayback_sync.sh"
      source "./lib/worklist.sh"
      source "./lib/process.sh"
      source "./validators/html_to_markdown.sh"
      [ -f "./validators/$ADAPTER.sh" ] && source "./validators/$ADAPTER.sh"
      source "./lib/sync_meta.sh"
      source "./lib/markup.sh"
      source "./converters/$ADAPTER.sh"

      worklist_init
      run_wayback_sync_mode
      trap 'parallel_jobs_stop; worklist_cleanup' EXIT
      run_convert_mode
      worklist_for_each_page_dir validate_and_queue_assets_page_dir || true
      sync_assets_worklist
      worklist_cleanup
      trap - EXIT
    else
      source "./lib/worklist.sh"
      source "./lib/process.sh"
      source "./validators/html_to_markdown.sh"
      [ -f "./validators/$ADAPTER.sh" ] && source "./validators/$ADAPTER.sh"
      source "./lib/sync_meta.sh"
      source "./lib/sync.sh"
      source "./lib/markup.sh"
      source "./converters/$ADAPTER.sh"

      worklist_init
      trap 'worklist_cleanup' EXIT
      run_sync_mode
      worklist_for_each_page_dir process_page_dir
      worklist_for_each_page_dir validate_and_queue_assets_page_dir || true
      sync_assets_worklist
      worklist_cleanup
      trap - EXIT
      sync_report_failures
    fi
  ;;
  reset-failed)
    if [ "${SYNC_MODE:-}" = "wayback" ]; then
      echo "--reset-failed does not apply to Wayback boards, which retry failed snapshots on every sync" >&2
      exit 1
    fi
    source "./lib/common.sh"
    source "./lib/sync_meta.sh"
    source "./lib/sync.sh"
    run_reset_failed_mode "$DRY_RUN"
  ;;
  convert)
    source "./lib/common.sh"
    source "./lib/worklist.sh"
    source "./lib/process.sh"
    source "./validators/html_to_markdown.sh"
    [ -f "./validators/$ADAPTER.sh" ] && source "./validators/$ADAPTER.sh"
    source "./lib/sync_meta.sh"
    source "./lib/markup.sh"
    source "./converters/$ADAPTER.sh"

    worklist_init
    pandoc_pool_start
    trap 'worklist_cleanup; pandoc_pool_stop' EXIT
    run_convert_mode "$TARGET"
    if [ -n "$TARGET_JSON" ]; then
      # When a JSON report was given as --target, update it in-place after
      # conversion by running validation over the same file list.
      JSON_OUTPUT_FILE="$TARGET_JSON"
      export JSON_OUTPUT_FILE
      worklist_cleanup
      trap 'pandoc_pool_stop' EXIT
      run_validate_mode ""
    else
      worklist_for_each_page_dir_parallel validate_page_dir
      worklist_cleanup
    fi
  ;;
  validate)
    source "./lib/common.sh"
    source "./lib/sync_meta.sh"
    source "./validators/html_to_markdown.sh"
    [ -f "./validators/$ADAPTER.sh" ] && source "./validators/$ADAPTER.sh"
    if [ -n "$TARGET_JSON" ]; then
      # Overwrite the JSON report in-place; no new timestamped file needed.
      JSON_OUTPUT_FILE="$TARGET_JSON"
      export JSON_OUTPUT_FILE
    elif $JSON_OUTPUT; then
      _conf_name="$(basename "$CONF" .conf)"
      JSON_OUTPUT_FILE="validation-${_conf_name}-$(date -u +%Y%m%dT%H%M%SZ).json"
      export JSON_OUTPUT_FILE
      unset _conf_name
    fi
    pandoc_pool_start
    trap 'pandoc_pool_stop' EXIT
    run_validate_mode "$TARGET"
  ;;
  sync-assets)
    _args=()
    $DRY_RUN && _args+=(--dry-run)
    $BACKFILL_MANIFEST && _args+=(--backfill-manifest)
    [ -n "$TARGET" ] && _args+=(--retry-log "$TARGET")
    run_sync_assets_mode "${_args[@]}"
  ;;
esac
