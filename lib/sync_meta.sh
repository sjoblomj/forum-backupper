# Per-directory JSON metadata for the non-Wayback sync flow.
#
# Each board, thread and page directory holds a `.metadata` file:
#
#   board:  { "max_page_seen": <int>,
#             "threads": { "<tid>": {"tag": "<activity>"}, ... },
#             "adapter": <opaque, optional> }
#
#   thread: { "last_page": <int>,
#             "adapter": <opaque, optional> }
#
#   page:   { "fetched_at": "<ISO 8601 local time>" }
#
# The "adapter" key is reserved for future adapter-owned state; the
# library never inspects it.
#
# The API is stateless: every call reads the file, mutates with jq,
# and writes atomically. Callers pass the .metadata path explicitly.

# Stream the parsed JSON object on stdout, or {} if the file is missing
# or empty.
_sync_meta_read() {
  file="$1"
  [ -s "$file" ] || { echo '{}'; return 0; }
  jq -c '.' "$file"
}

# Atomically write JSON content (read on stdin) to the file.
_sync_meta_write() {
  file="$1"
  tmp="$file.tmp"
  cat > "$tmp"
  mv "$tmp" "$file"
}

sync_meta_get_max_page_seen() {
  _sync_meta_read "$1" | jq -r '.max_page_seen // ""'
}

sync_meta_set_max_page_seen() {
  file="$1"; value="$2"
  _sync_meta_read "$file" \
    | jq --argjson v "$value" '.max_page_seen = $v' \
    | _sync_meta_write "$file"
}

sync_meta_get_thread_tag() {
  file="$1"; tid="$2"
  _sync_meta_read "$file" | jq -r --arg tid "$tid" '.threads[$tid].tag // ""'
}

sync_meta_set_thread_tag() {
  file="$1"; tid="$2"; tag="$3"
  _sync_meta_read "$file" \
    | jq --arg tid "$tid" --arg tag "$tag" \
        '.threads[$tid] = ((.threads[$tid] // {}) + {tag: $tag})' \
    | _sync_meta_write "$file"
}

sync_meta_get_last_page() {
  _sync_meta_read "$1" | jq -r '.last_page // ""'
}

sync_meta_set_last_page() {
  file="$1"; value="$2"
  _sync_meta_read "$file" \
    | jq --argjson v "$value" '.last_page = $v' \
    | _sync_meta_write "$file"
}

sync_meta_get_fetched_at() {
  _sync_meta_read "$1" | jq -r '.fetched_at // ""'
}

sync_meta_set_fetched_at() {
  file="$1"; value="$2"
  _sync_meta_read "$file" \
    | jq --arg v "$value" '.fetched_at = $v' \
    | _sync_meta_write "$file"
}
