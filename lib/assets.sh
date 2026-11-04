asset_short_hash() {
  printf '%s' "$1" | python3 -c 'import hashlib, sys; print(hashlib.sha1(sys.stdin.buffer.read()).hexdigest()[:10])'
}

asset_url_basename() {
  python3 - "$1" <<'PY'
import os, sys, urllib.parse
path = urllib.parse.urlparse(sys.argv[1]).path
name = os.path.basename(urllib.parse.unquote(path))
print(name or "asset")
PY
}

asset_post_local_filename() {
  local post_id="$1" kind="$2" url="$3" filename_hint="${4:-}" safe_filename prefix
  [ -n "$filename_hint" ] || filename_hint="$(asset_url_basename "$url")"
  safe_filename="$(printf '%s' "$filename_hint" | sanitize_filepath)"
  [ -n "$safe_filename" ] || safe_filename="asset"
  prefix="${post_id}-${kind}-$(asset_short_hash "$url")-"
  safe_filename="$(asset_truncate_filename "$prefix" "$safe_filename")"
  printf '%s%s\n' "$prefix" "$safe_filename"
}

# Truncates the given filename so that prefix+filename fits within the
# cross-platform per-component limit of 255 bytes, preserving the
# trailing extension where possible. The input is expected to have
# already passed through sanitize_filepath (ASCII-only), so byte length
# equals character length; the helper still uses surrogateescape so any
# stray non-UTF-8 byte from a future caller never aborts the encoding.
asset_truncate_filename() {
  python3 - "$1" "$2" <<'PY'
import os, sys
MAX_BYTES = 255
prefix, name = sys.argv[1], sys.argv[2]
budget = MAX_BYTES - len(prefix.encode('utf-8', 'surrogateescape'))
if budget < 1:
    budget = 1
name_b = name.encode('utf-8', 'surrogateescape')
if len(name_b) <= budget:
    sys.stdout.write(name)
    sys.exit()
stem, ext = os.path.splitext(name)
ext_b = ext.encode('utf-8', 'surrogateescape')
if len(ext_b) > 32:
    ext_b = ext_b[:32]
stem_budget = budget - len(ext_b)
if stem_budget < 1:
    out_b = name_b[:budget]
else:
    out_b = stem.encode('utf-8', 'surrogateescape')[:stem_budget] + ext_b
sys.stdout.write(out_b.decode('utf-8', 'surrogateescape'))
PY
}

asset_assets_relpath() {
  python3 - "$1" <<'PY'
import os, re, sys, urllib.parse
parsed = urllib.parse.urlparse(sys.argv[1])

def sanitize(segment: str) -> str:
    segment = segment.replace("\r", "").replace("/", "-")
    return re.sub(r'[<>:"\\|?*]', '_', segment)

parts = [urllib.parse.unquote(p) for p in parsed.path.split('/') if p]
if not parts:
    parts = ["asset"]

prefix = ["assets"]
if parsed.netloc:
    prefix.append(sanitize(parsed.netloc))

dir_parts = [sanitize(part) for part in parts[:-1] if sanitize(part)]
name = sanitize(parts[-1]) or "asset"
stem, ext = os.path.splitext(name)
query = re.sub(r'[^A-Za-z0-9._-]', '_', parsed.query).strip('_')
if query:
    name = f"{stem}_{query}{ext}"

print('/'.join(prefix + dir_parts + [name]))
PY
}

asset_resolve_url() {
  local url="$1" base="${BASE_URL:-}"
  base="${base%/}"
  case "$url" in
    https://*|http://*) printf '%s\n' "$url" ;;
    //*) printf 'https:%s\n' "$url" ;;
    /*) printf '%s%s\n' "$base" "$url" ;;
    *) printf '%s/%s\n' "$base" "$url" ;;
  esac
}

# Emits the final path segment that asset_assets_relpath would produce
# for the given URL (i.e. the same query-suffixed, sanitized basename),
# stripped of the leading "assets/<host>/<dirs>/" prefix. Used by
# adapter avatar hooks that want the existing filename convention but
# rooted under a different directory.
asset_url_filename_with_query() {
  local relpath
  relpath="$(asset_assets_relpath "$1")"
  printf '%s\n' "${relpath##*/}"
}

# If the path of the given URL contains any of the listed marker
# segments (matched case-insensitively), prints "<root>/<sanitized
# remainder>" where the remainder is everything after the first marker
# hit. Returns 1 (and prints nothing) when no marker matches or the
# marker is the last segment. Sanitization mirrors asset_assets_relpath.
asset_relpath_after_segment() {
  python3 - "$@" <<'PY'
import re, sys, urllib.parse
url, root, *markers = sys.argv[1:]
parsed = urllib.parse.urlparse(url)
parts = [urllib.parse.unquote(p) for p in parsed.path.split('/') if p]

def sanitize(segment: str) -> str:
    segment = segment.replace("\r", "").replace("/", "-")
    return re.sub(r'[<>:"\\|?*]', '_', segment)

markers_lc = {m.lower() for m in markers}
idx = next((i for i, p in enumerate(parts) if p.lower() in markers_lc), None)
if idx is None or idx + 1 >= len(parts):
    sys.exit(1)

print('/'.join([root] + [sanitize(p) for p in parts[idx + 1:]]))
PY
}

# Default per-adapter hooks. Adapters may override these to redirect
# assets into a shared layout under $OUTPUT_DIR/assets. Both return a
# path relative to $OUTPUT_DIR (no leading slash), or empty to fall
# back to the default storage classification handled by
# sync_assets_page_json_file.
adapter_avatar_target_relpath() {
  :
}
adapter_image_target_relpath() {
  :
}

# Returns 0 when the asset at $1 should be fetched via the Wayback
# Machine (using asset_wayback_download_if_missing) rather than the
# default direct HTTP path. The default no-op returns 1 so adapters
# opt in by overriding this hook.
adapter_asset_use_wayback() {
  return 1
}

asset_file_looks_like_image() {
  python3 - "$1" <<'PY'
import sys
path = sys.argv[1]
data = open(path, 'rb').read(4096)
text = data.decode('utf-8', 'ignore').lstrip('\ufeff\r\n\t ').lower()

looks_like = (
    data.startswith(b'\x89PNG\r\n\x1a\n')
    or data.startswith(b'\xff\xd8\xff')
    or data.startswith((b'GIF87a', b'GIF89a'))
    or (len(data) >= 12 and data[:4] == b'RIFF' and data[8:12] == b'WEBP')
    or data.startswith(b'BM')
    or data.startswith(b'\x00\x00\x01\x00')
    or data.startswith((b'II*\x00', b'MM\x00*'))
    or '<svg' in text[:512]
)
raise SystemExit(0 if looks_like else 1)
PY
}

# Prints "Warning: <message>" to stderr. The first argument names a
# colour (red, yellow, green) or is empty for no colour; the remaining
# arguments form the message.
asset_warn() {
  local color="$1"; shift
  local color_code="" reset=""
  case "$color" in
    red)    color_code="$CLR_RED"    ; reset="$CLR_RESET" ;;
    yellow) color_code="$CLR_YELLOW" ; reset="$CLR_RESET" ;;
    green)  color_code="$CLR_GREEN"  ; reset="$CLR_RESET" ;;
    "") ;;
  esac
  printf '%bWarning: %s%b\n' "$color_code" "$*" "$reset" >&2
}

# Strips curl's "curl: (N) " prefix from an error line so only the
# underlying diagnostic remains, e.g. "curl: (6) Could not resolve host:
# example.com" becomes "Could not resolve host: example.com". Input that
# doesn't match the prefix is returned unchanged.
asset_strip_curl_prefix() {
  printf '%s' "$1" | sed -E 's/^curl: \([0-9]+\) //'
}

# Appends a JSON object describing one problematic asset fetch to the
# per-run log file. The path is lazily initialised on first use and
# reused for the remainder of the process; $ADAPTER provides the
# adapter component and the current unix epoch (seconds) provides the
# date component.
#   $1 = path to page.json the asset originated from
#   $2 = post id within that page.json
#   $3 = source URL
#   $4 = intended on-disk destination path
#   $5 = HTTP status code (empty when no HTTP response was obtained)
#   $6 = issue description (empty when the HTTP status code itself
#        already describes the problem)
asset_log_http_failure() {
  local json_file="$1" post_id="$2" url="$3" filename_disk="$4" http_status="$5" issue="$6" adapter
  if [ -z "${ASSET_LOG_FILE:-}" ]; then
    adapter="${ADAPTER:-unknown}"
    ASSET_LOG_FILE="log/assets-${adapter}-$(date +%s).log"
    ensure_dir "$(dirname "$ASSET_LOG_FILE")"
  fi
  jq -cn \
    --arg timestamp "$(date -Is)" \
    --arg page_json "$json_file" \
    --arg post_id "$post_id" \
    --arg url "$url" \
    --arg filename_disk "$filename_disk" \
    --arg http_status "$http_status" \
    --arg issue "$issue" \
    '{timestamp:$timestamp, page_json:$page_json, post_id:$post_id, url:$url, filename_disk:$filename_disk, http_status:$http_status, issue:$issue}' \
    >> "$ASSET_LOG_FILE"
}

# ASSET_FETCH_TIMEOUT (optional, from the config) caps each asset request
# in seconds, retries included. Unset, direct downloads have no overall
# limit and Wayback ones use WAYBACK_FETCH_TIMEOUT (default 60).
asset_download_if_missing() {
  local source_url="$1" destination_path="$2" expects_image="$3" json_file="$4" post_id="$5"
  local tmp_file err_file meta http_code err_text

  [ -f "$destination_path" ] && return 0

  ensure_dir "$(dirname "$destination_path")"
  tmp_file="$(mktemp)"
  err_file="$(mktemp)"
  # shellcheck disable=SC2086 # Word splitting is what expands the flags.
  if ! meta="$(curl -sS -L --retry 3 --retry-connrefused --connect-timeout 15 \
      ${ASSET_FETCH_TIMEOUT:+--max-time "$ASSET_FETCH_TIMEOUT" --retry-max-time "$ASSET_FETCH_TIMEOUT"} \
      -o "$tmp_file" -w '%{http_code}|%{content_type}' "$source_url" 2>"$err_file")"; then
    err_text="$(cat "$err_file")"
    asset_warn red "failed to download $source_url: $err_text"
    asset_log_http_failure "$json_file" "$post_id" "$source_url" "$destination_path" "" "$(asset_strip_curl_prefix "$err_text")"
    rm -f "$tmp_file" "$err_file"
    return 0
  fi
  rm -f "$err_file"

  http_code="${meta%%|*}"
  case "$http_code" in
    2??) ;;
    *)
      asset_warn red "asset unavailable at $source_url (HTTP $http_code)"
      asset_log_http_failure "$json_file" "$post_id" "$source_url" "$destination_path" "$http_code" ""
      rm -f "$tmp_file"
      return 0
    ;;
  esac

  if [ "$expects_image" = "1" ] && ! asset_file_looks_like_image "$tmp_file"; then
    asset_warn yellow "asset at $source_url did not look like image data"
    asset_log_http_failure "$json_file" "$post_id" "$source_url" "$destination_path" "$http_code" "did not look like image data"
    rm -f "$tmp_file"
    return 0
  fi

  mv "$tmp_file" "$destination_path"
  printf '%bDownloaded %s%b\n' "$CLR_GREEN" "$destination_path" "$CLR_RESET"
}

# Wayback-backed counterpart to asset_download_if_missing. Lists every
# HTTP-200 capture of $source_url in the CDX index, fetches each one
# through the `id_` raw-content endpoint, and keeps the lexically
# latest (newest) snapshot's body on disk. When two or more 200-OK
# snapshots have differing payloads a warning is logged so the caller
# can inspect the divergence; only the latest is kept regardless.
#
# Same contract as asset_download_if_missing: no-op when $destination_path
# already exists, failures are logged but never propagate as an error
# exit so the calling page-json walk continues processing other rows.
asset_wayback_download_if_missing() {
  local source_url="$1" destination_path="$2" expects_image="$3" json_file="$4" post_id="$5"
  local tmp_dir ts_file body_file latest_file http_code unique_hashes unique_count ts wb_url h delay

  [ -f "$destination_path" ] && return 0

  tmp_dir="$(mktemp -d)"
  ts_file="$tmp_dir/ts"
  body_file="$tmp_dir/body"
  latest_file="$tmp_dir/latest"

  wayback_cdx_list_snapshots "$source_url" > "$ts_file" 2>/dev/null || true

  if [ ! -s "$ts_file" ]; then
    asset_warn yellow "no wayback snapshots for $source_url"
    asset_log_http_failure "$json_file" "$post_id" "$source_url" "$destination_path" "" "no wayback snapshots"
    rm -rf "$tmp_dir"
    return 0
  fi

  sort -ru "$ts_file" -o "$ts_file"

  unique_hashes=""
  unique_count=0
  delay="${WAYBACK_DELAY:-${DELAY:-1}}"

  while IFS= read -r ts; do
    [ -n "$ts" ] || continue
    wb_url="https://web.archive.org/web/${ts}id_/${source_url}"
    http_code="$(curl -sS -L --retry 1 --retry-connrefused --connect-timeout 15 \
      -o "$body_file" -w '%{http_code}' \
      --max-time "${ASSET_FETCH_TIMEOUT:-${WAYBACK_FETCH_TIMEOUT:-60}}" \
      ${ASSET_FETCH_TIMEOUT:+--retry-max-time "$ASSET_FETCH_TIMEOUT"} \
      "$wb_url" 2>/dev/null || echo 0)"
    [ "$http_code" = "200" ] || { sleep "$delay"; continue; }
    h="$(sha256sum "$body_file" | awk '{print $1}')"
    case " $unique_hashes " in
      *" $h "*) ;;
      *)
        unique_hashes="$unique_hashes $h"
        unique_count=$((unique_count + 1))
        ;;
    esac
    if [ ! -s "$latest_file" ]; then
      cp "$body_file" "$latest_file"
    fi
    sleep "$delay"
  done < "$ts_file"

  if [ ! -s "$latest_file" ]; then
    asset_warn red "all wayback snapshots failed for $source_url"
    asset_log_http_failure "$json_file" "$post_id" "$source_url" "$destination_path" "" "all wayback snapshots failed"
    rm -rf "$tmp_dir"
    return 0
  fi

  if [ "$expects_image" = "1" ] && ! asset_file_looks_like_image "$latest_file"; then
    asset_warn yellow "wayback asset at $source_url did not look like image data"
    asset_log_http_failure "$json_file" "$post_id" "$source_url" "$destination_path" "200" "did not look like image data"
    rm -rf "$tmp_dir"
    return 0
  fi

  if [ "$unique_count" -gt 1 ]; then
    asset_warn yellow "wayback snapshots differ for $source_url ($unique_count distinct 200-OK payloads); kept latest"
    asset_log_http_failure "$json_file" "$post_id" "$source_url" "$destination_path" "200" "wayback snapshots differ ($unique_count distinct payloads); kept latest"
  fi

  ensure_dir "$(dirname "$destination_path")"
  mv "$latest_file" "$destination_path"
  printf '%bDownloaded %s%b\n' "$CLR_GREEN" "$destination_path" "$CLR_RESET"
  rm -rf "$tmp_dir"
}

sync_assets_page_json_file() {
  local json_file="$1" page_dir rows_file row post_id kind raw_url profile_id filename_orig filename_disk storage expects_image
  local target_name target_path resolved_url relpath hook_relpath page_subdir

  [ -f "$json_file" ] || {
    echo "Page JSON not found: $json_file" >&2
    return 1
  }

  printf 'Syncing assets %s\n' "$json_file"
  page_dir="$(dirname "$json_file")"
  rows_file="$(mktemp)"

  # Wayback boards keep one page.json at the topic root, with each page's
  # snapshots in a subdirectory named by the post's .page (paginated) or
  # .chain (one page per post). Post-local assets belong in that
  # subdirectory; other boards have a page.json per page and no such field.
  if ! jq -c '
    .posts[] as $post
    | ((if ($post.author.avatar_url // "") != "" then
         {post_id:$post.post.id, kind:"avatar", url:$post.author.avatar_url, profile_id:($post.author.profile_id // ""), filename_orig:"", filename_disk:"", storage:"assets", expects_image:1}
       else empty end),
      ($post.content.images[]? | {post_id:$post.post.id, kind:"image", url:., profile_id:"", filename_orig:"", filename_disk:"", storage:(if startswith("/") and (startswith("//") | not) then "assets" else "post" end), expects_image:1}),
      ($post.content.attachments[]? | {post_id:$post.post.id, kind:"attachment", url:.url, profile_id:"", filename_orig:(.filename_orig // ""), filename_disk:(.filename_disk // ""), storage:"post", expects_image:0}))
    | . + {page_subdir:(($post.post.page // $post.post.chain // "") | tostring)}
  ' "$json_file" > "$rows_file"; then
    rm -f "$rows_file"
    echo "Invalid page JSON: $json_file" >&2
    return 1
  fi

  while IFS= read -r row; do
    [ -n "$row" ] || continue
    post_id="$(printf '%s' "$row" | jq -r '.post_id')"
    kind="$(printf '%s' "$row" | jq -r '.kind')"
    raw_url="$(printf '%s' "$row" | jq -r '.url')"
    profile_id="$(printf '%s' "$row" | jq -r '.profile_id')"
    filename_orig="$(printf '%s' "$row" | jq -r '.filename_orig')"
    filename_disk="$(printf '%s' "$row" | jq -r '.filename_disk')"
    storage="$(printf '%s' "$row" | jq -r '.storage')"
    expects_image="$(printf '%s' "$row" | jq -r '.expects_image')"
    page_subdir="$(printf '%s' "$row" | jq -r '.page_subdir')"

    # Adapters may redirect avatar and image assets into a shared
    # layout under $OUTPUT_DIR/assets. The hook returns a relpath or
    # empty; an empty result falls through to the default routing.
    hook_relpath=""
    case "$kind" in
      avatar) hook_relpath="$(adapter_avatar_target_relpath "$post_id" "$profile_id" "$raw_url")" ;;
      image)  hook_relpath="$(adapter_image_target_relpath  "$post_id" "$raw_url")" ;;
    esac

    if [ -n "$hook_relpath" ]; then
      target_path="$OUTPUT_DIR/$hook_relpath"
    else
      case "$storage" in
        post)
          if [ "$kind" = "attachment" ] && [ -n "$filename_disk" ]; then
            target_name="$filename_disk"
          else
            target_name="$(asset_post_local_filename "$post_id" "$kind" "$raw_url" "$filename_orig")"
          fi
          target_path="$page_dir${page_subdir:+/$page_subdir}/$target_name"
        ;;
        assets)
          relpath="$(asset_assets_relpath "$raw_url")"
          target_path="$OUTPUT_DIR/$relpath"
        ;;
        *)
          asset_warn "" "unknown asset storage type '$storage' for $json_file post $post_id"
          continue
        ;;
      esac
    fi

    resolved_url="$(asset_resolve_url "$raw_url")"
    if adapter_asset_use_wayback "$resolved_url"; then
      asset_wayback_download_if_missing "$resolved_url" "$target_path" "$expects_image" "$json_file" "$post_id"
    else
      asset_download_if_missing "$resolved_url" "$target_path" "$expects_image" "$json_file" "$post_id"
    fi
  done < "$rows_file"

  rm -f "$rows_file"
}

sync_assets_page_dir() {
  sync_assets_page_json_file "$1/page.json"
}

validate_and_queue_assets_page_dir() {
  local page_dir="$1"
  validate_page_dir "$page_dir"
  worklist_add_page_dir "$page_dir"
}

run_sync_assets_mode() {
  local page_json found failed

  [ -d "$OUTPUT_DIR" ] || {
    echo "Output dir not found: $OUTPUT_DIR" >&2
    exit 1
  }

  found=0
  failed=0
  while IFS= read -r -d '' page_json; do
    found=1
    if ! sync_assets_page_json_file "$page_json"; then
      failed=1
    fi
  done < <(find "$OUTPUT_DIR" -type f -name 'page.json' -print0)

  [ "$found" -eq 1 ] || {
    echo "No page.json files found under $OUTPUT_DIR" >&2
    exit 1
  }

  [ "$failed" -eq 0 ] || exit 1
}
