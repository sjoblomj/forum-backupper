# In-memory representation of the wayback snapshot metadata
# ($OUTPUT_DIR/.metadata, a single JSON document of the shape:
#   {
#     "snapshots": [ {"url": ..., "ts": ..., "status": ...}, ... ],
#     "adapter":   <opaque value owned by the active adapter, optional>
#   }
# Snapshots are universal to any Wayback-backed source. The optional
# `adapter` field lets the active adapter persist its own derived
# state (e.g. a topic-id -> title cache) across runs.
#
# An adapter that needs persistence defines two hooks:
#   adapter_meta_load <file>  - $1 is the path to a temp file holding
#                               the .adapter JSON value (or "null" if
#                               absent). The adapter parses it and
#                               populates its own in-memory state.
#   adapter_meta_save         - writes a single JSON value to stdout
#                               to be stored as .adapter. May write
#                               "null" or exit silently to omit the
#                               field entirely.
# When the adapter mutates its state it must call wayback_meta_mark_dirty
# so the next flush actually runs.
#
# Snapshots live in three parallel arrays indexed by line number:
WB_URLS=()
WB_TS=()
WB_STATUS=()
WB_DIRTY=0

# Load the existing metadata file into the parallel arrays and let the
# adapter (if it defines adapter_meta_load) restore its own state.
wayback_meta_load() {
  WB_URLS=()
  WB_TS=()
  WB_STATUS=()

  [ -f "$WB_META" ] || return 0

  while IFS=$'\t' read -r u t s; do
    WB_URLS+=("$u")
    WB_TS+=("$t")
    WB_STATUS+=("$s")
  done < <(jq -r '(.snapshots // [])[] | [.url, .ts, (.status // "")] | @tsv' "$WB_META")

  if command -v adapter_meta_load >/dev/null 2>&1; then
    adapter_tmp="$(mktemp)"
    jq -c '.adapter // null' "$WB_META" > "$adapter_tmp"
    adapter_meta_load "$adapter_tmp"
    rm -f "$adapter_tmp"
  fi
}

# Append a new (url, ts) entry with empty status to the in-memory arrays.
wayback_meta_append() {
  WB_URLS+=("$1")
  WB_TS+=("$2")
  WB_STATUS+=("")
  WB_DIRTY=1
}

# Update the status of the entry at index $1 to $2.
wayback_meta_set_status() {
  WB_STATUS[$1]="$2"
  WB_DIRTY=1
}

# Mark the in-memory state as dirty so the next wayback_meta_flush
# actually writes. Adapters call this after mutating their own state.
wayback_meta_mark_dirty() {
  WB_DIRTY=1
}

# Atomically rewrite $WB_META from the in-memory state, including
# whatever the adapter's adapter_meta_save (if defined) emits.
wayback_meta_flush() {
  [ "$WB_DIRTY" -eq 0 ] && return 0

  n="${#WB_URLS[@]}"

  snaps_tmp="$(mktemp)"
  adapter_tmp="$(mktemp)"
  tmp="$(mktemp)"

  {
    i=0
    while [ "$i" -lt "$n" ]; do
      printf '%s\t%s\t%s\n' "${WB_URLS[$i]}" "${WB_TS[$i]}" "${WB_STATUS[$i]}"
      i=$((i + 1))
    done
  } | jq -R -s '
    split("\n") | map(select(length > 0) | split("\t") |
      {url: .[0], ts: .[1], status: (if .[2] == "" then null else .[2] end)})
  ' > "$snaps_tmp"

  if command -v adapter_meta_save >/dev/null 2>&1; then
    adapter_meta_save > "$adapter_tmp"
  fi
  [ -s "$adapter_tmp" ] || printf 'null\n' > "$adapter_tmp"

  jq -n --slurpfile s "$snaps_tmp" --slurpfile a "$adapter_tmp" \
    'if $a[0] == null then {snapshots: $s[0]}
     else {snapshots: $s[0], adapter: $a[0]} end' > "$tmp"

  mv "$tmp" "$WB_META"
  rm -f "$snaps_tmp" "$adapter_tmp"
  WB_DIRTY=0
}

# Returns 0 if $1 is a status string we treat as final (no further retry).
# Empty, "err", "000" (curl-level failure), and 5xx are considered
# transient and will be retried on the next sync run.
wayback_status_is_final() {
  case "$1" in
    ""|err) return 1 ;;
    0*)     return 1 ;;
    5*)     return 1 ;;
    *)      return 0 ;;
  esac
}
