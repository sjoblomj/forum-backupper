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

run_convert_mode() {
  [ -d "$OUTPUT_DIR" ] || {
    echo "Output dir not found: $OUTPUT_DIR" >&2
    exit 1
  }

  find "$OUTPUT_DIR" -type f -name 'page.html' -print0 \
    | while IFS= read -r -d '' page_file; do
        convert_page_dir "$(dirname "$page_file")"
      done
}
