# JSON conversion for the Stals.CoM Warcraft 2 WWWboard.
#
# Layout on disk (same shape as wardraft):
#   $WB_BOARD_DIR/<id> - <title>/<chain>/<ts>.html
# where <chain> is "<root_id>" for the root and
# "<root_id>_<a1>_..._<self>" for replies. Each chain segment is the
# post id of an ancestor (or self) from the root down, not a positional
# index, because Stals assigns globally-unique numeric ids instead of
# WarDraft's positional encoding.
#
# Output:
#   $WB_BOARD_DIR/<id> - <title>/page.json
# One JSON per topic, with posts in DFS preorder. Missing ancestors get
# an explicit {"chain": "...", "missing": true} placeholder.

# Stals pages use lowercase HTML in the structural markup, but user-
# submitted content can include either case. Mirror the wardraft
# canonicalize step so normalize_underline_to_bold_italic and pandoc
# see a consistent shape.
stals_canonicalize_inline_tags() {
  sed -E '
    s#<B>#<b>#g
    s#</B>#</b>#g
    s#<I>#<i>#g
    s#</I>#</i>#g
  '
}

# Convert a single topic directory to page.json on stdout.
topic_to_json() {
  topic_dir="$1"
  python3 - "$topic_dir" <<'PY'
import sys, os, hashlib, json, re, subprocess
from datetime import datetime, timezone

def close_blockquote_before_reply(text):
    return subprocess.run(
        ['bash', '-c', '. ./lib/markup.sh; close_blockquote_before_reply'],
        input=text, text=True, capture_output=True,
    ).stdout


topic_dir = sys.argv[1].rstrip('/')
basename = os.path.basename(topic_dir)
if ' - ' in basename:
    topic_id, dir_title = basename.split(' - ', 1)
else:
    topic_id, dir_title = basename, ''

# dir_title comes from the sanitized directory name (reserved filesystem
# characters like "?" replaced with "_"); the board's .metadata keeps the
# real, unsanitized title as parsed from the index page, so prefer that
# when it's available and only fall back to dir_title otherwise. The same
# .metadata also often knows a "missing" post's author/timestamp even
# though we never archived its actual content.
def load_board_metadata(topic_dir):
    board_dir = os.path.dirname(topic_dir)
    meta_path = os.path.join(os.path.dirname(board_dir), '.metadata')
    try:
        with open(meta_path, encoding='utf-8') as f:
            data = json.load(f)
    except (OSError, ValueError):
        return {}, {}
    adapter = data.get('adapter') or {}
    return adapter.get('titles') or {}, adapter.get('postinfo') or {}

board_titles, board_postinfo = load_board_metadata(topic_dir)


def missing_post_meta(pid):
    info = board_postinfo.get(pid)
    if not info:
        return None, None
    timestamp = {'orig': info.get('date_orig') or None, 'iso8601': info.get('date_iso8601') or None}
    author = {'name': info.get('author') or None, 'email': None, 'website': None}
    return timestamp, author

URL_PREFIX = "http://www.stals.com/war2/wwwboard/messages/"

# Per-post header. The mailto wrapper around the name is optional, so
# we capture name + optional email separately. Date is "Month DD, YYYY
# at HH:MM:SS".
HEADER_RE = re.compile(
    r'<hr\s+size=7\s+width=75%>\s*<p>\s*'
    r'Posted\s+by\s+'
    r'(?:<a\s+href="mailto:(?P<email>[^"]*)"[^>]*>\s*(?P<name_link>[^<]+?)\s*</a>'
    r'|(?P<name_plain>[^<]+?))'
    r'\s+on\s+(?P<date>[A-Za-z]+\s+\d{1,2},\s+\d{4}\s+at\s+\d{2}:\d{2}:\d{2})\s*:\s*<p>',
    re.IGNORECASE | re.DOTALL,
)

# Optional "In Reply to:" stub between the header and the body proper.
# Strip it from the body since the parent linkage is already encoded in
# the chain layout.
REPLY_RE = re.compile(
    r'\A\s*In\s+Reply\s+to:\s*<a\s+href="[^"]*">[^<]*</a>\s*'
    r'posted\s+by\s+.+?\s+on\s+'
    r'[A-Za-z]+\s+\d{1,2},\s+\d{4}\s+at\s+\d{2}:\d{2}:\d{2}'
    r'\s*:\s*<p>',
    re.IGNORECASE | re.DOTALL,
)

# End of post body. WWWBoard renders a `<br><hr size=7 width=75%>` (or
# just `<hr...>`) immediately after the body and before the follow-ups
# section.
CONTENT_END_RE = re.compile(
    r'(?:<br\s*/?>\s*)?<hr\s+size=7\s+width=75%>',
    re.IGNORECASE,
)

MD_IMAGE_RE    = re.compile(r'!\[(?:[^\[\]\\]|\\[\s\S]|\[(?:[^\[\]\\]|\\[\s\S])*\])*\]\(([^)\s]+)(?:\s+"[^"]*")?\)')
MD_LINK_RE     = re.compile(r'(?<!\!)\[(?:[^\[\]\\]|\\[\s\S]|\[(?:[^\[\]\\]|\\[\s\S])*\])*\]\(([^)\s]+)(?:\s+"[^"]*")?\)')
MD_AUTOLINK_RE = re.compile(r'<(https?://[^>]+)>')

# WWWBoard's reply-quote convention: each ancestor's body is included
# verbatim in the reply, with every line prefixed by ": " (one ": " per
# nesting level). Rewrite those to standard markdown ">" blockquotes.
QUOTE_PREFIX_RE = re.compile(r'^((?:: )+)', re.MULTILINE)
# A quoted line that was empty: just the ":" markers, and the "\\" pandoc
# writes for the <br> that ended it.
EMPTY_QUOTE_LINE_RE = re.compile(r'^(?::[ \t]*)+\\?[ \t]*(?:\n|\Z)', re.MULTILINE)

# The follow-ups list lives between the `followups` and `postfp` anchors
# and grows over time as replies are posted. Snapshots of the same post
# routinely differ only in this section, so we strip it before hashing
# for the snapshot-comparison warning.
FOLLOWUPS_RE = re.compile(
    rb'<a\s+name="followups">.*?(?=<a\s+name="postfp">|\Z)',
    re.IGNORECASE | re.DOTALL,
)


def strip_followups(data):
    return FOLLOWUPS_RE.sub(b'', data)


def decode_html_bytes(data):
    # These captures are from 1997; despite being served without a charset,
    # most are actually Windows-1252 (curly quotes, accented letters typed
    # straight from a Windows editor), not UTF-8. Try UTF-8 first so
    # genuinely UTF-8 pages decode correctly, then fall back to cp1252,
    # then latin-1 (which never fails) as a last resort, rather than
    # silently replacing undecodable bytes with U+FFFD.
    for enc in ('utf-8', 'cp1252'):
        try:
            return data.decode(enc)
        except UnicodeDecodeError:
            continue
    return data.decode('latin-1')


def colon_quotes_to_blockquotes(text):
    text = EMPTY_QUOTE_LINE_RE.sub('', text)
    return QUOTE_PREFIX_RE.sub(
        lambda m: '> ' * (len(m.group(1)) // 2), text)


def extract_media_from_markdown(text):
    images = MD_IMAGE_RE.findall(text)
    links  = MD_LINK_RE.findall(text) + MD_AUTOLINK_RE.findall(text)
    return images, links


def pre_json_fixes(post_id, html):
    # Per-post HTML fixups applied before producing the JSON. Both
    # content.orig and content.markdown derive from the returned HTML,
    # so post_id-specific tweaks here also keep the validator happy.
    # Default is pass-through; add branches per post id as needed.
    if post_id == '10':
        html = re.sub(r'<img src="<img src="http://www.geocitites.com', '<img src="http://www.geocities.com', html)
    return html


def parse_post(text, post_id):
    m = HEADER_RE.search(text)
    if not m:
        return None
    date_orig = m.group('date').strip()
    name = (m.group('name_link') or m.group('name_plain') or '').strip()
    email = (m.group('email') or '').strip() or None
    if email and '@' not in email:
        print(f'  WARN: suspicious email {email!r} for {name!r}', file=sys.stderr)

    try:
        iso = datetime.strptime(date_orig, '%B %d, %Y at %H:%M:%S') \
            .replace(tzinfo=timezone.utc).isoformat()
    except ValueError:
        iso = None

    rest = text[m.end():]
    rm = REPLY_RE.match(rest)
    if rm:
        rest = rest[rm.end():]
    end = CONTENT_END_RE.search(rest)
    body = rest[:end.start()] if end else rest
    body = body.rstrip()
    body = pre_json_fixes(post_id, body)

    markdown = html_to_markdown(body, post_id)
    markdown = colon_quotes_to_blockquotes(markdown)
    markdown = close_blockquote_before_reply(markdown)
    images, links = extract_media_from_markdown(markdown)
    return {
        'timestamp': {'orig': date_orig, 'iso8601': iso},
        'author':    {'name': name, 'email': email, 'website': None},
        'content':   {'orig': body, 'markdown': markdown,
                      'images': images, 'links': links},
    }


def html_to_markdown(html, post_id):
    if not html.strip():
        return ''
    cmd = (
        '. ./lib/markup.sh; '
        '. ./converters/stals.sh; '
        'stals_canonicalize_inline_tags '
        '| MARKUP_CONTEXT="post $POST_ID" normalize_underline_to_bold_italic '
        '| pandoc --from=html --to=gfm-raw_html --wrap=none --lua-filter=./lib/pandoc_breaks.lua'
    )
    env = {**os.environ, 'POST_ID': post_id}
    res = subprocess.run(
        ['bash', '-c', cmd],
        input=html, text=True, capture_output=True, env=env,
    )
    if res.returncode != 0:
        print(f'  WARN: pandoc failed: {res.stderr.strip()}', file=sys.stderr)
        return ''
    if res.stderr.strip():
        sys.stderr.write(res.stderr)
    return res.stdout.strip()


def chain_sort_key(chain):
    return tuple(int(p) for p in chain.split('_'))


def chain_to_post_id(chain):
    return chain.split('_')[-1]


def chain_url(chain):
    return URL_PREFIX + chain_to_post_id(chain) + '.html'


chain_files = {}
for entry in os.listdir(topic_dir):
    p = os.path.join(topic_dir, entry)
    if not os.path.isdir(p):
        continue
    if not entry or not all(c.isdigit() or c == '_' for c in entry):
        continue
    snaps = sorted(
        (s[:-5], os.path.join(p, s))
        for s in os.listdir(p) if s.endswith('.html')
    )
    if snaps:
        chain_files[entry] = snaps

required = set(chain_files)
for chain in list(chain_files):
    parts = chain.split('_')
    while len(parts) > 1:
        parts.pop()
        required.add('_'.join(parts))
missing = required - set(chain_files)

parsed = {}
for chain, snaps in chain_files.items():
    md5s, bodies = set(), []
    for ts, path in snaps:
        data = open(path, 'rb').read()
        md5s.add(hashlib.md5(strip_followups(data)).hexdigest())
        bodies.append((ts, data))
    if len(md5s) > 1:
        print(f'  WARN: {len(md5s)} differing snapshots for chain {chain} '
              f'(topic {topic_id}); using latest ({bodies[-1][0]})', file=sys.stderr)
    chosen_ts, chosen_data = bodies[-1]
    text = decode_html_bytes(chosen_data)
    info = parse_post(text, post_id=chain_to_post_id(chain))
    parsed[chain] = (chosen_ts, info)

title = board_titles.get(topic_id) or dir_title or None

posts_out = []
for chain in sorted(required, key=chain_sort_key):
    pid = chain_to_post_id(chain)
    if chain in missing:
        meta_ts, meta_author = missing_post_meta(pid)
        posts_out.append({
            'post': {'id': pid, 'chain': chain, 'missing': True},
            'timestamp': meta_ts, 'author': meta_author, 'content': None,
        })
        continue
    ts, info = parsed[chain]
    if info is None:
        meta_ts, meta_author = missing_post_meta(pid)
        posts_out.append({
            'post': {'id': pid, 'chain': chain, 'url': chain_url(chain),
                     'snapshot_ts': ts, 'missing': True},
            'timestamp': meta_ts, 'author': meta_author, 'content': None,
        })
        continue
    posts_out.append({
        'post': {'id': pid, 'chain': chain, 'url': chain_url(chain),
                 'snapshot_ts': ts, 'missing': False},
        'timestamp': info['timestamp'],
        'author': info['author'],
        'content': info['content'],
    })

json.dump({'thread_id': topic_id, 'title': title, 'posts': posts_out},
          sys.stdout, indent=2, ensure_ascii=False)
sys.stdout.write('\n')
PY
}

# Override the lib's page.html-centric run_convert_mode for the Stals
# layout: every topic dir sits directly under the single board dir, which
# is exactly what the shared walker handles.
run_convert_mode() {
  run_convert_mode_single_board_topics
}
