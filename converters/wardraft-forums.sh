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

topic_dir = sys.argv[1].rstrip('/')
basename = os.path.basename(topic_dir)
if ' - ' in basename:
    topic_id, dir_title = basename.split(' - ', 1)
else:
    topic_id, dir_title = basename, ''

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

MD_IMAGE_RE    = re.compile(r'!\[[^\]]*\]\(([^)\s]+)(?:\s+"[^"]*")?\)')
MD_LINK_RE     = re.compile(r'(?<!\!)\[[^\]]*\]\(([^)\s]+)(?:\s+"[^"]*")?\)')
MD_AUTOLINK_RE = re.compile(r'<(https?://[^>]+)>')


def extract_media_from_markdown(text):
    images = MD_IMAGE_RE.findall(text)
    links  = MD_LINK_RE.findall(text) + MD_AUTOLINK_RE.findall(text)
    return images, links


def pre_json_fixes(post_id, html):
    # Per-post HTML fixups applied before producing the JSON. Both
    # content.orig and content.markdown derive from the returned HTML,
    # so post_id-specific tweaks here also keep the validator happy
    # without needing a parallel validator_prepare_html_for_post arm.
    # Add a branch per post id that needs special treatment; the
    # default is pass-through

    if post_id == '146_3':
        html = re.sub(r'&lt;g&gt;\)', ')', html)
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
        '| pandoc --from=html --to=gfm-raw_html --wrap=none'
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
    text = chosen_data.decode('utf-8', errors='replace')
    info = parse_post(text, is_root=(chain == '0'), post_id=f'{topic_id}_{chain}')
    parsed[chain] = (chosen_ts, info)

title = dir_title or (parsed.get('0', (None, {}))[1] or {}).get('title') or None

def post_id(chain):
    return f'{topic_id}_{chain}'

posts_out = []
for chain in sorted(required, key=chain_sort_key):
    if chain in missing:
        posts_out.append({
            'post': {'id': post_id(chain), 'chain': chain, 'missing': True},
            'timestamp': None, 'author': None, 'content': None,
        })
        continue
    ts, info = parsed[chain]
    if info is None:
        posts_out.append({
            'post': {'id': post_id(chain), 'chain': chain, 'url': chain_url(chain),
                     'snapshot_ts': ts, 'missing': True},
            'timestamp': None, 'author': None, 'content': None,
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
# layout: walk topic dirs and emit one page.json per topic.
run_convert_mode() {
  : "${OUTPUT_DIR:?OUTPUT_DIR is required}"
  [ -d "$OUTPUT_DIR" ] || { echo "Output dir not found: $OUTPUT_DIR" >&2; exit 1; }

  # JSON report target: convert only the topic dirs listed in the report.
  if [ -n "${TARGET_JSON:-}" ]; then
    convert_topics_from_json_target
    return
  fi

  : "${BOARDS:?BOARDS is required}"
  board_id="$(echo "$BOARDS" | awk '{print $1}')"
  board_name="$(get_board_name "$board_id" | sanitize_filepath)"
  board_dir="$OUTPUT_DIR/${board_id} - ${board_name}"
  [ -d "$board_dir" ] || { echo "Board dir not found: $board_dir" >&2; exit 1; }

  for topic_dir in "$board_dir"/*/; do
    [ -d "$topic_dir" ] || continue
    name="$(basename "$topic_dir")"
    tid="${name%% - *}"
    case "$tid" in
      ""|*[!0-9]*) continue ;;
    esac

    out="${topic_dir%/}/page.json"
    warn_file="$(mktemp)"
    printf 'Converting topic %s\n' "$tid"
    topic_to_json "${topic_dir%/}" > "$out" 2>"$warn_file"
    [ -s "$warn_file" ] && cat "$warn_file" >&2
    sync_meta_set_warnings "$(get_metadata_path "${topic_dir%/}")" "$(cat "$warn_file")"
    rm -f "$warn_file"
    worklist_add_page_dir "${topic_dir%/}"
  done
}
