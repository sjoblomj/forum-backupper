# Adapter for the BroodWarAI.com forums (Invision Power Board), fetched
# via the Wayback Machine. Topic URLs look like:
#   http(s)://[www.]broodwarai.com[:80]/forums/index.php?showtopic=<id>[&st=<offset>][&...]
# IPB paginates long topics with `&st=<offset>` where offset is the
# index of the first post on that page. We map the chain slot of the
# wayback layout to the 1-based page number; new captures land at
#   $WB_BOARD_DIR/<topic_id>/<page>/<ts>.html
# with page 1 for `?showtopic=N` (or `&st=0`), page 2 for `&st=20`, etc.
# A post-fetch placement pass (wayback_place_topics in lib/wayback_sync.sh)
# then parses the snapshot for the topic's board breadcrumb and final
# title and moves each topic to
#   $OUTPUT_DIR/<board_id> - <board_name>/<topic_id> - <title>/<page>/<ts>.html
# via the topic_relpath hook defined below. The synthetic
# "0 - BroodWarAI forums" dir from BOARDS=0 stays around only as the
# staging area for newly-fetched and unparseable topics.
#
# Captures use a mix of host forms (bare vs www., with or without :80)
# and IPB sometimes appends cosmetic `view=getnewpost` / `view=getlastpost`
# query args (anchor shortcuts to the first unread / last post). The
# redundant `&start=<offset>` alias for `&st=<offset>` shows up in a
# handful of captures too. All of these are collapsed by normalize_url
# so variants of the same logical URL end up as a single canonical entry.

# IPB's default posts-per-page; matches the offsets observed in CDX
# (`st=0`, `st=20`).
BWAI_PAGE_SIZE=20

get_board_name() {
  echo "BroodWarAI forums"
}

# Accept only `index.php?showtopic=<digits>` URLs under broodwarai.com,
# with or without a `www.` prefix and with or without an explicit port.
# Other index.php endpoints (showforum, act=, etc.) are out of scope.
filter_url() {
  case "$1" in
    *://broodwarai.com/forums/index.php\?*) ;;
    *://broodwarai.com:[0-9]*/forums/index.php\?*) ;;
    *://www.broodwarai.com/forums/index.php\?*) ;;
    *://www.broodwarai.com:[0-9]*/forums/index.php\?*) ;;
    *) return 1 ;;
  esac
  q="${1##*\?}"
  case "$q" in
    showtopic=[0-9]*|*\&showtopic=[0-9]*|*\;showtopic=[0-9]*) return 0 ;;
    *) return 1 ;;
  esac
}

# Collapse cosmetic differences so every variant of the same logical
# topic URL canonicalises to one entry:
#   - host:  drop the `www.` prefix and the default `:80` port
#   - query: drop the `view=<token>` arg wherever it appears
#   - query: drop `st=0` (same page as no `st`) and `start=<n>` (a
#            redundant alias for `st=<n>` that only shows up paired
#            with `st=<n>` in the broodwarai captures)
normalize_url() {
  printf '%s' "$1" | sed -E '
    s#://www\.broodwarai\.com#://broodwarai.com#
    s#://broodwarai\.com:80/#://broodwarai.com/#
    s/[&;]view=[A-Za-z0-9_-]+//g
    s/\?view=[A-Za-z0-9_-]+&/?/
    s/\?view=[A-Za-z0-9_-]+;/?/
    s/\?view=[A-Za-z0-9_-]+$//
    s/[&;]start=[0-9]+//g
    s/\?start=[0-9]+&/?/
    s/\?start=[0-9]+;/?/
    s/\?start=[0-9]+$//
    s/[&;]st=0([&;])/\1/g
    s/[&;]st=0$//
    s/\?st=0&/?/
    s/\?st=0;/?/
    s/\?st=0$//
  '
}

# Pull the numeric showtopic id from the query string. Tolerates the id
# appearing in any position (showtopic=1&foo=bar, foo=bar&showtopic=1)
# and either `&` or `;` separators.
extract_topic_id() {
  q="${1##*\?}"
  echo "$q" | tr ';' '&' | tr '&' '\n' \
    | sed -nE 's/^showtopic=([0-9]+).*/\1/p' | head -1
}

# Map the IPB pagination offset `&st=<n>` to a 1-based page number
# (`<n> / BWAI_PAGE_SIZE + 1`). Missing `st` defaults to page 1, which
# stores the file under `<topic>/1/<ts>.html`.
extract_reply_chain() {
  q="${1##*\?}"
  st="$(echo "$q" | tr ';' '&' | tr '&' '\n' \
    | sed -nE 's/^st=([0-9]+).*/\1/p' | head -1)"
  [ -z "$st" ] && st=0
  echo $(( st / BWAI_PAGE_SIZE + 1 ))
}

# Discard captures that don't carry real topic content: domain-park /
# SEO-spam pages (<form name="parking_form">), IPB "Board Message"
# soft-404s, and phpBB-era forum-index redirects (phpBB 3 stamps the
# index page with `<body id="phpbb" class="section-index ...">`; a real
# phpBB topic capture would carry `section-viewtopic` instead, so this
# only drops the index-redirect case).
is_broken_page() {
  grep -qE '(id="parking_form"|We could not determine which topic you were attempting to view.|<body id="phpbb" class="section-index)'
}

# Parse the board id, board name and topic title out of one IPB
# topic-page snapshot. Prints "<board_id>\t<board_name>\t<title>" on
# stdout on success, nothing on failure. Three skins are handled:
#   * modern (IPB 3.x): <link rel='up' href='...showforum=N'> +
#     <a href='...showforum=N' title='Return to NAME'>NAME</a>
#   * classic (IPB 2.x): last <a href='...showforum=N'>NAME</a> inside
#     <div id="navstrip">
#   * transitional (IPB 2.x with a custom skin used briefly around 2009):
#     no navstrip and no `link rel='up'`. The topic-controls footer
#     instead has a bold back-link of the shape
#       <a href='...showforum=N' style='font-weight: bold;text-decoration:none'>NAME</a>
#     This pattern is also present in the classic skin, so it doubles
#     as a fallback for any classic capture whose navstrip is missing
#     or malformed.
# The title is the document <title> with the trailing " - BroodWarAi.com"
# suffix stripped.
_bwai_extract_dir_meta() {
  python3 - "$1" <<'PY'
import sys, re, html
try:
    with open(sys.argv[1], encoding='utf-8', errors='replace') as fh:
        s = fh.read()
except OSError:
    sys.exit(0)

board_id = ''
board_name = ''

m = re.search(
    r"""<link\s+rel=['"]up['"]\s+href=['"][^'"]*?showforum=(\d+)[^'"]*['"]""",
    s, re.IGNORECASE)
if m:
    board_id = m.group(1)
    nm = re.search(
        r"""<a\s+[^>]*?href=['"][^'"]*?showforum=""" + board_id +
        r"""[^'"]*['"][^>]*?title=['"]Return\s+to\s+([^'"]+)['"]""",
        s, re.IGNORECASE)
    if nm:
        board_name = nm.group(1).strip()

if not board_id or not board_name:
    nv = re.search(
        r"""<div\s+id=['"]navstrip['"][^>]*>(.*?)</div>""",
        s, re.IGNORECASE | re.DOTALL)
    if nv:
        anchors = re.findall(
            r"""<a\s+[^>]*?href=['"][^'"]*?showforum=(\d+)[^'"]*['"][^>]*>([^<]+)</a>""",
            nv.group(1), re.IGNORECASE)
        if anchors:
            board_id, board_name = anchors[-1]
            board_name = board_name.strip()

if not board_id or not board_name:
    bm = re.search(
        r"""<a\s+[^>]*?href=['"][^'"]*?showforum=(\d+)[^'"]*['"]"""
        r"""[^>]*?style=['"][^'"]*?font-weight:\s*bold[^'"]*['"][^>]*>([^<]+)</a>""",
        s, re.IGNORECASE)
    if bm:
        board_id, board_name = bm.group(1), bm.group(2).strip()

tm = re.search(r'<title>\s*([^<]+?)\s*</title>', s, re.IGNORECASE)
title = ''
if tm:
    title = re.sub(r'\s+-\s+BroodWarAi\.com\s*$', '', tm.group(1),
                   flags=re.IGNORECASE).strip()

if not (board_id and board_name and title):
    sys.exit(0)

board_name = html.unescape(board_name)
title = html.unescape(title)
sys.stdout.write(f"{board_id}\t{board_name}\t{title}\n")
PY
}

# Resolve the on-disk placement for a topic dir by parsing the latest
# snapshot under it for board id/name + topic title. Returns
# "<board_id> - <board_name>/<tid> - <title>" relative to $OUTPUT_DIR,
# or empty when no snapshot yields a complete tuple (the topic then
# stays where it is, typically in the synthetic "0 - BroodWarAI forums"
# staging dir).
topic_relpath() {
  td="$1"
  name="$(basename "$td")"
  tid="${name%% - *}"
  case "$tid" in
    ""|*[!0-9]*) return 0 ;;
  esac
  snap="$(find "$td" -mindepth 2 -maxdepth 2 -name '*.html' 2>/dev/null \
    | sort | tail -1)"
  [ -n "$snap" ] || return 0
  meta="$(_bwai_extract_dir_meta "$snap")"
  [ -z "$meta" ] && return 0
  IFS=$'\t' read -r board_id board_name title <<EOF
$meta
EOF
  safe_board="$(printf '%s' "$board_name" | sanitize_filepath)"
  safe_title="$(printf '%s' "$title"      | sanitize_filepath)"
  printf '%s - %s/%s - %s' "$board_id" "$safe_board" "$tid" "$safe_title"
}


# Route every broodwarai.com asset URL (smileys, in-post images, file
# attachments served from the forums root, etc.) through the Wayback
# Machine fetcher. asset_resolve_url has already expanded relative
# paths against BASE_URL by the time this hook is consulted, so the
# match here only needs to recognise the canonical hosts.
adapter_asset_use_wayback() {
  case "$1" in
    *://broodwarai.com/*|*://broodwarai.com:[0-9]*/*) return 0 ;;
    *://www.broodwarai.com/*|*://www.broodwarai.com:[0-9]*/*) return 0 ;;
  esac
  return 1
}

# Deduplicate the shared IPB skin assets (smileys and theme images)
# into the global $OUTPUT_DIR/assets tree instead of writing the same
# wink.gif into every page directory that referenced it. Three URL
# shapes for the same logical smiley collapse to one destination:
#   style_emoticons/default/wink.gif                  (relative, IPB 2.x guest view)
#   .../forums/style_emoticons/default/wink.gif       (IPB 2.x absolute)
#   .../forums/public/style_emoticons/default/wink.gif (IPB 3.x absolute)
# All other content images (cross-site imageshack/photobucket links,
# /forums/uploads/* user uploads, /forums/index.php?act=attach
# attachments) keep the default per-post storage.
adapter_image_target_relpath() {
  local post_id="$1" url="$2"
  case "$url" in
    *style_emoticons/*)
      asset_relpath_after_segment "$url" assets/smileys style_emoticons
    ;;
    *style_images/*)
      asset_relpath_after_segment "$url" assets/style_images style_images
    ;;
  esac
}
