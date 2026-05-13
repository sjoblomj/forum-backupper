#!/usr/bin/env bash
set -eu
#set -x

VERBOSE=false
MODE="sync"
CONF=""

usage() {
  echo "Usage: $0 [--sync|--convert|--validate] [--verbose] <config-file>"
  echo
  echo "Options:"
  echo "  -h, --help  Show this help message and exit"
  echo "  --sync      Sync/download the forum (default mode)"
  echo "  --convert   Convert existing page.html files into page.json"
  echo "  --validate  Validates that page.json is correct"
  echo "  --verbose   Enable verbose output"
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

source "./core.sh"
source "./adapters/$ADAPTER.sh"

case "$MODE" in
  sync)
    run_backup
  ;;
  convert)
    source "./converters/$ADAPTER.sh"
    convert_backup
  ;;
  validate)
    echo "TODO" # TODO
  ;;
esac
