#!/usr/bin/env bash
set -eu
#set -x

VERBOSE=false
CONF=""

for arg in "$@"; do
  case "$arg" in
    --verbose) VERBOSE=true ;;
    *) CONF="$arg" ;;
  esac
done

if [ -z "$CONF" ]; then
  echo "Usage: $0 [--verbose] <config-file>" >&2
  exit 1
fi

export VERBOSE

source "$CONF"

source "./core.sh"
source "./adapters/$ADAPTER.sh"

run_backup
