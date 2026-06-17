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

# Topic title decoration. The forum's flat global index, oldindex.html,
# lists every top-level topic with its title:
#   <A HREF=".../wdnget.cgi?<id>"><B><I>AUTHOR:</I> TITLE</A>
# We keep the parsed <id> -> <title> map in _wf_titles, persisted via
# the adapter_meta_load/adapter_meta_save hooks into the shared
# .metadata file (under the "adapter" key). On first call we either
# find them already loaded from .metadata, or fetch the latest 2xx
# Wayback capture of oldindex.html and populate them. The load attempt
# is one-shot per process so a missing/failing fetch isn't retried on
# every topic.
_WF_INDEX_URL="http://www.unet.univie.ac.at/~a8900070/oldindex.html"
declare -A _wf_titles=()
_wf_titles_load_attempted=0

# Restore _wf_titles from the .adapter JSON value in the file at $1.
adapter_meta_load() {
  while IFS=$'\t' read -r tid title; do
    [ -z "$tid" ] && continue
    _wf_titles["$tid"]="$title"
  done < <(jq -r '(.titles // {}) | to_entries[] | [.key, .value] | @tsv' "$1")
}

# Emit _wf_titles as a JSON value for the .adapter field. Returns no
# output (so the .adapter field is omitted) when the cache is empty.
adapter_meta_save() {
  [ "${#_wf_titles[@]}" -eq 0 ] && return 0
  {
    for tid in "${!_wf_titles[@]}"; do
      printf '%s\t%s\n' "$tid" "${_wf_titles[$tid]}"
    done
  } | jq -R -s '
    split("\n") | map(select(length > 0) | split("\t") |
      {key: .[0], value: .[1]}) | from_entries |
    {titles: .}
  '
}

_wf_load_titles_once() {
  [ "$_wf_titles_load_attempted" -eq 1 ] && return 0
  _wf_titles_load_attempted=1

  cached="${#_wf_titles[@]}"
  if [ "$cached" -gt 0 ]; then
    echo "Loaded $cached topic title(s) from .metadata cache"
    return 0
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
  code="$(curl -sL \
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

  while IFS=$'\t' read -r tid title; do
    [ -z "$tid" ] && continue
    _wf_titles["$tid"]="$title"
  done < <(LC_ALL=C tr '\n' ' ' < "$body_tmp" \
    | LC_ALL=C grep -oE 'wdnget\.cgi\?[0-9]+"><B><I>[^<]*:</I> [^<]+</A>' \
    | LC_ALL=C sed -E 's#wdnget\.cgi\?([0-9]+)"><B><I>[^<]*:</I> ([^<]+)</A>#\1\t\2#' \
    | decode_html)
  rm -f "$body_tmp"
  echo "Discovered ${#_wf_titles[@]} topic title(s) from oldindex.html @ $ts"
  [ "${#_wf_titles[@]}" -gt 0 ] && wayback_meta_mark_dirty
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
