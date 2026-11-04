WORKLIST_FILE=""

worklist_init() {
  WORKLIST_FILE="$(mktemp)"
}

worklist_add_page_dir() {
  [ -n "${WORKLIST_FILE:-}" ] || {
    echo "Worklist has not been initialized" >&2
    exit 1
  }

  printf '%s\0' "$1" >> "$WORKLIST_FILE"
}

worklist_for_each_page_dir() {
  callback="$1"
  batch_file=""
  local _had_failure=0

  [ -n "${WORKLIST_FILE:-}" ] || return 0
  [ -f "$WORKLIST_FILE" ] || return 0

  batch_file="$(mktemp)"
  cat "$WORKLIST_FILE" > "$batch_file"
  : > "$WORKLIST_FILE"

  while IFS= read -r -d '' page_dir; do
    "$callback" "$page_dir" || _had_failure=1
  done < "$batch_file"

  rm -f "$batch_file"
  return "$_had_failure"
}

# Like worklist_for_each_page_dir, but runs the callback in parallel jobs.
# Only for callbacks that are safe to run concurrently (no network politeness
# limits, no shared state besides appends to the worklist).
worklist_for_each_page_dir_parallel() {
  local callback="$1" batch_file rc=0

  [ -n "${WORKLIST_FILE:-}" ] || return 0
  [ -f "$WORKLIST_FILE" ] || return 0

  batch_file="$(mktemp)"
  cat "$WORKLIST_FILE" > "$batch_file"
  : > "$WORKLIST_FILE"
  parallel_for_each "$callback" "$batch_file" continue || rc=$?
  rm -f "$batch_file"
  return "$rc"
}

worklist_cleanup() {
  [ -n "${WORKLIST_FILE:-}" ] && [ -f "$WORKLIST_FILE" ] && rm -f "$WORKLIST_FILE"
  WORKLIST_FILE=""
}
