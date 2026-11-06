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

port_file="$tmp_dir/server.port"
requests="$tmp_dir/requests"
python3 - "$port_file" "$requests" <<'PY' &
import base64, http.server, pathlib, socketserver, sys, urllib.parse

port_path = pathlib.Path(sys.argv[1])
requests_path = pathlib.Path(sys.argv[2])
PNG = base64.b64decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aF9sAAAAASUVORK5CYII=")
GIF = base64.b64decode("R0lGODdhAQABAIAAAAAAAP///ywAAAAAAQABAAACAUwAOw==")
HTML = b"<!DOCTYPE html><html>not the asset</html>"
ZIP = b"PK\x03\x04zip-body"

# Asset name -> snapshots, oldest first. "down" makes the lookup itself fail.
ARCHIVE = {
    "gone.png": [("20000101000000", GIF)],
    "html.png": [("20000101000000", GIF), ("20100101000000", HTML)],
    "many.png": [("2000010100000%d" % i, HTML) for i in range(9)],
    "file.zip": [("20000101000000", ZIP)],
    "page.html": [("20000101000000", HTML)],
    "pic.png": [("20000101000000", HTML)],
    "cdx-down.png": "down",
}
flaky_seen = set()

class Handler(http.server.BaseHTTPRequestHandler):
    def reply(self, status, body=b""):
        self.send_response(status)
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        with requests_path.open("a") as f:
            f.write(self.path + "\n")
        parsed = urllib.parse.urlparse(self.path)
        if parsed.path == "/cdx/search/cdx":
            url = urllib.parse.parse_qs(parsed.query)["url"][0]
            snapshots = ARCHIVE.get(url.rsplit("/", 1)[-1], [])
            if snapshots == "down":
                return self.reply(503)
            return self.reply(200, "".join(ts + "\n" for ts, _ in snapshots).encode())
        if parsed.path.startswith("/web/"):
            ts = parsed.path.split("/")[2].removesuffix("id_")
            for snapshot_ts, body in ARCHIVE.get(parsed.path.rsplit("/", 1)[-1], []):
                if snapshot_ts == ts:
                    return self.reply(200, body)
            return self.reply(404)
        name = parsed.path.rsplit("/", 1)[-1]
        if name in ("ok.png", "space%20name.png"):
            return self.reply(200, PNG)
        if name == "html.png":
            return self.reply(200, HTML)
        if name == "flaky.png" and name not in flaky_seen:
            flaky_seen.add(name)
            return self.reply(503)
        if name == "flaky.png":
            return self.reply(200, PNG)
        self.reply(404)

    def log_message(self, *args):
        pass

with socketserver.TCPServer(("127.0.0.1", 0), Handler) as httpd:
    port_path.write_text(str(httpd.server_address[1]), encoding="utf-8")
    httpd.serve_forever()
PY
server_pid="$!"

for _ in $(seq 1 50); do
  [ -f "$port_file" ] && break
  sleep 0.1
done
[ -f "$port_file" ]

BASE="http://127.0.0.1:$(cat "$port_file")"
out="$tmp_dir/out"
page_json="$tmp_dir/page.json"
mkdir -p "$out/already" "$tmp_dir/log"
printf 'existing' > "$out/already/here.png"
cat > "$page_json" <<'EOF'
{"posts": [{"post": {"id": "1"}, "content": {"images": [],
  "attachments": [{"filename_disk": "1-file.zip"}, {"filename_disk": "1-page.html"}, {"filename_disk": "1-pic.png"}]}}]}
EOF

log="$tmp_dir/log/assets-stals-100.log"
entry() {
  jq -cn --arg p "$page_json" --arg u "$1" --arg f "$2" \
    '{timestamp:"t", page_json:$p, post_id:"1", url:$u, filename_disk:$f, http_status:"404", issue:""}'
}
{
  entry "$BASE/live/ok.png" "$out/a/ok.png"
  entry "$BASE/live/ok.png" "$out/a/ok.png"
  entry "$BASE/live/space name.png" "$out/a/space.png"
  entry "$BASE/live/flaky.png" "$out/a/flaky.png"
  entry "$BASE/live/gone.png" "$out/b/c/gone.png"
  entry "$BASE/live/html.png" "$out/a/html.png"
  entry "$BASE/live/file.zip" "$out/a/1-file.zip"
  entry "$BASE/live/nowhere.png" "$out/a/nowhere.png"
  entry "$BASE/live/cdx-down.png" "$out/a/cdx-down.png"
  entry "$BASE/live/many.png" "$out/a/many.png"
  entry "$BASE/live/page.html" "$out/a/1-page.html"
  entry "$BASE/live/pic.png" "$out/a/1-pic.png"
  entry "$BASE/live/noisy.png" "$out/already/here.png"
  entry "" "$out/a/no-url.png"
  echo 'not json'
} > "$log"

conf="$tmp_dir/stals.conf"
cat > "$conf" <<EOF
BASE_URL="$BASE"
ADAPTER="stals"
BOARDS=""
OUTPUT_DIR="$out"
ASSET_DELAY=0
ASSET_RETRY_DELAY=0
WAYBACK_DELAY=0
ASSET_WAYBACK_BASE="$BASE"
ASSET_RETRIES=1
ASSET_WAYBACK_SNAPSHOTS=3
EOF

# Retries the failure log $1 with the settings above, plus any options.
tool() {
  local target="$1"; shift
  ./run.sh --sync-assets --target "$target" "$@" "$conf"
}

# Prints the first three bytes of a stored file.
magic() { head -c 3 "$1"; }

# A dry run lists what is missing without touching the network or the disk.
dry_output="$(tool "$log" --dry-run 2>&1)"
printf '%s' "$dry_output" | grep -F "$BASE/live/gone.png" >/dev/null
printf '%s' "$dry_output" | grep -F "skipping bad line" >/dev/null
if printf '%s' "$dry_output" | grep -F "noisy.png" >/dev/null; then
  echo "an asset already on disk was listed" >&2
  exit 1
fi
[ ! -e "$requests" ]
[ ! -e "$out/a" ]

output="$(tool "$log" 2>&1)"

# From the live URL, including after a temporary error and with a space in it.
[ "$(magic "$out/a/ok.png" | tail -c 2)" = "PN" ]
[ "$(magic "$out/a/space.png" | tail -c 2)" = "PN" ]
[ "$(magic "$out/a/flaky.png" | tail -c 2)" = "PN" ]
[ "$(grep -c '/live/flaky.png$' "$requests")" -eq 2 ]
[ "$(grep -c '/live/ok.png$' "$requests")" -eq 1 ]

# From Wayback, creating the directories, and skipping a newer bad snapshot.
[ "$(magic "$out/b/c/gone.png")" = "GIF" ]
[ "$(magic "$out/a/html.png")" = "GIF" ]
grep -c '/web/20100101000000id_/.*html.png$' "$requests" >/dev/null

# An attachment can be anything, even HTML, unless it is named as an image.
[ "$(magic "$out/a/1-file.zip" | tail -c 1)" = $'\x03' ]
[ "$(magic "$out/a/1-page.html")" = "<!D" ]
[ ! -e "$out/a/1-pic.png" ]

# What was already on disk is left alone and not requested.
[ "$(cat "$out/already/here.png")" = "existing" ]
if grep -F noisy.png "$requests" >/dev/null; then
  echo "an asset already on disk was requested" >&2
  exit 1
fi

# A failing lookup is retried ASSET_RETRIES times, and ASSET_WAYBACK_SNAPSHOTS caps the snapshots.
[ "$(grep -c '^/cdx/.*cdx-down.png' "$requests")" -eq 2 ]
[ "$(grep -c '^/web/.*many.png$' "$requests")" -eq 3 ]
grep -F '/web/20000101000008id_/' "$requests" >/dev/null
if grep -F '/web/20000101000005id_/' "$requests" >/dev/null; then
  echo "an old snapshot was tried past --max-snapshots" >&2
  exit 1
fi

# Nothing is left behind, and what failed is logged for another run.
[ -z "$(find "$out" -name '.asset-*')" ]
[ ! -e "$out/a/nowhere.png" ]
[ ! -e "$out/a/cdx-down.png" ]
[ ! -e "$out/a/many.png" ]
retry_log="$(ls "$tmp_dir"/log/assets-stals-retry-*.log)"
[ "$(jq -sr 'map(.url | split("/") | last) | sort | join(",")' "$retry_log")" = \
  "cdx-down.png,many.png,nowhere.png,pic.png" ]
jq -e 'select(.url | endswith("nowhere.png")) | .issue == "live: HTTP 404; wayback: no snapshots" and .http_status == "404"' \
  "$retry_log" >/dev/null
jq -e 'select(.url | endswith("cdx-down.png")) | .issue | endswith("wayback: lookup failed: HTTP 503")' \
  "$retry_log" >/dev/null
printf '%s' "$output" | grep -F "1 missing asset(s) have no URL" >/dev/null
# Each HTTP 503 from the archive doubles the time between its requests.
printf '%s' "$output" | grep -F "Wayback Machine is throttling or overloaded (HTTP 503); now waiting 1s" >/dev/null
printf '%s' "$output" | grep -F "now waiting 2s" >/dev/null
printf '%s' "$output" | grep -F "Found 3 on the live URL and 4 in the Wayback Machine; 4 still missing" >/dev/null

# The new log works as input, and an asset that has appeared since is done.
cp "$out/a/ok.png" "$out/a/nowhere.png"
: > "$requests"
second_output="$(tool "$retry_log" 2>&1)"
printf '%s' "$second_output" | grep -F "3 missing asset(s) to try again" >/dev/null
if grep -F nowhere.png "$requests" >/dev/null; then
  echo "an asset already on disk was requested" >&2
  exit 1
fi

# Nothing is fetched when everything is in place.
complete_log="$tmp_dir/log/assets-stals-200.log"
entry "$BASE/live/ok.png" "$out/a/ok.png" > "$complete_log"
: > "$requests"
tool "$complete_log" | grep -F "0 missing asset(s) to try again" >/dev/null
[ ! -s "$requests" ]

# --target with --sync-assets must be a file.
if ./run.sh --sync-assets --target "$tmp_dir/nowhere.log" "$conf" 2>/dev/null; then
  echo "a missing failure log was accepted" >&2
  exit 1
fi

echo "retry_failed_assets_test: ok"
