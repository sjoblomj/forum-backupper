# CDX (Wayback Machine) query helpers used by the wayback sync flow.
#
# All functions here are forum-agnostic. The adapter is consulted only
# through the filter_url callback exported by the adapter file.

CDX_ENDPOINT="https://web.archive.org/cdx/search/cdx"
CDX_PAGE_LIMIT=10000
CDX_INTER_PAGE_DELAY=1

# Stream `<url>\t<timestamp>` lines for every HTTP-200 capture under
# $WAYBACK_URL_PREFIX. Honours optional FROM_DATE / TO_DATE. Paginated
# via showResumeKey. URLs are passed through the adapter's filter_url;
# only kept rows are emitted.
#
# WAYBACK_URL_PREFIX may hold several space-separated targets, which are
# queried one after the other. WAYBACK_MATCH_TYPE sets the CDX matchType
# for all of them: "prefix" (the default) matches URLs starting with the
# target, "domain" matches every URL on the host and its subdomains.
#
# Progress and warnings are printed to stderr; the parseable stream
# goes to stdout.
wayback_cdx_stream_snapshots() {
  local target
  for target in $WAYBACK_URL_PREFIX; do
    wayback_cdx_stream_target "$target"
  done
}

# Stream the kept captures of a single CDX target $1; see above.
wayback_cdx_stream_target() {
  target="$1"
  resume=""
  page=0
  raw=0
  kept=0

  while :; do
    page=$((page + 1))
    tmp="$(mktemp)"

    code="$(curl -sG "$CDX_ENDPOINT" \
      --data-urlencode "url=$target" \
      --data-urlencode "matchType=${WAYBACK_MATCH_TYPE:-prefix}" \
      --data-urlencode 'fl=original,timestamp' \
      --data-urlencode 'filter=statuscode:200' \
      --data-urlencode 'output=text' \
      --data-urlencode "limit=$CDX_PAGE_LIMIT" \
      --data-urlencode 'showResumeKey=true' \
      ${FROM_DATE:+--data-urlencode "from=$FROM_DATE"} \
      ${TO_DATE:+--data-urlencode "to=$TO_DATE"} \
      ${resume:+--data-urlencode "resumeKey=$resume"} \
      -o "$tmp" -w '%{http_code}' --max-time 120 2>/dev/null || echo 0)"

    # The "Temporarily Offline" page is HTML; CDX text output never is.
    if [ "$code" = "200" ] && [ "$(head -c 1 "$tmp")" = "<" ]; then
      code="200 (HTML error page)"
    fi

    if [ "$code" != "200" ]; then
      printf '  WARN: CDX page %d failed (HTTP %s); retrying in %ss\n' \
        "$page" "$code" "${DELAY_RETRY:-30}" >&2
      rm -f "$tmp"
      sleep "${DELAY_RETRY:-30}"
      page=$((page - 1))
      continue
    fi

    blank="$(grep -n '^$' "$tmp" | head -1 | cut -d: -f1 || true)"
    rows_part="$(mktemp)"
    if [ -n "$blank" ]; then
      head -n $((blank - 1)) "$tmp" > "$rows_part"
      resume="$(tail -n +$((blank + 1)) "$tmp" | tr -d '[:space:]')"
    else
      cat "$tmp" > "$rows_part"
      resume=""
    fi
    rm -f "$tmp"

    while IFS=' ' read -r u ts _rest; do
      [ -z "${u:-}" ] && continue
      raw=$((raw + 1))
      if filter_url "$u"; then
        u="$(normalize_url "$u")"
        printf '%s\t%s\n' "$u" "$ts"
        kept=$((kept + 1))
      fi
    done < "$rows_part"
    rm -f "$rows_part"

    printf '  CDX %s page %d: %d rows seen, %d kept\n' "$target" "$page" "$raw" "$kept" >&2

    [ -z "$resume" ] && break
    sleep "$CDX_INTER_PAGE_DELAY"
  done
}

# Emit one 14-digit timestamp per line for every HTTP-200 capture of $1.
# Honours optional FROM_DATE / TO_DATE. Retries on transient CDX errors
# (5xx / network failure) up to ${MAX_RETRIES:-5} times. Kept as a
# helper for ad-hoc lookups; the discovery flow uses the bulk streamer
# above instead.
wayback_cdx_list_snapshots() {
  url="$1"
  attempts="${MAX_RETRIES:-5}"
  attempt=0

  while :; do
    attempt=$((attempt + 1))
    tmp="$(mktemp)"
    code="$(curl -sG "$CDX_ENDPOINT" \
      --data-urlencode "url=$url" \
      --data-urlencode 'fl=timestamp' \
      --data-urlencode 'filter=statuscode:200' \
      --data-urlencode 'output=text' \
      ${FROM_DATE:+--data-urlencode "from=$FROM_DATE"} \
      ${TO_DATE:+--data-urlencode "to=$TO_DATE"} \
      -o "$tmp" -w '%{http_code}' \
      --max-time 60 2>/dev/null || echo 0)"

    if [ "$code" = "200" ]; then
      grep -E '^[0-9]{14}$' "$tmp" || true
      rm -f "$tmp"
      return 0
    fi

    rm -f "$tmp"
    if [ "$attempt" -ge "$attempts" ]; then
      printf '  WARN: CDX query failed for %s (HTTP %s after %d attempts)\n' \
        "$url" "$code" "$attempt" >&2
      return 0
    fi
    sleep "${DELAY_RETRY:-30}"
  done
}
