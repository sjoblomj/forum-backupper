# Convert one page directory to page.json via the adapter's thread_to_json and
# queue it for the later phases. Runs in a subshell of its own, for the cleanup
# trap. The conversion goes via a temp file, so an existing page.json is either
# replaced whole or, if the conversion or a pandoc_convert inside it failed, left
# untouched along with the .metadata warnings. Exits non-zero in that case.
convert_page_dir() (
  page_dir="$1"
  page_file="$page_dir/page.html"

  [ -f "$page_file" ] || {
    echo "Page file not found: $page_file" >&2
    exit 1
  }

  type thread_to_json >/dev/null 2>&1 || {
    echo "Adapter '$ADAPTER' does not define thread_to_json" >&2
    exit 1
  }

  thread_dir="$(dirname "$page_dir")"
  thread_name="$(basename "$thread_dir")"
  thread_id="${thread_name%% -*}"
  json_file="$page_dir/page.json"
  metadata_path="$(get_metadata_path "$page_dir")"
  fetched_at="$(sync_meta_get_fetched_at "$metadata_path")"

  printf 'Converting %s\n' "$page_file"
  tmp_file="$json_file.tmp.$$"
  warn_file="$(mktemp)"
  PANDOC_FAILURE_FILE="$(mktemp)"
  export PANDOC_FAILURE_FILE
  trap 'rm -f "$tmp_file" "$warn_file" "$PANDOC_FAILURE_FILE"' EXIT

  # With errexit on a failure ends the subshell here; rc is for when it is off,
  # which it is when the caller tests this function's status.
  thread_to_json "$(cat "$page_file")" "$thread_id" "$fetched_at" > "$tmp_file" 2>"$warn_file"
  rc=$?
  [ -s "$warn_file" ] && cat "$warn_file" >&2
  if [ "$rc" -ne 0 ] || [ -s "$PANDOC_FAILURE_FILE" ]; then
    printf 'Conversion failed, leaving %s as it was\n' "$json_file" >&2
    exit 1
  fi

  mv "$tmp_file" "$json_file"
  sync_meta_set_warnings "$metadata_path" "$(cat "$warn_file")"
  worklist_add_page_dir "$page_dir"
)

process_page_dir() {
  convert_page_dir "$1"
}

# JSON-report-target handler for standard (page.html-based) adapters that
# use thread_to_json. Called by run_convert_mode when TARGET_JSON is set.
convert_pages_from_json_target() {
  local list_file
  list_file="$(mktemp -p "${PANDOC_POOL_DIR:-${TMPDIR:-/tmp}}")"
  json_target_dirs > "$list_file"
  parallel_for_each convert_page_dir "$list_file" stop
  rm -f "$list_file"
}

# Prints the directory of each file in the TARGET_JSON report, NUL-separated.
json_target_dirs() {
  local _jt_path _jt_dir
  while IFS= read -r _jt_path; do
    [ -n "$_jt_path" ] || continue
    _jt_dir="$(dirname "$_jt_path")"
    [ -d "$_jt_dir" ] || { echo "Directory not found: $_jt_dir" >&2; continue; }
    printf '%s\0' "$_jt_dir"
  done < <(jq -r '.[].file' "$TARGET_JSON" | sort -u)
}

# Convert one topic directory to page.json via the adapter's topic_to_json
# and queue it for the later validate/assets phases. $1 is the topic dir
# (a trailing slash is allowed), $2 the label shown in the progress line.
# Anything topic_to_json writes to stderr is echoed through and stored as
# the topic's .metadata warnings. The conversion goes via a temp file, so
# a topic_to_json failure or a topic with no parseable posts (e.g. a
# Wayback error page) leaves an existing page.json untouched rather than
# replacing it with a broken or empty one. Returns non-zero when the topic
# was skipped for either of those reasons.
convert_topic_dir() {
  local topic_dir="${1%/}"
  local label="$2"
  local out tmp warn_file count

  out="$topic_dir/page.json"
  tmp="$out.tmp.$$"
  warn_file="$(mktemp)"

  printf 'Converting %s\n' "$label"
  if ! topic_to_json "$topic_dir" > "$tmp" 2>"$warn_file"; then
    [ -s "$warn_file" ] && cat "$warn_file" >&2
    rm -f "$tmp" "$warn_file"
    return 1
  fi
  [ -s "$warn_file" ] && cat "$warn_file" >&2

  count="$(jq '.posts | length' "$tmp" 2>/dev/null || echo 0)"
  if [ "$count" -eq 0 ]; then
    printf '  skipping topic: no parseable posts\n'
    rm -f "$tmp" "$warn_file"
    return 1
  fi

  mv "$tmp" "$out"
  sync_meta_set_warnings "$(get_metadata_path "$topic_dir")" "$(cat "$warn_file")"
  rm -f "$warn_file"
  worklist_add_page_dir "$topic_dir"
}

# One parallel_for_each job of convert_topic_dirs.
convert_topic_dir_job() {
  local topic_dir="${1%/}"
  convert_topic_dir "$topic_dir" "${topic_dir#"$OUTPUT_DIR"/}"
}

# Converts the NUL-separated topic dirs on stdin in parallel jobs. A topic that
# fails is skipped, and the others are still converted. Feed this with `< <(...)`
# and not a pipe: in a pipe's subshell, parallel_jobs_stop could not reach the jobs.
convert_topic_dirs() {
  local list_file
  list_file="$(mktemp -p "${PANDOC_POOL_DIR:-${TMPDIR:-/tmp}}")"
  cat > "$list_file"
  parallel_for_each convert_topic_dir_job "$list_file" continue || true
  rm -f "$list_file"
}

# Shared JSON-report-target handler for adapters that use topic_to_json
# rather than thread_to_json. Reads unique page.json paths from TARGET_JSON
# and converts each containing directory. Adapter run_convert_mode
# overrides call this and return immediately afterwards.
convert_topics_from_json_target() {
  convert_topic_dirs < <(json_target_dirs)
}

# Shared run_convert_mode body for topic_to_json adapters whose topic dirs
# all sit directly under a single board dir, named after the first entry
# in BOARDS. Adapters with that layout delegate their run_convert_mode
# override here; those that spread topics over several board dirs (see
# converters/broodwarai.sh) walk the tree themselves and call
# convert_topic_dirs directly.
run_convert_mode_single_board_topics() {
  local board_id board_name board_dir

  : "${OUTPUT_DIR:?OUTPUT_DIR is required}"
  [ -d "$OUTPUT_DIR" ] || { echo "Output dir not found: $OUTPUT_DIR" >&2; exit 1; }

  # JSON report target: convert only the topic dirs listed in the report.
  if [ -n "${TARGET_JSON:-}" ]; then
    convert_topics_from_json_target
    return
  fi

  : "${BOARDS:?BOARDS is required}"
  board_id="$(echo "$BOARDS" | awk '{print $1}')"
  board_name="$(get_board_name "$board_id" | sanitize_filepath)"
  board_dir="$OUTPUT_DIR/${board_id} - ${board_name}"
  [ -d "$board_dir" ] || { echo "Board dir not found: $board_dir" >&2; exit 1; }

  convert_topic_dirs < <(
    for topic_dir in "$board_dir"/*/; do
      [ -d "$topic_dir" ] || continue
      name="$(basename "$topic_dir")"
      tid="${name%% - *}"
      case "$tid" in
        ""|*[!0-9]*) continue ;;
      esac

      printf '%s\0' "$topic_dir"
    done
  )
}

run_convert_mode() {
  local target="${1:-}"
  local scan_root

  # JSON report target: convert only the page dirs listed in the report.
  if [ -n "${TARGET_JSON:-}" ]; then
    convert_pages_from_json_target
    return
  fi

  if [ -n "$target" ]; then
    if [ -f "$target" ]; then
      [ "$(basename "$target")" = "page.html" ] || {
        echo "--target file must be named page.html: $target" >&2
        exit 1
      }
      convert_page_dir "$(dirname "$target")"
      return
    fi
    if [ -d "$target" ]; then
      scan_root="$target"
    else
      echo "Target not found: $target" >&2
      exit 1
    fi
  else
    [ -d "$OUTPUT_DIR" ] || {
      echo "Output dir not found: $OUTPUT_DIR" >&2
      exit 1
    }
    scan_root="$OUTPUT_DIR"
  fi

  local list_file
  list_file="$(mktemp -p "${PANDOC_POOL_DIR:-${TMPDIR:-/tmp}}")"
  printf 'Scanning %s for pages...\n' "$scan_root"
  find "$scan_root" -type f -name 'page.html' -printf '%h\0' > "$list_file"
  printf 'Found %s pages\n' "$(tr -cd '\0' < "$list_file" | wc -c)"
  parallel_for_each convert_page_dir "$list_file" stop
  rm -f "$list_file"
}
