CLR_WHITE='\033[1;37m'
CLR_GREY='\033[0;90m'
CLR_RED='\033[0;31m'
CLR_GREEN='\033[0;32m'
CLR_YELLOW='\033[0;33m'
CLR_RESET='\033[0m'

# Prefix inherited by children at each nesting level.
# Set automatically by log_tree_line when printing a connector.
_lvl2_pre=""
_lvl3_pre=""

# Print a tree-formatted line.
#   $1 = nesting level (1, 2 or 3)
#   $2 = is_last (1 if last child, 0 otherwise)
#   remaining args = message (interpreted by printf %b)
log_tree_line() {
  _tl_level="$1"; _tl_last="$2"; shift 2
  if [ "$_tl_last" -eq 1 ]; then
    _tl_conn='└── '; _tl_cont='    '
  else
    _tl_conn='├── '; _tl_cont='│   '
  fi
  case "$_tl_level" in
    1) printf "${_tl_conn}%b\n" "$*";                      _lvl2_pre="$_tl_cont" ;;
    2) printf "${_lvl2_pre}${_tl_conn}%b\n" "$*";          _lvl3_pre="${_lvl2_pre}${_tl_cont}" ;;
    3) printf "${_lvl3_pre}${_tl_conn}%b\n" "$*" ;;
  esac
}

# Same as log_tree_line, but emits no trailing newline so the caller can
# append a suffix (e.g. a result code) to the same line later.
log_tree_line_nonl() {
  _tl_level="$1"; _tl_last="$2"; shift 2
  if [ "$_tl_last" -eq 1 ]; then
    _tl_conn='└── '; _tl_cont='    '
  else
    _tl_conn='├── '; _tl_cont='│   '
  fi
  case "$_tl_level" in
    1) printf "${_tl_conn}%b" "$*";                        _lvl2_pre="$_tl_cont" ;;
    2) printf "${_lvl2_pre}${_tl_conn}%b" "$*";            _lvl3_pre="${_lvl2_pre}${_tl_cont}" ;;
    3) printf "${_lvl3_pre}${_tl_conn}%b" "$*" ;;
  esac
}

# Fetches a URL, retrying a bounded number of times on transient
# problems (timeouts, connection-refused, and the HTTP 408/429/500/
# 502/503/504 codes curl treats as retryable). curl backs off between
# attempts on its own (1s, 2s, 4s, ...) and honors a Retry-After
# response header if the server sends one, so this stays polite rather
# than hammering the server. A failure that survives all retries is
# reported on stderr and the caller still fails via the non-zero exit
# (scripts run with `set -eu`).
#
# HTTP error statuses count as failures, so that an error page is never
# mistaken for content. 404 and 410 say the page is gone rather than
# temporarily unavailable, which is reported as exit status FETCH_RC_GONE
# so that callers can tell the two apart.
FETCH_RC_GONE=200

fetch_url() {
  local url="$1" err_file rc=0
  err_file="$(mktemp)"
  curl -sS -L --fail --retry 3 --retry-connrefused --retry-max-time 120 \
    --connect-timeout 15 --max-time 60 "$url" 2>"$err_file" || rc=$?
  if [ "$rc" -eq 22 ] && LC_ALL=C grep -qE 'error: (404|410)' "$err_file"; then
    rc="$FETCH_RC_GONE"
  elif [ "$rc" -ne 0 ]; then
    printf 'fetch_url: failed to fetch %s after retries (curl exit %d): %s\n' \
      "$url" "$rc" "$(cat "$err_file")" >&2
  fi
  rm -f "$err_file"
  return "$rc"
}

# Prints why the HTML in $1 is not a usable forum page, or nothing if it
# looks fine. A successful response can still be useless: an empty body,
# a cut-off document, or an error page served with status 200. Adapters
# can recognize their forum's own error pages by defining
# adapter_page_error_reason, which prints a reason given the HTML in $1.
forum_page_error_reason() {
  local html="$1"
  if [ -z "$html" ]; then
    echo "empty response"
  elif ! printf '%s' "$html" | LC_ALL=C grep -qi '</html>'; then
    echo "no closing </html> tag"
  elif declare -F adapter_page_error_reason >/dev/null; then
    adapter_page_error_reason "$html"
  fi
}

# Like fetch_url, but also fails on a response that is not a usable forum
# page. Use this for anything that gets stored or parsed as a forum page.
fetch_forum_page() {
  local url="$1" html reason
  html="$(fetch_url "$url")" || return $?
  reason="$(forum_page_error_reason "$html")"
  if [ -n "$reason" ]; then
    printf 'fetch_forum_page: rejecting %s: %s\n' "$url" "$reason" >&2
    return 1
  fi
  printf '%s' "$html"
}

ensure_dir() {
  mkdir -p "$1"
}

# Re-encode the file at $1 to valid UTF-8, in place. Wayback captures of
# late-90s/early-2000s pages are often served without a charset and are
# frequently actually Windows-1252, not UTF-8 (curly quotes, accented
# letters typed straight from a Windows editor); try utf-8 first so
# genuinely UTF-8 pages are left alone, then cp1252, then latin-1 (which
# never fails) as a last resort. This matters beyond display: jq's -R (raw
# string) input mode silently replaces any invalid UTF-8 byte with U+FFFD
# rather than erroring, so anything parsed here that later flows through
# adapter_meta_save's jq pipeline into .metadata would otherwise lose data
# permanently and unrecoverably (unlike page.json, .metadata has no raw
# HTML fallback to re-derive the original byte from later).
decode_to_utf8() {
  python3 -c '
import sys
path = sys.argv[1]
data = open(path, "rb").read()
for enc in ("utf-8", "cp1252"):
    try:
        text = data.decode(enc)
        break
    except UnicodeDecodeError:
        continue
else:
    text = data.decode("latin-1")
open(path, "w", encoding="utf-8").write(text)
' "$1"
}

decode_html() {
  sed -E \
    -e 's/&#0*39;/'"'"'/g' \
    -e 's/&quot;/"/g' \
    -e 's/&#0*34;/"/g' \
    -e 's/&gt;/>/g' \
    -e 's/&#0*62;/>/g' \
    -e 's/&lt;/</g' \
    -e 's/&#0*60;/</g' \
    -e 's/&#0*92;/\\/g' \
    -e 's/&#0*37;/%/g' \
    -e 's/&amp;/\&/g' \
    -e 's/&#0*38;/\&/g'
}

sanitize_filepath() {
  LC_ALL=C tr '/' '-' \
  | LC_ALL=C tr -d '\r' \
  | LC_ALL=C sed -E 's/[<>:"\\|?*]/_/g' \
  | LC_ALL=C tr -c '[:print:]\n' '_'
}

get_metadata_path() {
  echo "$1/.metadata"
}

find_thread_dir() {
  board_dir="$1"
  thread_id="$2"

  find "$board_dir" -mindepth 1 -maxdepth 1 -type d -name "$thread_id - *" | head -1
}

find_board_dir() {
  find "$OUTPUT_DIR" -mindepth 1 -maxdepth 1 -type d -name "$1 - *" | head -1
}

extract_content_media_json() {
  python3 -c '
import json
import re
import sys

text = sys.stdin.read()

image_pattern = re.compile(r"!\[(?:[^\[\]\\]|\\[\s\S]|\[(?:[^\[\]\\]|\\[\s\S])*\])*\]\(([^)\s]+)(?:\s+\"[^\"]*\")?\)")
link_pattern = re.compile(r"(?<!\!)\[(?:[^\[\]\\]|\\[\s\S]|\[(?:[^\[\]\\]|\\[\s\S])*\])*\]\(([^)\s]+)(?:\s+\"[^\"]*\")?\)")
autolink_pattern = re.compile(r"<(https?://[^>]+)>")

images = list(dict.fromkeys(image_pattern.findall(text)))
links = list(dict.fromkeys(
    link_pattern.findall(text) + autolink_pattern.findall(text)
))

json.dump({"images": images, "links": links}, sys.stdout, ensure_ascii=False)
'
}


# Removes the backslashes in front of quotes inside HTML tags on stdin. Some
# forums stored posts with their tag quotes escaped, one more level for each time
# the post was quoted (<img src=\"x\\">), or with a stray backslash before a
# closing quote (<a href="x\">). Browsers cope, but pandoc reads the backslashes
# as part of the URLs. Only tags are changed, not the text of the post.
unescape_html_tag_quotes() {
  perl -0777 -pe 's{<[a-zA-Z][^<>]*\\[^<>]*>}{ (my $tag = $&) =~ s/\\+(["\x27])/$1/g; $tag }ge'
}

# --- Parallel page processing ------------------------------------------------

# Number of pages processed at once by --convert/--validate.
parallel_job_count() {
  printf '%s' "${FORUM_JOBS:-$(nproc)}"
}

# Starts one long-lived pandoc worker per job slot (see lib/pandoc_worker.lua).
# The FIFOs are held open read-write here, so a client never blocks on open.
pandoc_pool_start() {
  local slot jobs
  [ -z "${PANDOC_POOL_DIR:-}" ] || return 0
  jobs="$(parallel_job_count)"
  PANDOC_POOL_DIR="$(mktemp -d)"
  PANDOC_POOL_PIDS=()
  PANDOC_POOL_FDS=()
  export PANDOC_POOL_DIR
  for ((slot = 0; slot < jobs; slot++)); do
    mkdir "$PANDOC_POOL_DIR/$slot"
    mkfifo "$PANDOC_POOL_DIR/$slot/in" "$PANDOC_POOL_DIR/$slot/out"
    exec {_pp_in}<>"$PANDOC_POOL_DIR/$slot/in" {_pp_out}<>"$PANDOC_POOL_DIR/$slot/out"
    PANDOC_POOL_FDS+=("$_pp_in" "$_pp_out")
    # TMPDIR: each start of `pandoc lua` leaves an empty history file behind.
    TMPDIR="$PANDOC_POOL_DIR" pandoc lua ./lib/pandoc_worker.lua \
      <"$PANDOC_POOL_DIR/$slot/in" >"$PANDOC_POOL_DIR/$slot/out" 2>/dev/null {_pp_in}<&- {_pp_out}<&- &
    PANDOC_POOL_PIDS+=("$!")
  done
}

pandoc_pool_stop() {
  local fd
  # The jobs go first: one left running would wait on a worker that is gone, and
  # then write its page from a pool directory that is gone too.
  parallel_jobs_stop
  [ -n "${PANDOC_POOL_DIR:-}" ] || return 0
  kill "${PANDOC_POOL_PIDS[@]}" 2>/dev/null || true
  wait "${PANDOC_POOL_PIDS[@]}" 2>/dev/null || true
  for fd in "${PANDOC_POOL_FDS[@]}"; do exec {fd}>&-; done
  rm -rf "$PANDOC_POOL_DIR"
  PANDOC_POOL_DIR=""
}

# Reports a conversion that produced no usable output. The callers run this at
# the middle of a pipeline, where the exit status is lost, so it is also recorded
# in $PANDOC_FAILURE_FILE for convert_page_dir to find.
pandoc_convert_failed() {
  printf 'pandoc_convert: %s\n' "$1" >&2
  [ -z "${PANDOC_FAILURE_FILE:-}" ] || printf '%s\n' "$1" >> "$PANDOC_FAILURE_FILE"
  return 1
}

# The pandoc CLI, plus lib/pandoc_breaks.lua when reading html (the workers in
# lib/pandoc_worker.lua run the same filter).
pandoc_cli() {
  local from="$1" to="$2"
  case "$from" in
    html*) pandoc --from="$from" --to="$to" --wrap=none --lua-filter=./lib/pandoc_breaks.lua ;;
    *)     pandoc --from="$from" --to="$to" --wrap=none ;;
  esac
}

# Same as `pandoc_cli $1 $2`, stdin to stdout, through this
# job slot's worker when there is one and the real CLI otherwise. A worker that
# does not answer is marked dead, so the slot uses the CLI from then on. Returns
# non-zero, without output, if neither of them could convert the input.
pandoc_convert() {
  local from="$1" to="$2" slot_dir status=""
  if [ -z "${PANDOC_POOL_DIR:-}" ] || [ -z "${PANDOC_SLOT:-}" ] \
     || [ -e "$PANDOC_POOL_DIR/$PANDOC_SLOT/dead" ]; then
    pandoc_cli "$from" "$to" \
      || pandoc_convert_failed "pandoc failed (exit $?)"
    return
  fi
  slot_dir="$PANDOC_POOL_DIR/$PANDOC_SLOT"
  if ! { cat > "$slot_dir/req.in"; } 2>/dev/null; then
    cat > /dev/null # The writer upstream should not die of a broken pipe.
    pandoc_convert_failed "pandoc pool directory is gone: $slot_dir"
    return
  fi
  if ! { printf '%s\t%s\t%s\t%s\n' "$from" "$to" "$slot_dir/req.in" "$slot_dir/req.out" > "$slot_dir/in"; } 2>/dev/null; then
    pandoc_convert_failed "pandoc pool directory is gone: $slot_dir"
    return
  fi
  if ! { IFS= read -r -t 300 status < "$slot_dir/out"; } 2>/dev/null; then
    { : > "$slot_dir/dead"; } 2>/dev/null || true
  fi
  if [ "$status" = "OK" ]; then
    cat "$slot_dir/req.out"
  elif [ -f "$slot_dir/req.in" ]; then
    pandoc_cli "$from" "$to" < "$slot_dir/req.in" \
      || pandoc_convert_failed "pandoc failed (exit $?)"
  else
    pandoc_convert_failed "pandoc pool directory is gone: $slot_dir"
  fi
}

# The running parallel_for_each jobs, as PID -> job slot. Global so that
# parallel_jobs_stop can reach them from an exit trap.
declare -gA PARALLEL_JOB_SLOTS=()

# Kills every running parallel_for_each job and waits for it. Each job is its own
# process group, so this also reaches the subshells and pipelines inside it.
parallel_jobs_stop() {
  local pid
  for pid in "${!PARALLEL_JOB_SLOTS[@]}"; do
    kill -TERM -- "-$pid" 2>/dev/null || true
  done
  for pid in "${!PARALLEL_JOB_SLOTS[@]}"; do
    wait "$pid" 2>/dev/null || true
    unset "PARALLEL_JOB_SLOTS[$pid]"
  done
}

# Runs `$1 <item>` in up to parallel_job_count background jobs, for each
# NUL-separated item in the file $2, giving each job a free PANDOC_SLOT.
# $3 is "stop" to behave like a `set -e` loop (errexit stays on in the job and
# the first failure stops launching more), or "continue" to run every item with
# errexit off. Returns non-zero if any job failed. Do not call this for "stop"
# as part of an `||`/`if` condition: bash then ignores errexit in the jobs too.
# Each job gets its own process group (set -m). Bash scripts start background jobs
# with SIGINT ignored, so Ctrl-C does not stop them: parallel_jobs_stop has to.
parallel_for_each() {
  local callback="$1" list_file="$2" on_failure="$3"
  local jobs running=0 failed=0 item slot done_pid rc
  local -a free_slots=()

  jobs="$(parallel_job_count)"
  for ((slot = jobs - 1; slot >= 0; slot--)); do free_slots+=("$slot"); done

  while IFS= read -r -d '' item; do
    if [ "$running" -ge "$jobs" ]; then
      rc=0; wait -n -p done_pid "${!PARALLEL_JOB_SLOTS[@]}" || rc=$?
      [ "$rc" -eq 0 ] || failed=1
      free_slots+=("${PARALLEL_JOB_SLOTS[$done_pid]}")
      unset "PARALLEL_JOB_SLOTS[$done_pid]"
      running=$((running - 1))
      [ "$failed" -eq 0 ] || [ "$on_failure" != "stop" ] || break
    fi
    slot="${free_slots[-1]}"
    unset 'free_slots[-1]'
    set -m
    if [ "$on_failure" = "stop" ]; then
      ( export PANDOC_SLOT="$slot"; "$callback" "$item" ) </dev/null &
    else
      ( set +e; export PANDOC_SLOT="$slot"; "$callback" "$item"; exit $? ) </dev/null &
    fi
    PARALLEL_JOB_SLOTS[$!]="$slot"
    set +m
    running=$((running + 1))
  done < "$list_file"

  while [ "$running" -gt 0 ]; do
    rc=0; wait -n -p done_pid "${!PARALLEL_JOB_SLOTS[@]}" || rc=$?
    [ "$rc" -eq 0 ] || failed=1
    unset "PARALLEL_JOB_SLOTS[$done_pid]"
    running=$((running - 1))
  done
  return "$failed"
}
