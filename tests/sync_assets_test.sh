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

port_file="$tmp_dir/server.port"
python3 - "$port_file" <<'PY' &
import base64, http.server, pathlib, socketserver, sys, time, urllib.parse

port_path = pathlib.Path(sys.argv[1])
PNG = base64.b64decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aF9sAAAAASUVORK5CYII=")
GIF = base64.b64decode("R0lGODdhAQABAIAAAAAAAP///ywAAAAAAQABAAACAUwAOw==")

class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        parsed = urllib.parse.urlparse(self.path)
        if parsed.path == "/images/picture.png":
            self.send_response(200); self.send_header("Content-Type", "image/png"); self.end_headers(); self.wfile.write(PNG); return
        if parsed.path == "/images/not-image.png":
            self.send_response(200); self.send_header("Content-Type", "text/html"); self.end_headers(); self.wfile.write(b"<html>no image</html>"); return
        if parsed.path == "/images/missing.png":
            self.send_response(404); self.end_headers(); return
        if parsed.path == "/uploads/avatars/6475.png":
            self.send_response(200); self.send_header("Content-Type", "image/png"); self.end_headers(); self.wfile.write(PNG); return
        if parsed.path == "/skins/global_images/smilies/smile.gif":
            self.send_response(200); self.send_header("Content-Type", "image/gif"); self.end_headers(); self.wfile.write(GIF); return
        if parsed.path == "/skins/ranks/3/3.png":
            self.send_response(200); self.send_header("Content-Type", "image/png"); self.end_headers(); self.wfile.write(PNG); return
        if parsed.path == "/slow.png":
            time.sleep(6); self.send_response(200); self.end_headers(); self.wfile.write(PNG); return
        if parsed.path == "/files/report.txt":
            self.send_response(200); self.send_header("Content-Type", "text/plain"); self.end_headers(); self.wfile.write(b"report-body\n"); return
        self.send_response(404); self.end_headers()

    def log_message(self, *args):
        pass

with socketserver.ThreadingTCPServer(("127.0.0.1", 0), Handler) as httpd:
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

cat > "$tmp_dir/test.conf" <<EOF
BASE_URL="$BASE_URL"
ADAPTER="staredit"
BOARDS=""
OUTPUT_DIR="$OUTPUT_DIR"
EOF

output="$(./run.sh --sync-assets "$tmp_dir/test.conf" 2>&1)"

[ -f "$page_dir/$legacy_attachment_name" ]
[ ! -f "$page_dir/$attachment_name" ]
[ -f "$page_dir/$full_image_name" ]
[ ! -f "$page_dir/$fake_image_name" ]
[ ! -f "$page_dir/$missing_image_name" ]
[ -f "$OUTPUT_DIR/$avatar_relpath" ]
[ -f "$OUTPUT_DIR/$smiley_relpath" ]
[ -f "$OUTPUT_DIR/$rank_relpath" ]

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

# Wayback boards: one page.json per topic, assets in each post's page dir.
(
  wb_topic="$tmp_dir/wb/1 - Topic"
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
  asset_download_if_missing() { printf '%s\n' "$2"; }
  dests="$(sync_assets_page_json_file "$wb_topic/page.json")"
  printf '%s\n' "$dests" | grep -Fx "$wb_topic/2/$(asset_post_local_filename 7 image http://example.com/a.png)" >/dev/null
  printf '%s\n' "$dests" | grep -Fx "$wb_topic/2/7-b.zip" >/dev/null
  printf '%s\n' "$dests" | grep -Fx "$wb_topic/9_10/$(asset_post_local_filename 9 image http://example.com/c.png)" >/dev/null
  printf '%s\n' "$dests" | grep -Fx "$wb_topic/$(asset_post_local_filename 11 image http://example.com/d.png)" >/dev/null
)

# ASSET_FETCH_TIMEOUT caps a direct download, retries included. Without
# the retry limit, curl's retries would take this well past 3 seconds.
(
  ASSET_LOG_FILE="$tmp_dir/timeout.log"
  slow_dest="$tmp_dir/slow/slow.png"
  started=$SECONDS
  ASSET_FETCH_TIMEOUT=1 asset_download_if_missing "http://127.0.0.1:$PORT/slow.png" "$slow_dest" 1 page.json 1 2>/dev/null
  [ $((SECONDS - started)) -lt 3 ]
  [ ! -e "$slow_dest" ]
  grep -F "/slow.png" "$ASSET_LOG_FILE" >/dev/null
)

# Without ASSET_FETCH_TIMEOUT the same request has no overall limit.
(
  slow_dest="$tmp_dir/slow/unlimited.png"
  unset ASSET_FETCH_TIMEOUT
  asset_download_if_missing "http://127.0.0.1:$PORT/slow.png" "$slow_dest" 1 page.json 1 >/dev/null
  [ -f "$slow_dest" ]
)

[ "$(jq -r '.posts[0].content.attachments[0].filename_disk' "$page_dir/page.json")" = "$legacy_attachment_name" ]

printf '%s' "$output" | grep -F "did not look like image data" >/dev/null
printf '%s' "$output" | grep -F "asset unavailable" >/dev/null

echo "sync_assets_test: ok"