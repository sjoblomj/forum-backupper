convert_page_dir() {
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
  fetched_at="$(sync_meta_get_fetched_at "$(get_metadata_path "$page_dir")")"

  printf 'Converting %s\n' "$page_file"
  thread_to_json "$(cat "$page_file")" "$thread_id" "$fetched_at" > "$json_file"
  worklist_add_page_dir "$page_dir"
}

process_page_dir() {
  convert_page_dir "$1"
}

# JSON-report-target handler for standard (page.html-based) adapters that
# use thread_to_json. Called by run_convert_mode when TARGET_JSON is set.
convert_pages_from_json_target() {
  local _jt_dir
  while IFS= read -r _jt_dir; do
    [ -n "$_jt_dir" ] || continue
    _jt_dir="$(dirname "$_jt_dir")"
    [ -d "$_jt_dir" ] || { echo "Directory not found: $_jt_dir" >&2; continue; }
    convert_page_dir "$_jt_dir"
  done < <(jq -r '.[].file' "$TARGET_JSON" | sort -u)
}

# Shared JSON-report-target handler for adapters that use topic_to_json
# rather than thread_to_json. Reads unique page.json paths from TARGET_JSON,
# converts each containing directory via the adapter's topic_to_json, and
# skips topics that produce no parseable posts. Adapter run_convert_mode
# overrides call this and return immediately afterwards.
convert_topics_from_json_target() {
  local _jt_path _jt_dir _jt_out _jt_tmp _jt_count
  while IFS= read -r _jt_path; do
    [ -n "$_jt_path" ] || continue
    _jt_dir="$(dirname "$_jt_path")"
    [ -d "$_jt_dir" ] || { echo "Directory not found: $_jt_dir" >&2; continue; }
    _jt_out="${_jt_dir}/page.json"
    _jt_tmp="${_jt_out}.tmp.$$"
    printf 'Converting %s\n' "$(basename "$_jt_dir")"
    if ! topic_to_json "$_jt_dir" > "$_jt_tmp"; then
      rm -f "$_jt_tmp"
      continue
    fi
    _jt_count="$(jq '.posts | length' "$_jt_tmp" 2>/dev/null || echo 0)"
    if [ "$_jt_count" -eq 0 ]; then
      printf '  skipping topic: no parseable posts\n'
      rm -f "$_jt_tmp"
      continue
    fi
    mv "$_jt_tmp" "$_jt_out"
    worklist_add_page_dir "$_jt_dir"
  done < <(jq -r '.[].file' "$TARGET_JSON" | sort -u)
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

  find "$scan_root" -type f -name 'page.html' -print0 \
    | while IFS= read -r -d '' page_file; do
        convert_page_dir "$(dirname "$page_file")"
      done
}
