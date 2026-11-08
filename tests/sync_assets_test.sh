#!/usr/bin/env bash
set -eu

ROOT_DIR=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
cd "$ROOT_DIR"

. ./lib/common.sh
. ./lib/assets.sh
. ./adapters/staredit.sh

tmp_dir="$(mktemp -d)"
server_pid=""
cleanup() {
  [ -n "$server_pid" ] && kill "$server_pid" 2>/dev/null || true
  rm -rf "$tmp_dir"
}
trap cleanup EXIT HUP INT TERM

# The server logs each request as "<host header> <path>" and keeps the
# highest number of requests it had in flight at once, per host and overall.
port_file="$tmp_dir/server.port"
requests="$tmp_dir/requests"
in_flight="$tmp_dir/in_flight"
python3 - "$port_file" "$requests" "$in_flight" <<'PY' &
import base64, collections, http.server, json, pathlib, socketserver, sys, threading, time, urllib.parse

port_path, requests_path, flight_path = map(pathlib.Path, sys.argv[1:4])
PNG = base64.b64decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aF9sAAAAASUVORK5CYII=")
GIF = base64.b64decode("R0lGODdhAQABAIAAAAAAAP///ywAAAAAAQABAAACAUwAOw==")
lock = threading.Lock()
current = collections.Counter()
peak = collections.Counter()
seen = collections.Counter()

class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.0"
    done = staticmethod(lambda: None)

    def reply(self, status, body=b"", ctype="image/png"):
        self.send_response(status)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        host = self.headers.get("Host", "").split(":")[0]
        if self.path == "/reset-peaks":
            with lock:
                peak.clear()
                flight_path.write_text(json.dumps(peak))
            return self.reply(200)
        with lock:
            with requests_path.open("a") as f:
                f.write("%s %s\n" % (host, self.path))
            seen[self.path] += 1
            current[host] += 1
            current["*"] += 1
            peak[host] = max(peak[host], current[host])
            peak["*"] = max(peak["*"], current["*"])
            flight_path.write_text(json.dumps(peak))
        # A request counts as in flight until its reply starts, since the
        # client may send its next one as soon as it has the reply.
        self.done = lambda: None
        def done():
            with lock:
                current[host] -= 1
                current["*"] -= 1
            self.done = lambda: None
        self.done = done
        try:
            self.route(urllib.parse.urlparse(self.path))
        finally:
            self.done()

    def send_response(self, *args, **kwargs):
        self.done()
        super().send_response(*args, **kwargs)

    def route(self, parsed):
        path = parsed.path
        if path in ("/images/picture.png", "/uploads/avatars/6475.png",
                    "/skins/ranks/3/3.png", "/shared.png"):
            return self.reply(200, PNG)
        if path == "/skins/global_images/smilies/smile.gif":
            return self.reply(200, GIF, "image/gif")
        if path == "/images/not-image.png":
            return self.reply(200, b"<html>no image</html>", "text/html")
        if path == "/files/report.txt":
            return self.reply(200, b"report-body\n", "text/plain")
        if path.startswith("/serial/"):
            time.sleep(0.3)
            return self.reply(200, PNG)
        if path == "/flaky.png":
            if seen[self.path] < 2:
                return self.reply(503)
            return self.reply(200, PNG)
        if path == "/down.png":
            return self.reply(503)
        if path == "/slow.png":
            time.sleep(4)
            return self.reply(200, PNG)
        if path == "/trickle.png":
            # Headers and part of the body, then nothing for a long while.
            self.send_response(200)
            self.send_header("Content-Length", "100000")
            self.end_headers()
            self.wfile.write(PNG)
            self.wfile.flush()
            time.sleep(30)
            return
        if path == "/cdx/search/cdx":
            url = urllib.parse.parse_qs(parsed.query)["url"][0]
            if url.endswith("/old.png"):
                return self.reply(200, b"20010101000000 AAA\n20050101000000 BBB\n", "text/plain")
            return self.reply(200, b"", "text/plain")
        if path.startswith("/web/20050101000000id_/"):
            return self.reply(200, b"<html>captured error page</html>", "text/html")
        if path.startswith("/web/20010101000000id_/"):
            return self.reply(200, GIF, "image/gif")
        self.reply(404)

    def log_message(self, *args):
        pass

class Server(socketserver.ThreadingMixIn, http.server.HTTPServer):
    daemon_threads = True

    def handle_error(self, request, client_address):
        pass  # clients that time out hang up on purpose

with Server(("127.0.0.1", 0), Handler) as httpd:
    port_path.write_text(str(httpd.server_address[1]), encoding="utf-8")
    httpd.serve_forever()
PY
server_pid="$!"

for _ in $(seq 1 50); do
  [ -f "$port_file" ] && break
  sleep 0.1
done
[ -f "$port_file" ]

PORT="$(cat "$port_file")"
BASE_URL="http://127.0.0.1:$PORT"

# Writes a config for $1 (OUTPUT_DIR) and adapter $2, plus any extra lines.
write_conf() {
  local out="$1" adapter="$2"; shift 2
  {
    printf 'BASE_URL="%s"\nADAPTER="%s"\nBOARDS=""\nOUTPUT_DIR="%s"\n' "$BASE_URL" "$adapter" "$out"
    printf 'ASSET_DELAY=0\nASSET_RETRY_DELAY=0\n'
    printf '%s\n' "$@"
  } > "$tmp_dir/conf-$(basename "$out")"
  printf '%s' "$tmp_dir/conf-$(basename "$out")"
}

# Writes a page.json at $1 with one post whose content.images are $2...
write_images_page() {
  local dir="$1"; shift
  mkdir -p "$dir"
  jq -n --args '{posts: [{post: {id: "1"}, content: {images: $ARGS.positional}}]}' "$@" > "$dir/page.json"
}

requests_for() {
  grep -cF " $1" "$requests" || true
}

# --- The original end-to-end case -------------------------------------------

OUTPUT_DIR="$tmp_dir/out"
page_dir="$OUTPUT_DIR/1 - Board/2 - Thread/1"
mkdir -p "$page_dir"

attachment_url="$BASE_URL/files/report.txt"
full_image_url="$BASE_URL/images/picture.png"
fake_image_url="$BASE_URL/images/not-image.png"
missing_image_url="$BASE_URL/images/missing.png"
avatar_url="/uploads/avatars/6475.png?281853398"
smiley_url="/skins/global_images/smilies/smile.gif"
rank_url="/skins/ranks/3/3.png"
profile_id="1"

legacy_attachment_name="123-report.txt"
printf 'report-body\n' > "$page_dir/$legacy_attachment_name"

attachment_name="$(asset_post_local_filename 123 attachment "$attachment_url" "report.txt")"
full_image_name="$(asset_post_local_filename 123 image "$full_image_url")"
fake_image_name="$(asset_post_local_filename 123 image "$fake_image_url")"
missing_image_name="$(asset_post_local_filename 123 image "$missing_image_url")"
avatar_relpath="$(adapter_avatar_target_relpath 123 "$profile_id" "$avatar_url")"
smiley_relpath="$(adapter_image_target_relpath 123 "$smiley_url")"
rank_relpath="$(adapter_image_target_relpath 123 "$rank_url")"

cat > "$page_dir/page.json" <<EOF
{
  "thread_id": "2",
  "title": "Thread",
  "posts": [
    {
      "post": {"id": "123", "num": "1", "url": "$BASE_URL/post/123"},
      "timestamp": {"orig": "now", "iso8601": "2020-01-01T00:00:00"},
      "author": {"name": "User", "profile_id": "1", "rank": "", "avatar_url": "$avatar_url", "signature": ""},
      "content": {
        "orig": "",
        "markdown": "",
        "images": ["$full_image_url", "$smiley_url", "$rank_url", "$fake_image_url", "$missing_image_url"],
        "links": [],
        "attachments": [{"filename_orig": "report.txt", "filename_disk": "$legacy_attachment_name", "url": "$attachment_url", "hits": 1, "size": "1kb"}]
      }
    }
  ]
}
EOF

conf="$(write_conf "$OUTPUT_DIR" staredit)"
output="$(./run.sh --sync-assets "$conf" 2>&1)"

[ -f "$page_dir/$legacy_attachment_name" ]
[ ! -f "$page_dir/$attachment_name" ]
[ -f "$page_dir/$full_image_name" ]
[ ! -f "$page_dir/$fake_image_name" ]
[ ! -f "$page_dir/$missing_image_name" ]
[ -f "$OUTPUT_DIR/$avatar_relpath" ]
[ -f "$OUTPUT_DIR/$smiley_relpath" ]
[ -f "$OUTPUT_DIR/$rank_relpath" ]
[ ! -e "$OUTPUT_DIR/.asset-staging" ]

printf '%s' "$output" | grep -F "did not look like image data" >/dev/null
printf '%s' "$output" | grep -F "asset unavailable" >/dev/null

# The failures are logged in the format --sync-assets --target reads.
log_file="$(printf '%s' "$output" | sed -n 's/^Assets that could not be downloaded are listed in //p')"
[ -f "$log_file" ]
jq -e --arg t "$page_dir/$missing_image_name" 'select(.filename_disk == $t and .http_status == "404")' "$log_file" >/dev/null
jq -e --arg t "$page_dir/$fake_image_name" 'select(.issue == "did not look like image data")' "$log_file" >/dev/null
rm -f "$log_file"

# A second run fetches only what is still missing.
: > "$requests"
output="$(./run.sh --sync-assets "$conf" 2>&1)"
[ "$(requests_for /images/picture.png)" -eq 0 ]
[ "$(requests_for /images/missing.png)" -eq 1 ]
rm -f "$(printf '%s' "$output" | sed -n 's/^Assets that could not be downloaded are listed in //p')"

# Verify the new shared layout: avatar under assets/avatars/<profile_id>/,
# smileys under assets/smileys/, ranks under assets/ranks/.
[ "$avatar_relpath" = "assets/avatars/$profile_id/6475_281853398.png" ]
[ "$smiley_relpath" = "assets/smileys/smile.gif" ]
[ "$rank_relpath" = "assets/ranks/3/3.png" ]

# Own-site absolute URLs share the assets tree; other sites' do not.
[ "$(adapter_image_target_relpath 123 "http://www.staredit.net/images/smilies/1/a.gif")" = "assets/smileys/1/a.gif" ]
[ -z "$(adapter_image_target_relpath 123 "http://www.zoklet.net/bbs/images/smilies/a.gif")" ]
[ -z "$(adapter_image_target_relpath 123 "http://example.com/ranks/a.gif")" ]
[ -z "$(adapter_image_target_relpath 123 "//example.com/smilies/a.gif")" ]

# Campaign Creations: the same rule, with its phpBB and SMF smiley paths.
(
  . ./adapters/campaigncreations.sh
  [ "$(adapter_image_target_relpath 1 "./images/smilies/grin.gif")" = "assets/smileys/grin.gif" ]
  [ "$(adapter_image_target_relpath 1 "http://www.campaigncreations.org/forum/Smileys/classic/grin.gif")" = "assets/smileys/classic/grin.gif" ]
  [ -z "$(adapter_image_target_relpath 1 "http://www.campaigncreations.org/forum/download/file.php?id=1")" ]
  [ -z "$(adapter_image_target_relpath 1 "http://starcraft2.ingame.de/forum/images/smilies/grin.gif")" ]
  [ "$(adapter_image_target_relpath 1 "//cdn.jsdelivr.net/gh/twitter/twemoji@latest/assets/svg/1f600.svg")" = "assets/smileys/twemoji/1f600.svg" ]
)

# Protocol-relative URLs point at their own host, not at BASE_URL.
[ "$(asset_resolve_url "//example.com/a.png")" = "https://example.com/a.png" ]

# The shell helpers and lib/assets.py are one implementation.
[ "$(asset_post_local_filename 7 image "http://ex.com/räksmörgås.png")" = "7-image-$(python3 lib/assets.py short-hash "http://ex.com/räksmörgås.png")-r__ksm__rg__s.png" ]

# --- Wayback boards: assets in each post's page dir ---------------------------
(
  wb_out="$tmp_dir/wb"
  wb_topic="$wb_out/1 - Topic"
  mkdir -p "$wb_topic"
  cat > "$wb_topic/page.json" <<'EOF'
{"posts": [
  {"post": {"id": "7", "page": 2},
   "content": {"images": ["http://example.com/a.png"],
               "attachments": [{"url": "http://example.com/b.zip", "filename_disk": "7-b.zip"}]}},
  {"post": {"id": "9", "chain": "9_10"},
   "content": {"images": ["http://example.com/c.png"], "attachments": null}},
  {"post": {"id": "11"},
   "content": {"images": ["http://example.com/d.png"], "attachments": []}}
]}
EOF
  dests="$(./run.sh --sync-assets --dry-run "$(write_conf "$wb_out" staredit)" | sed -n 's/^  -> //p')"
  printf '%s\n' "$dests" | grep -Fx "$wb_topic/2/$(asset_post_local_filename 7 image http://example.com/a.png)" >/dev/null
  printf '%s\n' "$dests" | grep -Fx "$wb_topic/2/7-b.zip" >/dev/null
  printf '%s\n' "$dests" | grep -Fx "$wb_topic/9_10/$(asset_post_local_filename 9 image http://example.com/c.png)" >/dev/null
  printf '%s\n' "$dests" | grep -Fx "$wb_topic/$(asset_post_local_filename 11 image http://example.com/d.png)" >/dev/null
  [ ! -e "$wb_topic/2" ]
)

# --- A URL that many posts use is fetched once and stored for each ----------
(
  out="$tmp_dir/dedup"
  for i in 1 2 3 4 5; do write_images_page "$out/$i" "$BASE_URL/shared.png"; done
  : > "$requests"
  ./run.sh --sync-assets "$(write_conf "$out" staredit)" >/dev/null 2>&1
  [ "$(requests_for /shared.png)" -eq 1 ]
  [ "$(find "$out" -name '1-image-*-shared.png' | wc -l)" -eq 5 ]
)

# --- One request at a time per host, hosts in parallel -----------------------
(
  out="$tmp_dir/lanes"
  write_images_page "$out/a" "$BASE_URL/serial/1.png" "$BASE_URL/serial/2.png" "$BASE_URL/serial/3.png" \
    "http://localhost:$PORT/serial/4.png" "http://localhost:$PORT/serial/5.png" "http://localhost:$PORT/serial/6.png"
  curl -sf "$BASE_URL/reset-peaks" >/dev/null
  ./run.sh --sync-assets "$(write_conf "$out" staredit)" >/dev/null 2>&1
  [ "$(find "$out" -name '*.png' | wc -l)" -eq 6 ]
  [ "$(jq '."127.0.0.1"' "$in_flight")" -eq 1 ]
  [ "$(jq '.localhost' "$in_flight")" -eq 1 ]
  [ "$(jq '."*"' "$in_flight")" -eq 2 ]

  # ASSET_JOBS=1 also keeps different hosts from running at the same time.
  rm -rf "$out"/a/*.png
  curl -sf "$BASE_URL/reset-peaks" >/dev/null
  ./run.sh --sync-assets "$(write_conf "$out" staredit ASSET_JOBS=1)" >/dev/null 2>&1
  [ "$(jq '."*"' "$in_flight")" -eq 1 ]
)

# --- Temporary failures are retried ASSET_RETRIES times -----------------------
(
  out="$tmp_dir/retry"
  write_images_page "$out/a" "$BASE_URL/flaky.png" "$BASE_URL/down.png"
  : > "$requests"
  ./run.sh --sync-assets "$(write_conf "$out" staredit ASSET_RETRIES=2)" >/dev/null 2>&1
  [ "$(find "$out" -name '*flaky.png' | wc -l)" -eq 1 ]
  [ "$(requests_for /flaky.png)" -eq 2 ]
  [ "$(find "$out" -name '*down.png' | wc -l)" -eq 0 ]
  [ "$(requests_for /down.png)" -eq 3 ]
)

# --- A host that cannot be reached is given up on ---------------------------
(
  out="$tmp_dir/dead"
  write_images_page "$out/a" http://no-such-host.invalid/1.png http://no-such-host.invalid/2.png http://no-such-host.invalid/3.png
  output="$(./run.sh --sync-assets "$(write_conf "$out" staredit ASSET_RETRIES=0 ASSET_HOST_FAILURE_LIMIT=1)" 2>&1)"
  printf '%s' "$output" | grep -F "giving up on no-such-host.invalid" >/dev/null
  [ "$(printf '%s' "$output" | grep -c "skipping http://no-such-host.invalid/")" -eq 2 ]
  rm -f "$(printf '%s' "$output" | sed -n 's/^Assets that could not be downloaded are listed in //p')"
)

# --- ASSET_FETCH_TIMEOUT caps each request ----------------------------------
(
  out="$tmp_dir/timeout"
  write_images_page "$out/a" "$BASE_URL/slow.png"
  started=$SECONDS
  output="$(./run.sh --sync-assets "$(write_conf "$out" staredit ASSET_FETCH_TIMEOUT=1 ASSET_RETRIES=0)" 2>&1)"
  [ $((SECONDS - started)) -lt 4 ]
  [ "$(find "$out" -name '*slow.png' | wc -l)" -eq 0 ]
  printf '%s' "$output" | grep -F "/slow.png" >/dev/null
  rm -f "$(printf '%s' "$output" | sed -n 's/^Assets that could not be downloaded are listed in //p')"

  # Without it the same request has no overall limit.
  ./run.sh --sync-assets "$(write_conf "$out" staredit)" >/dev/null 2>&1
  [ "$(find "$out" -name '*slow.png' | wc -l)" -eq 1 ]
)

# --- Wayback assets: newest capture that is an image ------------------------
(
  out="$tmp_dir/wayback"
  write_images_page "$out/a" "http://broodwarai.com/forums/old.png" "http://broodwarai.com/forums/none.png"
  output="$(./run.sh --sync-assets "$(write_conf "$out" broodwarai WAYBACK_DELAY=0 "ASSET_WAYBACK_BASE=$BASE_URL")" 2>&1)"
  stored="$(find "$out" -name '*old.png')"
  [ -n "$stored" ]
  head -c 6 "$stored" | grep -F GIF87a >/dev/null
  printf '%s' "$output" | grep -F "no wayback snapshots for http://broodwarai.com/forums/none.png" >/dev/null
  printf '%s' "$output" | grep -F "wayback snapshots differ" >/dev/null
  rm -f "$(printf '%s' "$output" | sed -n 's/^Assets that could not be downloaded are listed in //p')"
)

# --- assets-manifest.jsonl links each URL to the files stored ---------------
(
  # One download stored at five places gives five lines with the same hash.
  out="$tmp_dir/dedup"
  manifest="$out/assets-manifest.jsonl"
  [ "$(wc -l < "$manifest")" -eq 5 ]
  [ "$(jq -r '.sha256' "$manifest" | sort -u | wc -l)" -eq 1 ]
  [ "$(jq -r '.sha256' "$manifest" | head -1)" = "$(sha256sum "$(find "$out" -name '*-shared.png' | head -1)" | cut -d' ' -f1)" ]
  jq -e --arg u "$BASE_URL/shared.png" 'select(.url != $u or .source != $u or .post_id != "1")' "$manifest" >/dev/null && exit 1
  while IFS= read -r path; do
    [ -f "$out/$path" ]
    case "$path" in /*) exit 1 ;; esac
  done < <(jq -r '.path' "$manifest")
  [ "$(jq -r '.page_json' "$manifest" | sort | head -1)" = "1/page.json" ]

  # A second run stores nothing, so it adds nothing.
  ./run.sh --sync-assets "$(write_conf "$out" staredit)" >/dev/null 2>&1
  [ "$(wc -l < "$manifest")" -eq 5 ]

  # Backfill adds what is on disk but not listed, with no known source,
  # and adds nothing when run again.
  rm "$manifest"
  ./run.sh --sync-assets --backfill-manifest "$(write_conf "$out" staredit)" >/dev/null
  [ "$(wc -l < "$manifest")" -eq 5 ]
  [ "$(jq -r '.source' "$manifest" | sort -u)" = "null" ]
  ./run.sh --sync-assets --backfill-manifest "$(write_conf "$out" staredit)" >/dev/null
  [ "$(wc -l < "$manifest")" -eq 5 ]
  if ./run.sh --sync-assets --backfill-manifest --dry-run "$(write_conf "$out" staredit)" 2>/dev/null; then exit 1; fi

  # Every spelling that leads to a file is listed for it. The first one
  # here is downloaded; the second shares its target, so is not fetched.
  out="$tmp_dir/spellings"
  smiley=skins/global_images/smilies/smile.gif
  write_images_page "$out/a" "/$smiley" "http://www.staredit.net/$smiley"
  : > "$requests"
  ./run.sh --sync-assets "$(write_conf "$out" staredit)" >/dev/null 2>&1
  [ "$(requests_for "/$smiley")" -eq 1 ]
  manifest="$out/assets-manifest.jsonl"
  [ "$(jq -r '.path' "$manifest" | sort -u)" = "assets/smileys/smile.gif" ]
  [ "$(jq -r '.url' "$manifest" | sort | tr '\n' ' ')" = "$BASE_URL/$smiley http://www.staredit.net/$smiley " ]
  [ "$(jq -r '.source' "$manifest" | sort -u)" = "$BASE_URL/$smiley" ]

  # A spelling first seen once the file is on disk is listed on the next
  # run, which fetches nothing; so is one only backfill sees.
  write_images_page "$out/a" "/$smiley" "http://www.staredit.net/$smiley" "https://staredit.net/$smiley"
  : > "$requests"
  ./run.sh --sync-assets "$(write_conf "$out" staredit)" >/dev/null 2>&1
  [ ! -s "$requests" ]
  [ "$(wc -l < "$manifest")" -eq 3 ]
  [ "$(jq -r --arg u "https://staredit.net/$smiley" 'select(.url == $u) | .source' "$manifest")" = "null" ]
  write_images_page "$out/a" "https://www.staredit.net/$smiley"
  ./run.sh --sync-assets --backfill-manifest "$(write_conf "$out" staredit)" >/dev/null
  [ "$(wc -l < "$manifest")" -eq 4 ]
  [ "$(jq -r '.sha256' "$manifest" | sort -u | wc -l)" -eq 1 ]

  # Failed downloads are not listed.
  out="$tmp_dir/retry"
  [ "$(jq -r '.url' "$out/assets-manifest.jsonl")" = "$BASE_URL/flaky.png" ]

  # A Wayback download names the snapshot it came from.
  out="$tmp_dir/wayback"
  [ "$(jq -r '.source' "$out/assets-manifest.jsonl")" = "$BASE_URL/web/20010101000000id_/http://broodwarai.com/forums/old.png" ]
  [ "$(jq -r '.url' "$out/assets-manifest.jsonl")" = "http://broodwarai.com/forums/old.png" ]
)

# --- An interrupted download leaves nothing behind --------------------------
(
  out="$tmp_dir/interrupt"
  write_images_page "$out/a" "$BASE_URL/trickle.png"
  python3 ./lib/sync_assets.py --conf "$(write_conf "$out" staredit)" >/dev/null 2>&1 &
  pid=$!
  for _ in $(seq 1 50); do
    grep -F /trickle.png "$requests" >/dev/null 2>&1 && break
    sleep 0.1
  done
  sleep 0.5
  [ -n "$(find "$out/.asset-staging" -type f)" ]
  # SIGTERM, as a background job of a script ignores SIGINT.
  kill -TERM "$pid"
  rc=0; wait "$pid" || rc=$?
  [ "$rc" -eq 130 ]
  [ "$(find "$out" -name '*trickle*' | wc -l)" -eq 0 ]
  [ ! -e "$out/.asset-staging" ]
)

[ "$(jq -r '.posts[0].content.attachments[0].filename_disk' "$page_dir/page.json")" = "$legacy_attachment_name" ]

echo "sync_assets_test: ok"
