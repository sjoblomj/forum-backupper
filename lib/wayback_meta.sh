# In-memory representation of the wayback snapshot metadata
# ($OUTPUT_DIR/.metadata, JSONL with fields: url, ts, status).
#
# Parallel arrays indexed by line number:
WB_URLS=()
WB_TS=()
WB_STATUS=()
WB_DIRTY=0

# Load the existing metadata file into the parallel arrays.
# Uses a single jq invocation rather than one per line.
wayback_meta_load() {
  WB_URLS=()
  WB_TS=()
  WB_STATUS=()

  [ -f "$WB_META" ] || return 0

  while IFS=$'\t' read -r u t s; do
    WB_URLS+=("$u")
    WB_TS+=("$t")
    WB_STATUS+=("$s")
  done < <(jq -r '[.url, .ts, (.status // "")] | @tsv' "$WB_META")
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

# Atomically rewrite $WB_META from the in-memory arrays.
wayback_meta_flush() {
  [ "$WB_DIRTY" -eq 0 ] && return 0

  n="${#WB_URLS[@]}"
  [ "$n" -eq 0 ] && { WB_DIRTY=0; return 0; }

  tmp="$(mktemp)"
  {
    i=0
    while [ "$i" -lt "$n" ]; do
      printf '%s\t%s\t%s\n' "${WB_URLS[$i]}" "${WB_TS[$i]}" "${WB_STATUS[$i]}"
      i=$((i + 1))
    done
  } | jq -R -c 'split("\t") | {url: .[0], ts: .[1], status: (if .[2] == "" then null else .[2] end)}' > "$tmp"
  mv "$tmp" "$WB_META"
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
