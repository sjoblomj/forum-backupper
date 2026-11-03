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
#   page:   { "fetched_at": "<ISO 8601 local time>",
#             "warnings": { "<post id>": ["<message>", ...], ... } }
#
# The "adapter" key is reserved for future adapter-owned state; the
# library never inspects it.
#
# The "warnings" key is populated by the converter step from anything
# the adapter's thread_to_json wrote to stderr while converting the
# page (e.g. ambiguous markup normalizations from lib/markup.sh), keyed
# by the post id each warning line is prefixed with ("post <id>: ...";
# lines without that prefix are grouped under the key "unknown"). It is
# read back by the validator so those warnings stay visible on later
# validate-only runs without needing to reconvert. The key is present
# only when there is at least one warning, and a post id is only present
# when it has at least one warning.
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

sync_meta_clear_max_page_seen() {
  file="$1"
  _sync_meta_read "$file" \
    | jq 'del(.max_page_seen)' \
    | _sync_meta_write "$file"
}

sync_meta_clear_thread_tag() {
  file="$1"; tid="$2"
  _sync_meta_read "$file" \
    | jq --arg tid "$tid" 'del(.threads[$tid])' \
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

# Returns the stored warnings as a compact JSON object mapping post id ->
# array of warning messages (possibly {}).
sync_meta_get_warnings() {
  _sync_meta_read "$1" | jq -c '.warnings // {}'
}

# Sets the warnings map from newline-separated text in $2 (one warning
# per line, of the form "post <id>: <message>"; lines without that
# prefix are grouped under the key "unknown"; blank lines are dropped).
# When $2 is empty, the "warnings" key is removed instead of being set
# to an empty object.
sync_meta_set_warnings() {
  file="$1"; content="$2"
  warnings_json='{}'
  [ -n "$content" ] && warnings_json="$(printf '%s\n' "$content" | jq -R -s '
    split("\n")
    | map(select(length > 0))
    | map(
        if test("^post [0-9]+: ") then
          capture("^post (?<pid>[0-9]+): (?<msg>.*)$")
        else
          {pid: "unknown", msg: .}
        end
      )
    | reduce .[] as $item ({}; .[$item.pid] = ((.[$item.pid] // []) + [$item.msg]))
  ')"
  _sync_meta_read "$file" \
    | jq --argjson w "$warnings_json" \
        'if ($w | length) > 0 then .warnings = $w else del(.warnings) end' \
    | _sync_meta_write "$file"
}
