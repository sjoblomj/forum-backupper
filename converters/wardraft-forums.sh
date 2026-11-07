# JSON conversion for the wardraft forum.
#
# Layout on disk:
#   $WB_BOARD_DIR/<id> - <title>/<chain>/<ts>.html
# where <chain> encodes the reply tree position ("0" for the root post,
# "1", "1_2", "1_2_1", ... for descendants). Each chain dir holds one
# or more byte-identical snapshots; we pick the lexically-latest one
# and warn on stderr if any of them differ.
#
# Output:
#   $WB_BOARD_DIR/<id> - <title>/page.json
# One JSON per topic, with posts in DFS preorder. Missing ancestors get
# an explicit {"chain": "...", "missing": true} placeholder so the tree
# stays intact even when IA never crawled some intermediate replies.

# Rewrite WarDraft's uppercase inline-formatting tags into the canonical
# <b>/<i>/<u> shape expected by normalize_underline_to_bold_italic
# (lib/markup.sh). The corpus has no underline markup, so this is a no-op
# for underline today; the function exists so the WarDraft pipeline runs
# the same canonicalize + normalize stages as the other converters.
wardraft_forums_canonicalize_inline_tags() {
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

MD_QUOTE_PREFIX_RE = re.compile(r'^(?:\\?>)+')


def quote_markers_to_blockquotes(md):
    # The posts quote their parents email-style: a "&gt;" per level at the
    # start of each line. Pandoc keeps them as literal text ("\>"); turn
    # them into real gfm blockquotes. Wherever the quote depth changes
    # (into or out of a quote, or between nesting levels), a separator
    # line goes in between, or the lower-depth line would be pulled into
    # the deeper quote as a lazy continuation. The separator keeps the
    # quote levels both sides share ('>' between '>>a' and '>b'), so the
    # outer quote stays one block. A quoted empty line ('>') separates
    # paragraphs within its quote. The hard break ("\") ending the line
    # before a separator goes, as GFM would show it as a literal "\".
    def hard_break(line):
        return (len(line) - len(line.rstrip('\\'))) % 2 == 1

    items = []  # (depth, content); content None for a separator
    for line in md.split('\n'):
        m = MD_QUOTE_PREFIX_RE.match(line)
        depth = m.group(0).count('>') if m else 0
        content = line[m.end():] if m else line
        body = content[:-1] if hard_break(content) else content
        items.append((depth, content if body.strip() else None))

    out = []  # (depth, content); content None for a separator

    def separator(depth):
        if out and out[-1][1] is not None and hard_break(out[-1][1]):
            out[-1] = (out[-1][0], out[-1][1][:-1])
        out.append((depth, None))

    for depth, content in items:
        if content is None:
            separator(depth)
            continue
        if out and out[-1][0] != depth and (out[-1][1] is not None or out[-1][0] > depth):
            separator(min(depth, out[-1][0]))
        out.append((depth, content))
    separator(0)
    out.pop()

    return '\n'.join('>' * d + (c or '') for d, c in out)


topic_dir = sys.argv[1].rstrip('/')
basename = os.path.basename(topic_dir)
if ' - ' in basename:
    topic_id, dir_title = basename.split(' - ', 1)
else:
    topic_id, dir_title = basename, ''

# A "missing" post (root or reply) has no archived content, but the
# board's .metadata often still knows who posted it and when, from
# parsing the board's own index page. Use that to fill in author/
# timestamp for an otherwise-empty "missing" stub.
def load_board_postinfo(topic_dir):
    board_dir = os.path.dirname(topic_dir)
    meta_path = os.path.join(os.path.dirname(board_dir), '.metadata')
    try:
        with open(meta_path, encoding='utf-8') as f:
            data = json.load(f)
    except (OSError, ValueError):
        return {}
    return (data.get('adapter') or {}).get('postinfo') or {}

board_postinfo = load_board_postinfo(topic_dir)


def missing_post_meta(chain):
    # postinfo is keyed by the raw post id: bare "<topic_id>" for the
    # root (chain "0"), "<topic_id>_<chain>" for replies.
    key = topic_id if chain == '0' else f'{topic_id}_{chain}'
    info = board_postinfo.get(key)
    if not info:
        return None, None
    timestamp = {'orig': info.get('date_orig') or None, 'iso8601': info.get('date_iso8601') or None}
    author = {'name': info.get('author') or None, 'email': None, 'website': None}
    return timestamp, author


URL_PREFIX = "http://www.unet.univie.ac.at:80/~a8900070/cgi-bin/wdnget.cgi?"

HEADER_RE = re.compile(
    r'<HR><B>At ([^<]+?) <I>(.*?)</I></B>'
    r'(?:\s*\(\s*(.*?)\s*\)\s*)?'
    r'<B>\s*wrote:\s*</B>\s*<P>',
    re.DOTALL,
)
EMAIL_RE = re.compile(r'<A\s+HREF="mailto:([^"]*)"[^>]*>[^<]*</A>', re.IGNORECASE)
LINK_RE  = re.compile(r'<A\s+HREF="((?!mailto:)[^"]+)"[^>]*>[^<]*</A>', re.IGNORECASE)
TITLE_BLOCK_RE = re.compile(r'^\s*<CENTER><B>(.*?)</B></CENTER>\s*<P>', re.DOTALL | re.IGNORECASE)
CONTENT_END_RE = re.compile(r'<HR>\s*<CENTER>', re.IGNORECASE)

MD_IMAGE_RE    = re.compile(r'!\[(?:[^\[\]\\]|\\[\s\S]|\[(?:[^\[\]\\]|\\[\s\S])*\])*\]\(([^)\s]+)(?:\s+"[^"]*")?\)')
MD_LINK_RE     = re.compile(r'(?<!\!)\[(?:[^\[\]\\]|\\[\s\S]|\[(?:[^\[\]\\]|\\[\s\S])*\])*\]\(([^)\s]+)(?:\s+"[^"]*")?\)')
MD_AUTOLINK_RE = re.compile(r'<(https?://[^>]+)>')


def decode_html_bytes(data):
    # These captures are late-90s/early-2000s pages; despite being served
    # without a charset, most are actually Windows-1252 (curly quotes,
    # accented letters typed straight from a Windows editor), not UTF-8.
    # Try UTF-8 first so genuinely UTF-8 pages decode correctly, then fall
    # back to cp1252, then latin-1 (which never fails) as a last resort,
    # rather than silently replacing undecodable bytes with U+FFFD.
    for enc in ('utf-8', 'cp1252'):
        try:
            return data.decode(enc)
        except UnicodeDecodeError:
            continue
    return data.decode('latin-1')


def extract_media_from_markdown(text):
    images = MD_IMAGE_RE.findall(text)
    links  = MD_LINK_RE.findall(text) + MD_AUTOLINK_RE.findall(text)
    return images, links


QUOTE_LINE_RE = re.compile(r'^(\s*)((?:&gt;)+)(.*)$', re.DOTALL)


def restore_wrapped_quote_breaks(html):
    # Some repliers' quoting tools hard-wrapped the quoted text at ~60
    # columns and put a "&gt;" at the start of every wrapped line, but the
    # board then turned the newlines into spaces. That leaves quote
    # markers mid-line, right after a space ("far more &gt;knowledgable"),
    # at 51-61 columns apart. Put the line breaks back so that each
    # wrapped line becomes a quote line of its own.
    #
    # A wrapped continuation belongs to the same quote as the line it
    # continues. It gets that line's quote depth, not the single "&gt;"
    # written mid-line, which the tool added without looking at how
    # deeply the line was already quoted (">>...messed >up" is all
    # Brian S's text, so it is all depth 2).
    #
    # Only call this for posts whose every mid-line " &gt;" has been
    # checked to be such a wrap marker.
    lines = html.split('<BR>')
    for i, line in enumerate(lines):
        m = QUOTE_LINE_RE.match(line)
        if not m:
            continue
        lead, prefix, rest = m.groups()
        rest = re.sub(r' +&gt;', '<BR>' + prefix, rest)
        lines[i] = lead + prefix + rest
    return '<BR>'.join(lines)


def pre_json_fixes(post_id, html):
    # Per-post HTML fixups applied before producing the JSON. Both
    # content.orig and content.markdown derive from the returned HTML,
    # so post_id-specific tweaks here also keep the validator happy
    # without needing a parallel validator_prepare_html_for_post arm.
    # Add a branch per post id that needs special treatment; the
    # default is pass-through

    if post_id == '146_3':
        html = re.sub(r'&lt;g&gt;\)', ')', html)
        # Quoted text wrapped at ~60 columns whose line breaks were lost
        # (">Is it possible ... I want &gt;to add ore ..."). Verified
        # against the wayback-captured HTML: every mid-line " &gt;" here
        # sits at a wrap column.
        html = restore_wrapped_quote_breaks(html)
    if post_id in ('171_1_1', '171_1_2', '171_1_2_1'):
        # Same lost ~60-column quote wrapping as 146_3 ("far more
        # &gt;knowledgable", "messed &gt;up", "graphics &gt;conversions").
        # Dr. Jekyl's original post (171_1) has no breaks there, so the
        # markers come from the repliers' quoting, one per wrapped line.
        html = restore_wrapped_quote_breaks(html)
    # The board's quoting inserted a "&gt;" at exactly character 512 of a
    # long quoted line (at 512 and 514 once requoted), even mid-word. They
    # are not line breaks or anything typed on purpose: the quoted
    # originals read "scratch." and "the".
    if post_id == '146_1_2_1_1_1_1_1':
        html = html.replace('scratch.&gt;', 'scratch.')
    if post_id == '157_1_1':
        html = html.replace('both th&gt;e quabarans', 'both the quabarans')
    if post_id == '157_1_1_1':
        html = html.replace('both t&gt;h&gt;e quabarans', 'both the quabarans')
    if post_id == '165_9':
        # Remove the last row of dashes to prevent the line before to turn
        # into a setext heading.
        html = re.sub(r'<BR>---------------', '', html)
    if post_id == '165_8':
        html = re.sub(r'<BR>&gt;&gt;', '', html)
        html = re.sub(r'<BR>&lt;&lt;', '', html)
        html = re.sub(r'<BR>War2 EXE Editor \(please read\)', '', html)
        html = re.sub(r"<BR>I have just released an exe editor, it allows all kinds of cool modifications\.\. If you'd like to check it out please do! :\)", "<BR>&gt; I have just released an exe editor, it allows all kinds of cool modifications.. If you'd like to check it out please do! :)", html)

    return html


def parse_post(text, is_root, post_id):
    m = HEADER_RE.search(text)
    if not m:
        return None
    date_orig = m.group(1).strip()
    name = m.group(2).strip()
    paren = m.group(3) or ''

    email = website = None
    em = EMAIL_RE.search(paren)
    if em:
        email = em.group(1).strip() or None
        if email and '@' not in email:
            print(f'  WARN: suspicious email {email!r} for {name!r}', file=sys.stderr)
    lm = LINK_RE.search(paren)
    if lm:
        website = lm.group(1).strip() or None

    try:
        iso = datetime.strptime(date_orig, '%a %b %d %H:%M:%S %Y') \
            .replace(tzinfo=timezone.utc).isoformat()
    except ValueError:
        iso = None

    rest = text[m.end():]
    end = CONTENT_END_RE.search(rest)
    body = rest[:end.start()] if end else rest

    title = None
    if is_root:
        tm = TITLE_BLOCK_RE.match(body)
        if tm:
            title = tm.group(1).strip()
            body = body[tm.end():]
    body = body.rstrip()
    body = pre_json_fixes(post_id, body)

    markdown = html_to_markdown(body, post_id)
    images, links = extract_media_from_markdown(markdown)
    return {
        'timestamp': {'orig': date_orig, 'iso8601': iso},
        'author':    {'name': name, 'email': email, 'website': website},
        'content':   {'orig': body, 'markdown': markdown,
                      'images': images, 'links': links},
        'title':     title,
    }


def html_to_markdown(html, post_id):
    if not html.strip():
        return ''
    cmd = (
        '. ./lib/markup.sh; '
        '. ./converters/wardraft-forums.sh; '
        'wardraft_forums_canonicalize_inline_tags '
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
    # Greedy &gt; / &lt; -> > / <. A leading > becomes a real gfm blockquote,
    # which matches the original author's intent (quoting parent posts).
    out = res.stdout.replace('&gt;', '>').replace('&lt;', '<')
    out = quote_markers_to_blockquotes(out)
    return out.strip()


def chain_sort_key(chain):
    if chain == '0':
        return ()
    return tuple(int(p) for p in chain.split('_'))


def chain_url(chain):
    return URL_PREFIX + (topic_id if chain == '0' else f'{topic_id}_{chain}')


chain_files = {}
for entry in os.listdir(topic_dir):
    p = os.path.join(topic_dir, entry)
    if not os.path.isdir(p):
        continue
    if not (entry == '0' or all(c.isdigit() or c == '_' for c in entry)):
        continue
    snaps = sorted(
        (s[:-5], os.path.join(p, s))
        for s in os.listdir(p) if s.endswith('.html')
    )
    if snaps:
        chain_files[entry] = snaps

required = set(chain_files)
for chain in list(chain_files):
    if chain == '0':
        continue
    parts = chain.split('_')
    while parts:
        parts.pop()
        required.add('_'.join(parts) if parts else '0')
missing = required - set(chain_files)

parsed = {}
for chain, snaps in chain_files.items():
    md5s, bodies = set(), []
    for ts, path in snaps:
        data = open(path, 'rb').read()
        md5s.add(hashlib.md5(data).hexdigest())
        bodies.append((ts, data))
    if len(md5s) > 1:
        print(f'  WARN: {len(md5s)} differing snapshots for chain {chain} '
              f'(topic {topic_id}); using latest ({bodies[-1][0]})', file=sys.stderr)
    chosen_ts, chosen_data = bodies[-1]
    text = decode_html_bytes(chosen_data)
    info = parse_post(text, is_root=(chain == '0'), post_id=f'{topic_id}_{chain}')
    parsed[chain] = (chosen_ts, info)

title = (parsed.get('0', (None, {}))[1] or {}).get('title') or dir_title or None

def post_id(chain):
    return f'{topic_id}_{chain}'

posts_out = []
for chain in sorted(required, key=chain_sort_key):
    if chain in missing:
        meta_ts, meta_author = missing_post_meta(chain)
        posts_out.append({
            'post': {'id': post_id(chain), 'chain': chain, 'missing': True},
            'timestamp': meta_ts, 'author': meta_author, 'content': None,
        })
        continue
    ts, info = parsed[chain]
    if info is None:
        meta_ts, meta_author = missing_post_meta(chain)
        posts_out.append({
            'post': {'id': post_id(chain), 'chain': chain, 'url': chain_url(chain),
                     'snapshot_ts': ts, 'missing': True},
            'timestamp': meta_ts, 'author': meta_author, 'content': None,
        })
        continue
    posts_out.append({
        'post': {'id': post_id(chain), 'chain': chain, 'url': chain_url(chain),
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

# Override the lib's page.html-centric run_convert_mode for the wardraft
# layout: every topic dir sits directly under the single board dir, which
# is exactly what the shared walker handles.
run_convert_mode() {
  run_convert_mode_single_board_topics
}
