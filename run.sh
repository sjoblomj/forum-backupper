#!/usr/bin/env bash
set -euo pipefail
#set -x

CONF="$1"
source "$CONF"

source "./core.sh"
source "./adapters/$ADAPTER.sh"

run_backup
