# Adapter for the WarDraft discussion forum, fetched via the Wayback
# Machine. The forum has no board structure: every message is a node in
# a single global threaded discussion. We model it as one synthetic
# board (id "0"). Each message URL is `cgi-bin/wdnget.cgi?<chain>` where
# <chain> is an underscore-separated tree path (e.g. "146", "146_1_2").
# The first segment is the topic id; the rest is the reply chain.

get_board_name() {
  echo "WarDraft discussion forum"
}

extract_topic_id() {
  q="${1##*\?}"
  echo "${q%%_*}"
}

extract_reply_chain() {
  q="${1##*\?}"
  case "$q" in
    *_*) echo "${q#*_}" ;;
    *)   echo "" ;;
  esac
}

filter_url() {
  case "$1" in
    *cgi-bin/wdnget.cgi\?[0-9]*) return 0 ;;
    *) return 1 ;;
  esac
}

is_broken_page() {
  if grep -qE '(DCE - Login fehlgeschlagen|Sorry, an online error occured:</H2><BR>Internal error: Cannot find message.|<H2>Dokument nicht gefunden !</H2>)'; then
    return 0
  fi
  return 1
}

# Topic title decoration and per-post info. The forum's flat global
# index, oldindex.html, lists every message with its author and date,
# and top-level topics additionally carry a title:
#   top-level: <A HREF=".../wdnget.cgi?<id>"><B><I>AUTHOR:</I> TITLE</A>
#                ...<TD>...<TT>DATE</TT>
#   reply:     <A HREF=".../wdnget.cgi?<id>_<chain>"><I>AUTHOR</I></A>
#                ...<TD>...<TT>DATE</TT>
# We keep three parsed maps:
#   _wf_titles                      <topic_id> -> <title>      (top-level only)
#   _wf_authors                     <post_id>  -> <author>     (every row)
#   _wf_dates_orig / _wf_dates_iso  <post_id>  -> raw / ISO 8601 date
# Both are persisted via the adapter_meta_load/adapter_meta_save hooks
# into the shared .metadata file (under the "adapter" key) as
# {titles: {...}, postinfo: {<id>: {author, date_orig, date_iso8601}, ...}}.
# On first call we either find them already loaded from .metadata, or
# fetch the latest 2xx Wayback capture of oldindex.html and populate
# them. The load attempt is one-shot per process so a missing/failing
# fetch isn't retried on every topic.
_WF_INDEX_URL="http://www.unet.univie.ac.at/~a8900070/oldindex.html"
declare -A _wf_titles=()
declare -A _wf_authors=()
declare -A _wf_dates_orig=()
declare -A _wf_dates_iso=()
_wf_titles_load_attempted=0

# Convert WarDraft date strings ("Sat Jul 19 22:14:32 1997", same shape
# used by oldindex.html and the per-post header parsed in
# converters/wardraft-forums.sh) to ISO 8601 UTC. Reads TSV from stdin
# whose last field is the raw date; emits the same TSV with an
# appended ISO 8601 field (or an empty field when the date can't be
# parsed). Used as a pipeline stage by _wf_parse_oldindex.
wardraft_date_to_iso8601() {
  python3 -c '
import sys
from datetime import datetime, timezone
# WarDraft pages are largely Latin-1/Windows-1252; round-trip any
# non-UTF-8 author/title bytes via surrogateescape so a stray 0xf6
# (German umlaut etc.) does not abort the whole pipeline.
sys.stdin.reconfigure(encoding="utf-8", errors="surrogateescape")
sys.stdout.reconfigure(encoding="utf-8", errors="surrogateescape")
for line in sys.stdin:
    line = line.rstrip("\n")
    if not line:
        continue
    parts = line.split("\t")
    date_orig = parts[-1]
    try:
        iso = datetime.strptime(date_orig, "%a %b %d %H:%M:%S %Y") \
            .replace(tzinfo=timezone.utc).isoformat()
    except ValueError:
        iso = ""
    print("\t".join(parts + [iso]))
'
}

# Restore _wf_titles and _wf_authors/_wf_dates_* from the .adapter JSON
# value in the file at $1.
adapter_meta_load() {
  while IFS=$'\t' read -r tid title; do
    [ -z "$tid" ] && continue
    _wf_titles["$tid"]="$title"
  done < <(jq -r '(.titles // {}) | to_entries[] | [.key, .value] | @tsv' "$1")

  while IFS=$'\t' read -r pid author date_orig date_iso; do
    [ -z "$pid" ] && continue
    _wf_authors["$pid"]="$author"
    _wf_dates_orig["$pid"]="$date_orig"
    _wf_dates_iso["$pid"]="$date_iso"
  done < <(jq -r '
    (.postinfo // {}) | to_entries[]
    | [.key, (.value.author // ""), (.value.date_orig // ""), (.value.date_iso8601 // "")]
    | @tsv
  ' "$1")
}

# Emit _wf_titles and _wf_authors/_wf_dates_* as a JSON value for the
# .adapter field. Returns no output (so the .adapter field is omitted)
# when both caches are empty.
adapter_meta_save() {
  [ "${#_wf_titles[@]}" -eq 0 ] && [ "${#_wf_authors[@]}" -eq 0 ] && return 0
  titles_tmp="$(mktemp)"
  postinfo_tmp="$(mktemp)"
  {
    for tid in "${!_wf_titles[@]}"; do
      printf '%s\t%s\n' "$tid" "${_wf_titles[$tid]}"
    done
  } | jq -R -s '
    split("\n") | map(select(length > 0) | split("\t") |
      {key: .[0], value: .[1]}) | from_entries
  ' > "$titles_tmp"
  {
    for pid in "${!_wf_authors[@]}"; do
      printf '%s\t%s\t%s\t%s\n' \
        "$pid" "${_wf_authors[$pid]}" \
        "${_wf_dates_orig[$pid]:-}" "${_wf_dates_iso[$pid]:-}"
    done
  } | jq -R -s '
    split("\n") | map(select(length > 0) | split("\t") |
      {key: .[0], value: {author: .[1], date_orig: .[2], date_iso8601: .[3]}})
    | from_entries
  ' > "$postinfo_tmp"
  jq -n --slurpfile t "$titles_tmp" --slurpfile p "$postinfo_tmp" \
    '{titles: $t[0], postinfo: $p[0]}'
  rm -f "$titles_tmp" "$postinfo_tmp"
}

# Parse oldindex.html at the path given as $1 and populate _wf_titles /
# _wf_authors / _wf_dates_orig / _wf_dates_iso from it. Must be invoked
# in the same shell (not via a pipe), otherwise the array mutations
# would be discarded with the subshell.
_wf_parse_oldindex() {
  src_file="$1"
  flat_tmp="$(mktemp)"
  LC_ALL=C tr '\n' ' ' < "$src_file" > "$flat_tmp"

  while IFS=$'\t' read -r tid title; do
    [ -z "$tid" ] && continue
    _wf_titles["$tid"]="$title"
  done < <(LC_ALL=C grep -oE 'wdnget\.cgi\?[0-9]+"><B><I>[^<]*:</I> [^<]+</A>' "$flat_tmp" \
    | LC_ALL=C sed -E 's#wdnget\.cgi\?([0-9]+)"><B><I>[^<]*:</I> ([^<]+)</A>#\1\t\2#' \
    | decode_html)

  while IFS=$'\t' read -r pid author date_orig date_iso; do
    [ -z "$pid" ] && continue
    _wf_authors["$pid"]="$author"
    _wf_dates_orig["$pid"]="$date_orig"
    _wf_dates_iso["$pid"]="$date_iso"
  done < <(LC_ALL=C grep -oE 'wdnget\.cgi\?[0-9]+"><B><I>[^<]*:</I> [^<]+</A></TD><TD>[^<]*<TT>[^<]+</TT>' "$flat_tmp" \
    | LC_ALL=C sed -E 's#wdnget\.cgi\?([0-9]+)"><B><I>([^<]*):</I> [^<]+</A></TD><TD>[^<]*<TT>([^<]+)</TT>#\1\t\2\t\3#' \
    | decode_html \
    | wardraft_date_to_iso8601)

  while IFS=$'\t' read -r pid author date_orig date_iso; do
    [ -z "$pid" ] && continue
    _wf_authors["$pid"]="$author"
    _wf_dates_orig["$pid"]="$date_orig"
    _wf_dates_iso["$pid"]="$date_iso"
  done < <(LC_ALL=C grep -oE 'wdnget\.cgi\?[0-9]+(_[0-9]+)+"><I>[^<]+</I></A></TD><TD>[^<]*<TT>[^<]+</TT>' "$flat_tmp" \
    | LC_ALL=C sed -E 's#wdnget\.cgi\?([0-9_]+)"><I>([^<]+)</I></A></TD><TD>[^<]*<TT>([^<]+)</TT>#\1\t\2\t\3#' \
    | decode_html \
    | wardraft_date_to_iso8601)

  rm -f "$flat_tmp"
}

_wf_load_titles_once() {
  [ "$_wf_titles_load_attempted" -eq 1 ] && return 0
  _wf_titles_load_attempted=1

  cached_titles="${#_wf_titles[@]}"
  cached_posts="${#_wf_authors[@]}"
  if [ "$cached_titles" -gt 0 ] && [ "$cached_posts" -gt 0 ]; then
    echo "Loaded $cached_titles topic title(s) and $cached_posts post info entry(ies) from .metadata cache"
    return 0
  fi
  if [ "$cached_titles" -gt 0 ] && [ "$cached_posts" -eq 0 ]; then
    echo "Loaded $cached_titles topic title(s) from .metadata cache; postinfo missing, refetching oldindex.html"
  fi

  echo "Loading topic title index from oldindex.html (CDX)..."
  t0="$(date +%s%3N)"
  ts="$(wayback_cdx_list_snapshots "$_WF_INDEX_URL" | tail -1)"
  t1="$(date +%s%3N)"
  echo "  CDX query done ($((t1 - t0)) ms)"
  if [ -z "$ts" ]; then
    echo "  WARN: no oldindex.html capture found; topic dirs will use ids only" >&2
    return 0
  fi

  echo "Fetching oldindex.html @ $ts..."
  t2="$(date +%s%3N)"
  fetch_url="https://web.archive.org/web/${ts}id_/${_WF_INDEX_URL}"
  body_tmp="$(mktemp)"
  code="$(curl -sL --retry 3 --retry-connrefused --connect-timeout 15 \
    -A "${WAYBACK_USER_AGENT:-forum-backupper}" \
    -o "$body_tmp" \
    -w '%{http_code}' \
    --max-time "${WAYBACK_FETCH_TIMEOUT:-60}" \
    "$fetch_url" 2>/dev/null || echo 000)"
  t3="$(date +%s%3N)"
  echo "  Fetch done ($((t3 - t2)) ms)"

  if [ "$code" != "200" ]; then
    echo "  WARN: oldindex.html @ $ts returned HTTP $code" >&2
    rm -f "$body_tmp"
    return 0
  fi

  decode_to_utf8 "$body_tmp"
  _wf_parse_oldindex "$body_tmp"
  rm -f "$body_tmp"
  echo "Discovered ${#_wf_titles[@]} topic title(s) and ${#_wf_authors[@]} post info entry(ies) from oldindex.html @ $ts"
  { [ "${#_wf_titles[@]}" -gt 0 ] || [ "${#_wf_authors[@]}" -gt 0 ]; } && wayback_meta_mark_dirty
}

topic_dirname_preload() {
  _wf_load_titles_once
}

topic_dirname() {
  _wf_load_titles_once
  tid="$1"
  if [ -n "${_wf_titles[$tid]:-}" ]; then
    safe_title="$(printf '%s' "${_wf_titles[$tid]}" | sanitize_filepath)"
    printf '%s - %s' "$tid" "$safe_title"
  else
    printf '%s' "$tid"
  fi
}
