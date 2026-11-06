#!/usr/bin/env bash
set -eu

ROOT_DIR=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
cd "$ROOT_DIR"

. ./lib/worklist.sh

tmp_dir="$(mktemp -d)"
trap 'rm -rf "$tmp_dir"; worklist_cleanup' EXIT HUP INT TERM

seen_file="$tmp_dir/seen.txt"

callback() {
  local page_dir="$1"
  printf '%s\n' "$page_dir" >> "$seen_file"
  if [ "$page_dir" = "phase-1" ]; then
    worklist_add_page_dir "phase-2"
  fi
}

worklist_init
worklist_add_page_dir "phase-1"

worklist_for_each_page_dir callback
first_pass="$(cat "$seen_file")"
[ "$first_pass" = "phase-1" ]

worklist_for_each_page_dir callback
second_pass="$(cat "$seen_file")"
[ "$second_pass" = $'phase-1\nphase-2' ]

echo "worklist_phase_test: ok"