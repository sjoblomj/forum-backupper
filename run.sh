#!/usr/bin/env bash
set -eu
#set -x

CONF="$1"
source "$CONF"

source "./core.sh"
source "./adapters/$ADAPTER.sh"

run_backup
