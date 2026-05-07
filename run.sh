#!/usr/bin/env bash
set -eu
#set -x

VERBOSE=false
CONF=""

usage() {
  echo "Usage: $0 [--sync] [--verbose] <config-file>"
  echo
  echo "Options:"
  echo "  -h, --help  Show this help message and exit"
  echo "  --sync      Sync/download the forum (default mode)"
  echo "  --verbose   Enable verbose output"
}

for arg in "$@"; do
  case "$arg" in
    -h|--help)
      usage
      exit 0
      ;;
    --sync) ;;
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

run_backup
