#!/usr/bin/env bash
set -eu
#set -x

VERBOSE=false
MODE="sync"
CONF=""

usage() {
  echo "Usage: $0 [--sync|--convert|--validate|--sync-assets] [--verbose] <config-file>"
  echo
  echo "Options:"
  echo "  -h, --help     Show this help message and exit"
  echo "  --sync         Sync/download the forum (default mode)"
  echo "  --convert      Convert existing page.html files into page.json"
  echo "  --validate     Validates that page.json is correct"
  echo "  --sync-assets  Download missing assets referenced by page.json"
  echo "  --verbose      Enable verbose output"
}

for arg in "$@"; do
  case "$arg" in
    -h|--help)
      usage
      exit 0
      ;;
    --sync) MODE="sync" ;;
    --convert) MODE="convert" ;;
    --validate) MODE="validate" ;;
    --sync-assets) MODE="sync-assets" ;;
    --verbose) VERBOSE=true ;;
    *) CONF="$arg" ;;
  esac
done

if [ -z "$CONF" ]; then
  usage >&2
  exit 1
fi

export VERBOSE

source "$CONF"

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
      source "./lib/assets.sh"
      source "./lib/markup.sh"
      source "./converters/$ADAPTER.sh"

      worklist_init
      run_wayback_sync_mode
      trap 'worklist_cleanup' EXIT
      run_convert_mode
      worklist_for_each_page_dir validate_and_queue_assets_page_dir
      worklist_for_each_page_dir sync_assets_page_dir
      worklist_cleanup
      trap - EXIT
    else
      source "./lib/worklist.sh"
      source "./lib/process.sh"
      source "./validators/html_to_markdown.sh"
      [ -f "./validators/$ADAPTER.sh" ] && source "./validators/$ADAPTER.sh"
      source "./lib/assets.sh"
      source "./lib/sync_meta.sh"
      source "./lib/sync.sh"
      source "./lib/markup.sh"
      source "./converters/$ADAPTER.sh"

      worklist_init
      trap 'worklist_cleanup' EXIT
      run_sync_mode
      worklist_for_each_page_dir process_page_dir
      worklist_for_each_page_dir validate_and_queue_assets_page_dir
      worklist_for_each_page_dir sync_assets_page_dir
      worklist_cleanup
      trap - EXIT
    fi
  ;;
  convert)
    source "./lib/common.sh"
    source "./lib/worklist.sh"
    source "./lib/process.sh"
    source "./validators/html_to_markdown.sh"
    [ -f "./validators/$ADAPTER.sh" ] && source "./validators/$ADAPTER.sh"
    source "./lib/assets.sh"
    source "./lib/sync_meta.sh"
    source "./lib/markup.sh"
    source "./converters/$ADAPTER.sh"

    worklist_init
    trap 'worklist_cleanup' EXIT
    run_convert_mode
    worklist_for_each_page_dir validate_page_dir
    worklist_cleanup
    trap - EXIT
  ;;
  validate)
    source "./lib/common.sh"
    source "./validators/html_to_markdown.sh"
    [ -f "./validators/$ADAPTER.sh" ] && source "./validators/$ADAPTER.sh"
    run_validate_mode
  ;;
  sync-assets)
    source "./lib/common.sh"
    source "./lib/assets.sh"
    [ -f "./adapters/$ADAPTER.sh" ] && source "./adapters/$ADAPTER.sh"
    run_sync_assets_mode
  ;;
esac
