#!/usr/bin/env bash
set -eu

ROOT_DIR=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
cd "$ROOT_DIR"

tmp_dir="$(mktemp -d)"
server_pid=""
cleanup() {
  [ -n "$server_pid" ] && kill "$server_pid" 2>/dev/null || true
  rm -rf "$tmp_dir"
}
trap cleanup EXIT HUP INT TERM

# Serves one board listing and a set of threads. While the file "outage"
# exists, thread 2 page 1 is an error page and thread 3 page 2 is empty.
# Thread 4 is always gone. Threads 10 and up always answer 403.
python3 - "$tmp_dir" <<'PY' &
import http.server, pathlib, re, socketserver, sys

tmp = pathlib.Path(sys.argv[1])
ERROR = "<html><title>Oops</title><h1>FORUM ERROR</h1></html>"

class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        outage = (tmp / "outage").exists()
        status, body = 200, ""
        match = re.fullmatch(r"/thread/(\d+)/(\d+)", self.path)
        if self.path.startswith("/board/"):
            ids = (tmp / "listing").read_text().split()
            rows = "".join(f"<t>{i}|tag-{i}</t>" for i in ids)
            body = f"<html><name>Board One</name>{rows}</html>"
        elif match:
            tid, page = int(match[1]), int(match[2])
            pages = {1: 1, 2: 2, 3: 3}.get(tid, 1)
            if tid == 4:
                status = 404
            elif tid >= 10:
                status = 403
            elif outage and (tid, page) == (2, 1):
                body = ERROR
            elif outage and (tid, page) == (3, 2):
                body = ""
            else:
                body = f"<html><title>Thread {tid}</title><pages>{pages}</pages>page {page}</html>"
        else:
            status = 404
        self.send_response(status)
        self.end_headers()
        self.wfile.write(body.encode())

    def log_message(self, *args):
        pass

class Server(socketserver.TCPServer):
    allow_reuse_address = True

with Server(("127.0.0.1", 0), Handler) as server:
    (tmp / "server.port").write_text(str(server.server_address[1]))
    server.serve_forever()
PY
server_pid=$!

while [ ! -s "$tmp_dir/server.port" ]; do
  kill -0 "$server_pid"
  python3 -c 'import time; time.sleep(0.05)'
done
BASE_URL="http://127.0.0.1:$(cat "$tmp_dir/server.port")"
OUTPUT_DIR="$tmp_dir/out"
BOARDS="1"
VERBOSE=false
board_listing="$tmp_dir/listing"

. ./lib/common.sh
. ./lib/sync_meta.sh
. ./lib/worklist.sh
. ./lib/sync.sh

get_board_page_url() { echo "$BASE_URL/board/$1/$2"; }
get_thread_page_url() { echo "$BASE_URL/thread/$1/$2"; }
get_board_name() {
  html="$(fetch_forum_page "$(get_board_page_url "$1" 1)")" || return 1
  printf '%s\n' "$html" | sed -nE 's#.*<name>([^<]+)</name>.*#\1#p'
}
get_thread_title() { echo "Title $2"; }
parse_board_total_pages() { echo 1; }
parse_threads() { grep -oE '<t>[^<]+</t>' | sed -E 's#</?t>##g' || true; }
parse_thread_total_pages() { sed -nE 's#.*<pages>([0-9]+)</pages>.*#\1#p'; }
adapter_page_error_reason() {
  if printf '%s' "$1" | grep -q 'FORUM ERROR'; then echo 'forum error page'; fi
}

reset_counters() {
  SYNC_FAILURES=""
  SYNC_FAILURE_COUNT=0
  SYNC_CONSECUTIVE_FAILURES=0
  SYNC_ABORTED=false
}

board_dir="$OUTPUT_DIR/1 - Board One"
board_meta="$board_dir/.metadata"

# --- Fetching ---
fetch_status=0
fetch_url "$BASE_URL/thread/4/1" >/dev/null || fetch_status=$?
[ "$fetch_status" -eq "$FETCH_RC_GONE" ]

fetch_status=0
fetch_url "$BASE_URL/thread/10/1" >/dev/null 2>&1 || fetch_status=$?
[ "$fetch_status" -ne 0 ]
[ "$fetch_status" -ne "$FETCH_RC_GONE" ]

[ -z "$(forum_page_error_reason '<html>fine</HTML>')" ]
[ "$(forum_page_error_reason '')" = "empty response" ]
[ "$(forum_page_error_reason '<html>cut off')" = "no closing </html> tag" ]
[ "$(forum_page_error_reason '<html>FORUM ERROR</html>')" = "forum error page" ]

# --- A sync during an outage stores nothing bad and keeps going ---
touch "$tmp_dir/outage"
echo "1 2 3 4" > "$board_listing"
worklist_init
run_sync_mode > /dev/null 2>&1

[ -f "$board_dir/1 - Title 1/1/page.html" ]
[ "$(sync_meta_get_thread_tag "$board_meta" 1)" = "tag-1" ]

# Page 1 failed: no directory at all, and not marked as synced.
[ -z "$(find_thread_dir "$board_dir" 2)" ]
[ -z "$(sync_meta_get_thread_tag "$board_meta" 2)" ]

# Page 2 failed: page 1 kept, resumes from page 2, and not marked as synced.
thread3="$board_dir/3 - Title 3"
[ -f "$thread3/1/page.html" ]
[ ! -e "$thread3/2" ]
[ ! -e "$thread3/3" ]
[ "$(sync_meta_get_last_page "$thread3/.metadata")" = "2" ]
[ -z "$(sync_meta_get_thread_tag "$board_meta" 3)" ]

# Deleted thread: nothing stored and not retried.
[ -z "$(find_thread_dir "$board_dir" 4)" ]
[ "$(sync_meta_get_thread_tag "$board_meta" 4)" = "tag-4" ]

# The board is not complete, and the run reports the failures.
[ -z "$(sync_meta_get_max_page_seen "$board_meta")" ]
[ "$SYNC_FAILURE_COUNT" -eq 2 ]
report_status=0
report="$(sync_report_failures 2>&1)" || report_status=$?
[ "$report_status" -ne 0 ]
printf '%s' "$report" | grep -q 'thread 2'
printf '%s' "$report" | grep -q 'thread 3 page 2'

# --- The next sync finishes the job ---
rm "$tmp_dir/outage"
reset_counters
run_sync_mode > /dev/null 2>&1

[ -f "$board_dir/2 - Title 2/1/page.html" ]
[ -f "$board_dir/2 - Title 2/2/page.html" ]
[ -f "$thread3/3/page.html" ]
[ "$(sync_meta_get_last_page "$thread3/.metadata")" = "3" ]
[ "$(sync_meta_get_thread_tag "$board_meta" 2)" = "tag-2" ]
[ "$(sync_meta_get_thread_tag "$board_meta" 3)" = "tag-3" ]
[ "$(sync_meta_get_max_page_seen "$board_meta")" = "1" ]
sync_report_failures

# --- A failed board name leaves the board's directory alone ---
real_board_name="$(declare -f get_board_name)"
get_board_name() { return 1; }
run_sync_mode > /dev/null 2>&1
[ -d "$board_dir" ]
[ "$(find "$OUTPUT_DIR" -mindepth 1 -maxdepth 1 | wc -l)" -eq 1 ]
[ "$SYNC_FAILURE_COUNT" -eq 1 ]
eval "$real_board_name"
reset_counters

# --- A board page without threads inside the page range is a failure ---
parse_board_total_pages() { echo 2; }
real_parse_threads="$(declare -f parse_threads)"
parse_threads() { if [ "$page" -eq 1 ]; then echo '1|tag-1'; fi; cat > /dev/null; }
sync_meta_clear_max_page_seen "$board_meta"
run_sync_mode > /dev/null 2>&1
[ "$SYNC_FAILURE_COUNT" -eq 1 ]
[ -z "$(sync_meta_get_max_page_seen "$board_meta")" ]
parse_board_total_pages() { echo 1; }
eval "$real_parse_threads"
reset_counters
run_sync_mode > /dev/null 2>&1
[ "$(sync_meta_get_max_page_seen "$board_meta")" = "1" ]
reset_counters

# --- A stored page that was never converted gets queued again ---
page_dir="$board_dir/1 - Title 1/1"
worklist_cleanup
worklist_init
fetch_and_store_thread_page "$board_dir/1 - Title 1" 1 1 1 "$(cat "$page_dir/page.html")" > /dev/null
grep -qxF "$page_dir" "$WORKLIST_FILE"

printf '{"posts":[]}\n' > "$page_dir/page.json"
worklist_cleanup
worklist_init
fetch_and_store_thread_page "$board_dir/1 - Title 1" 1 1 1 "$(cat "$page_dir/page.html")" > /dev/null
[ ! -s "$WORKLIST_FILE" ]
worklist_cleanup

# --- Stops early when the forum seems to be down ---
SYNC_MAX_CONSECUTIVE_FAILURES=2
OUTPUT_DIR="$tmp_dir/down"
echo "10 11 12 13" > "$board_listing"
worklist_init
run_sync_mode > /dev/null 2>&1
$SYNC_ABORTED
[ "$SYNC_FAILURE_COUNT" -eq 2 ]
down_meta="$OUTPUT_DIR/1 - Board One/.metadata"
[ -z "$(sync_meta_get_max_page_seen "$down_meta")" ]
worklist_cleanup
OUTPUT_DIR="$tmp_dir/out"
# sync_board keeps these in globals of the same names.
board_dir="$OUTPUT_DIR/1 - Board One"
board_meta="$board_dir/.metadata"
SYNC_MAX_CONSECUTIVE_FAILURES=5
reset_counters

# --- --reset-failed rewinds threads with bad stored pages ---
: > "$thread3/2/page.html"
: > "$thread3/3/page.html"
echo '<html>FORUM ERROR</html>' > "$board_dir/2 - Title 2/2/page.html"
metadata_before="$(cat "$board_meta" "$thread3/.metadata")"

dry_run_output="$(run_reset_failed_mode true)"
printf '%s' "$dry_run_output" | grep -q "$thread3/2/page.html: empty response"
printf '%s' "$dry_run_output" | grep -q "2 - Title 2/2/page.html: forum error page"
[ "$metadata_before" = "$(cat "$board_meta" "$thread3/.metadata")" ]

run_reset_failed_mode false > /dev/null
[ "$(sync_meta_get_last_page "$thread3/.metadata")" = "2" ]
[ "$(sync_meta_get_last_page "$board_dir/2 - Title 2/.metadata")" = "2" ]
[ -z "$(sync_meta_get_thread_tag "$board_meta" 3)" ]
[ -z "$(sync_meta_get_thread_tag "$board_meta" 2)" ]
[ "$(sync_meta_get_thread_tag "$board_meta" 1)" = "tag-1" ]
[ -z "$(sync_meta_get_max_page_seen "$board_meta")" ]

echo "1 2 3" > "$board_listing"
worklist_init
run_sync_mode > /dev/null 2>&1
worklist_cleanup
sync_report_failures
[ -s "$thread3/2/page.html" ]
[ -s "$thread3/3/page.html" ]
[ -z "$(grep 'FORUM ERROR' "$board_dir/2 - Title 2/2/page.html" || true)" ]
[ "$(run_reset_failed_mode true)" = "No failed pages found." ]

echo "sync_failure_test: ok"
