warcraft2_online_normalize_text_bytes() {
  warcraft2_online_strip_phpsessid
}

# Avatar URL normalizer. Malformed avatar URLs can here be fixed.
warcraft2_online_normalize_avatar_url() {
  local url="$1" user_id="$2" post_id="$3"
  printf '%s' "$url"
}

# Removes SMF's PHPSESSID query parameter from every URL in the HTML so the
# extracted post/avatar/link/signature URLs are stable across re-fetches
# (each fetch otherwise yields a fresh session id, polluting the JSON).
warcraft2_online_strip_phpsessid() {
  sed -E '
    s#\?PHPSESSID=[A-Za-z0-9]+(&amp;|&|;)#?#g
    s#(&amp;|&|;)PHPSESSID=[A-Za-z0-9]+##g
    s#\?PHPSESSID=[A-Za-z0-9]+##g
  '
}

# Rewrites SMF's YouTube embed scaffolding
#   <div ...><div class="yt-wrapper"><iframe ... src="https://www.youtube.com/embed/ID" ...></iframe></div></div>
# to a plain <a href="https://www.youtube.com/watch?v=ID">YouTube</a>, so
# pandoc emits a normal Markdown link rather than dropping the embed URL
# (and so the generic iframe rewriter does not turn it into a link to
# the /embed/ URL with the bare URL as label).
#
# When the original post pasted a YouTube share link (the "Share" button
# produces a URL like https://youtu.be/ID?si=TOKEN), SMF's embed BBCode
# only consumes up to and including the leading "s" of "si=", leaving a
# stray "i=TOKEN" text node immediately after the embed. That text is
# tracking noise, not post content, so it is dropped here as part of the
# same substitution. Left in place, pandoc emits it directly abutting the
# link's closing ")" with no separating space (e.g. "...)i=TOKEN"), which
# is later mis-rendered by `pandoc --to=plain` (see validators/
# html_to_markdown.sh) and trips the in-order text-segment check.
# A second, rarer embed shape is a playlist rather than a single video:
#   src="https://www.youtube.com/embed?listType=playlist&list=ID"
# which is rewritten to a plain link to the playlist page.
warcraft2_online_rewrite_youtube_embeds() {
  sed -E '
    s#<div[^>]*><div class="yt-wrapper"><iframe[^>]*[[:space:]]src="https://www\.youtube\.com/embed/([A-Za-z0-9_-]+)"[^>]*></iframe></div></div>(i=[A-Za-z0-9_-]{6,20})?#<a href="https://www.youtube.com/watch?v=\1">YouTube</a>#g
    s#<div[^>]*><div class="yt-wrapper"><iframe[^>]*[[:space:]]src="https://www\.youtube\.com/embed\?listType=playlist&list=([A-Za-z0-9_-]+)"[^>]*></iframe></div></div>#<a href="https://www.youtube.com/playlist?list=\1">YouTube</a>#g
  '
}

# Rewrites the mangled [tweet]ID[/tweet] BBCode that SMF renders as:
#   <a href="http://[tweet" class="bbc_link" ...>ID[/tweet]]</a>
#   <blockquote class="twitter-tweet">…</blockquote>
#   <script …></script>[/url]
# The href "http://[tweet" is junk (the opening [tweet] BBCode tag got
# embedded verbatim into the href value). The tweet ID is recoverable
# from the link text before "[/tweet]]". The blockquote already carries
# the tweet body, so only the anchor needs fixing: it is rewritten to a
# canonical https://twitter.com/i/web/status/ID link so the markdown
# contains a valid URL and the validator's URL-presence check is
# satisfied. The matching rewrite in validator_prepare_html_for_post_default
# applies the same transformation to content.orig so the URL collector
# extracts the corrected URL rather than the junk "http://[tweet" href.
#
# Some occurrences carry extra junk: a stray "]" or "/photo/N]" tail
# before the (sometimes missing) </a>, and/or a literal "Invalid Tweet
# ID[/url]" fallback string SMF glued on right after — with no
# separating whitespace. Left in place, that abutting "[/url]" text
# makes pandoc's plain-text re-render escape the leading "[" (emitting
# "\[/url]"), which breaks the validator's in-order text-segment check
# even though the link itself is now valid. The first rule below covers
# the common clean case (anchor closes immediately, no junk); the
# second is a permissive fallback that just fixes the href for any
# other tail shape; the third drops the "Invalid Tweet ID[/url]" fallback
# text outright, since it is SMF-generated noise, not real post content.
warcraft2_online_rewrite_tweet_embeds() {
  sed -E '
    s|<a href="http://\[tweet" class="bbc_link" target="_blank" rel="noopener noreferrer">([0-9]+)\[/tweet\]\]</a>|<a href="https://twitter.com/i/web/status/\1">https://twitter.com/i/web/status/\1</a>|g
    s|<a href="http://\[tweet" class="bbc_link" target="_blank" rel="noopener noreferrer">([0-9]+)|<a href="https://twitter.com/i/web/status/\1">\1|g
    s|Invalid Tweet ID\[/url\]||g
  '
}

# Separates "!" from a following <a> tag so pandoc does not interpret
# it as image syntax (![...](...)) and drop the "!".
warcraft2_online_separate_exclamation_links() {
  sed -E 's#!(<a)#! \1#g'
}

# Merges a trailing closing parenthesis into a Wikipedia-style URL that
# SMF auto-linked but truncated at the "(", leaving the ")" as a stray
# text node (e.g. <a href="...MPQ_(file_format">...</a>) ).
warcraft2_online_fix_parenthetical_links() {
  sed -E 's#<a href="([^"]*\([^"]*)"[^>]*>([^<]*)</a>\)#<a href="\1)">\2)</a>#g'
}

# Rewrites <iframe src="URL" ...></iframe> to <a href="URL">URL</a> so
# the default pandoc pipeline renders it as a plain Markdown link instead
# of either fetching the embedded page or leaving raw HTML behind.
warcraft2_online_rewrite_iframes() {
  sed -E 's#<iframe[^>]*[[:space:]]src="([^"]+)"[^>]*>[[:space:]]*</iframe>#<a href="\1">\1</a>#g'
}

# Collapses the AEVA media-embed scaffolding that SMF wraps around iframes:
#   <div style="margin-top: 15px;"><a href="URL">URL</a></div>
#     [<br />] <a href="" class="aeva_link ...">CAPTION</a>
# is reduced to a single <a href="URL">CAPTION or URL</a>, which pandoc can
# render as a normal Markdown link. A caption may contain inline markup, as in
# the "<strong>!</strong> No longer available" that replaces a dead video.
warcraft2_online_collapse_aeva() {
  sed -E '
    s#<div style="margin-top:[[:space:]]*15px;">[[:space:]]*(<a href="[^"]+">[^<]*</a>)[[:space:]]*</div>#\1#g
    s#<a href=""[^>]*class="[^"]*aeva_link[^"]*"[^>]*>(([^<]|<[^/a]|</[^a])*)</a>#\1#g
  '
}

# Strips the SMF "quote chrome" (header/footer divs around <blockquote>) so
# pandoc can render the quote natively without leaving raw HTML behind.
# Two header variants are handled: one where the topslice carries a
# "Quote from: NAME" link — optionally with a literal text prefix such
# as "Quote from: " sitting in front of the <a> (kept as a <p> so pandoc
# still emits the prefix and link text) — and one where it is the plain
# "Quote" label (dropped entirely; the <blockquote>'s "> " prefix
# already conveys the quote semantics). The matching validator override
# in validators/warcraft2-online.sh strips the plain-text variant on
# the validation side so the segment-order check does not look for the
# missing "Quote" word.
#
# Both header variants' text may have a literal <br /> inside it (SMF
# sometimes wraps the "Quote from: NAME link=topic=... date=..." line),
# so the "no '<'" character class is widened to also accept <br /> tags
# in place of a plain character.
#
# The footer is normally a matched pair of divs, but a small number of
# posts have their content truncated right at "<div class="quotefooter">
# <div class="botslice_quote"></div>" with the outer </div> missing
# entirely (the source HTML itself is cut off there); the second footer
# rule below is a fallback that strips that truncated form when it is
# the very end of the post content.
warcraft2_online_strip_quote_chrome() {
  sed -E '
    s#<div class="quoteheader"><div class="topslice_quote">(([^<]|<br[[:space:]]*/?>)*<a [^>]*>[^<]*</a>)</div></div>#<p>\1</p>#g
    s#<div class="quoteheader"><div class="topslice_quote">([^<]|<br[[:space:]]*/?>)*</div></div>##g
    s#<div class="quotefooter"><div class="botslice_quote">[[:space:]]*</div></div>##g
    s#<div class="quotefooter"><div class="botslice_quote">[[:space:]]*</div>$##
  '
}

# Unwraps SMF /me-action divs (<div class="meaction">* USER does X</div>),
# leaving the inner action text in place. Without this, pandoc would
# leave the raw <div> as inline HTML in the markdown output. Uses
# div-depth tracking (rather than a "no '<'" character class) because
# the action text commonly contains inline tags of its own, e.g. a
# trailing smiley <img>, so a plain-text-only match would fail to find
# the closing </div> and leave the whole div unstripped.
warcraft2_online_strip_meaction_divs() {
  python3 -c '
import re, sys

text = sys.stdin.read()
open_re  = re.compile(r"<div\b[^>]*>")
close_re = re.compile(r"</div>")
meaction_open_re = re.compile(r"<div class=\"meaction\">")

def find_matching_close(s, start):
    depth = 1
    i = start
    while i < len(s):
        o = open_re.search(s, i)
        c = close_re.search(s, i)
        if c is None:
            return -1
        if o is not None and o.start() < c.start():
            depth += 1
            i = o.end()
        else:
            depth -= 1
            if depth == 0:
                return c.start()
            i = c.end()
    return -1

def unwrap(s):
    out, pos = [], 0
    while True:
        m = meaction_open_re.search(s, pos)
        if not m:
            out.append(s[pos:])
            return "".join(out)
        out.append(s[pos:m.start()])
        inner_start = m.end()
        close_start = find_matching_close(s, inner_start)
        if close_start < 0:
            out.append(s[m.start():])
            return "".join(out)
        out.append(unwrap(s[inner_start:close_start]))
        pos = close_start + len("</div>")

sys.stdout.write(unwrap(text))
'
}

# Strips the SMF "Code: [Select]" header div that precedes every
# <code class="bbc_code"> block, and rewrites the inline <code> into a
# <pre><code>...</code></pre> wrapped in __FORUM_FENCE_OPEN__ /
# __FORUM_FENCE_CLOSE__ sentinels so pandoc emits an indented block
# that warcraft2_online_finalize_sentinel_fences later promotes to a
# triple-backtick fenced code block. <br /> inside the code body is
# rewritten to a newline so the fenced block preserves the original
# line structure instead of collapsing to a single-line inline span.
warcraft2_online_rewrite_code_blocks() {
  python3 -c '
import re, sys
text = sys.stdin.read()
text = re.sub(
    r"<div class=\"codeheader\">Code: <a [^>]*>\[Select\]</a></div>",
    "",
    text,
)
def conv(m):
    body = re.sub(r"<br[ \t]*/?>", "\n", m.group(1))
    return "<pre><code>__FORUM_FENCE_OPEN__\n" + body + "\n__FORUM_FENCE_CLOSE__</code></pre>"
text = re.sub(
    r"<code class=\"bbc_code\">(.*?)</code>",
    conv,
    text,
    flags=re.DOTALL,
)
sys.stdout.write(text)
'
}

# Drops attributes from <img> and <a> tags that GFM cannot represent
# (class on either; target/rel on <a>; width/height on <img>). Without this,
# pandoc leaves the whole tag as raw HTML in its GFM output; stripping these
# attributes lets pandoc emit a normal Markdown image/link instead.
warcraft2_online_strip_unsupported_attrs() {
  sed -E '
    s#(<(img|a)[^>]*) class="[^"]*"#\1#g
    s#(<a[[:space:]][^>]*) target="[^"]*"#\1#g
    s#(<a[[:space:]][^>]*) rel="[^"]*"#\1#g
    s#(<img[^>]*) width="[^"]*"#\1#g
    s#(<img[^>]*) height="[^"]*"#\1#g
  '
}

# Unwraps SMF spoiler boxes:
#   <div class="sp-wrap">
#     <div class="sp-head sp-open">LABEL</div>
#     <div class="sp-body">CONTENT</div>
#   </div>
# becomes "<b>Spoiler: LABEL</b> CONTENT" (or just "<b>Spoiler</b> CONTENT"
# when LABEL is empty or equals "Spoiler"). Uses div-depth tracking rather
# than a plain regex because sp-body may contain nested divs (e.g. quote
# chrome) and spoilers can themselves be nested.
warcraft2_online_unwrap_spoilers() {
  python3 -c '
import re, sys

text = sys.stdin.read()
open_re  = re.compile(r"<div\b[^>]*>")
close_re = re.compile(r"</div>")
wrap_re  = re.compile(r"<div class=\"sp-wrap\">")
head_re  = re.compile(r"<div class=\"sp-head[^\"]*\">(.*?)</div>")
body_open_re  = re.compile(r"^\s*<div class=\"sp-body\">")
body_close_re = re.compile(r"</div>\s*$")

def find_matching_close(s, start):
    depth = 1
    i = start
    while i < len(s):
        o = open_re.search(s, i)
        c = close_re.search(s, i)
        if c is None:
            return -1
        if o is not None and o.start() < c.start():
            depth += 1
            i = o.end()
        else:
            depth -= 1
            if depth == 0:
                return c.start()
            i = c.end()
    return -1

def unwrap(s):
    out, pos = [], 0
    while True:
        m = wrap_re.search(s, pos)
        if not m:
            out.append(s[pos:])
            return "".join(out)
        out.append(s[pos:m.start()])
        inner_start = m.end()
        close_start = find_matching_close(s, inner_start)
        if close_start < 0:
            out.append(s[m.start():])
            return "".join(out)
        inner = s[inner_start:close_start]
        head_match = head_re.search(inner)
        label = head_match.group(1).strip() if head_match else ""
        inner = head_re.sub("", inner, count=1)
        inner = body_open_re.sub("", inner)
        inner = body_close_re.sub("", inner)
        if label and label.lower() != "spoiler":
            out.append("<b>Spoiler: " + label + "</b> ")
        else:
            out.append("<b>Spoiler</b> ")
        out.append(unwrap(inner))
        pos = close_start + len("</div>")

sys.stdout.write(unwrap(text))
'
}

# Unwraps <div align="..."> ... </div> and <div style="text-align: ...;">
# ... </div> wrappers, preserving inner content. GFM has no equivalent of
# the deprecated align attribute or of inline text-align styling, so
# pandoc otherwise leaves the whole div as raw HTML in its output. The
# unwrap runs after strip_quote_chrome / unwrap_spoilers so align-divs
# nested inside a <blockquote> quote body are handled the same way as
# top-level ones. Uses div-depth tracking rather than a plain regex so
# the matching </div> is removed even when the inner content contains
# further (unrelated) <div> elements — notably the quotefooter/
# botslice_quote chrome divs that can follow a text-align div inside the
# same quote body. A naive greedy regex (as previously used in several
# per-post pre_markdown_fixes cases) would span past those divs' closing
# tags and unbalance them; depth-tracking here avoids that.
warcraft2_online_strip_align_divs() {
  python3 -c '
import re, sys

text = sys.stdin.read()
open_re  = re.compile(r"<div\b[^>]*>")
close_re = re.compile(r"</div>")
align_open_re = re.compile(
    r"<div\b[^>]*\b(?:align\s*=\s*[\"\x27][^\"\x27]*[\"\x27]"
    r"|style\s*=\s*[\"\x27]\s*text-align\s*:[^\"\x27]*[\"\x27])[^>]*>",
    re.IGNORECASE,
)

def find_matching_close(s, start):
    depth = 1
    i = start
    while i < len(s):
        o = open_re.search(s, i)
        c = close_re.search(s, i)
        if c is None:
            return -1
        if o is not None and o.start() < c.start():
            depth += 1
            i = o.end()
        else:
            depth -= 1
            if depth == 0:
                return c.start()
            i = c.end()
    return -1

def unwrap(s):
    out, pos = [], 0
    while True:
        m = align_open_re.search(s, pos)
        if not m:
            out.append(s[pos:])
            return "".join(out)
        out.append(s[pos:m.start()])
        inner_start = m.end()
        close_start = find_matching_close(s, inner_start)
        if close_start < 0:
            out.append(s[m.start():])
            return "".join(out)
        out.append(unwrap(s[inner_start:close_start]))
        pos = close_start + len("</div>")

sys.stdout.write(unwrap(text))
'
}

# Normalises <span style="text-shadow: ...">…</span> wrappers so the
# resulting Markdown stays clean (pandoc would otherwise keep the raw
# <span> as inline HTML, since GFM has no text-shadow concept):
#   - if the span content is already bold (contains a <strong>), or the
#     span is wrapped exclusively in <strong>…</strong>, the shadow span
#     tags are stripped and any existing <strong> is preserved;
#   - if the span has no bold context, it is replaced by <strong>…</strong>
#     so the visual emphasis is preserved as bold text;
#   - if the shadow span sits in the middle of bold text (i.e. its parent
#     <strong> contains other content beside this span), the span is left
#     unchanged and a warning is printed to stderr.
warcraft2_online_normalize_text_shadows() {
  local post_id="${1:-}"
  POST_ID="$post_id" python3 -c '
import os, re, sys

POST_ID = os.environ.get("POST_ID", "")
text = sys.stdin.read()

shadow_open = re.compile(r"<span style=\"[^\"]*text-shadow[^\"]*\">")
span_open   = re.compile(r"<span\b[^>]*>")
span_close  = re.compile(r"</span>")

def match_span_close(s, after_open):
    depth, i = 1, after_open
    while i < len(s):
        o = span_open.search(s, i)
        c = span_close.search(s, i)
        if c is None:
            return -1
        if o is not None and o.start() < c.start():
            depth += 1
            i = o.end()
        else:
            depth -= 1
            if depth == 0:
                return c.start()
            i = c.end()
    return -1

# Processes text-shadow spans in a single pass, recursing into each
# span'"'"'s own content first so that nested text-shadow spans (e.g. a
# negative-offset shadow span nested inside a positive-offset one) are
# normalized before the outer span'"'"'s content/strong decision is made.
# Without the recursion, whichever branch below embeds "content" verbatim
# (the contains_strong/wrapped_excl/wrapped_extra cases) would leave any
# nested text-shadow span raw and unprocessed, since the outer scan'"'"'s
# position skips past the whole outer span in one jump.
def process(text):
    out, pos = [], 0
    while True:
        m = shadow_open.search(text, pos)
        if not m:
            out.append(text[pos:])
            break
        out.append(text[pos:m.start()])
        open_start, open_end = m.start(), m.end()
        close_start = match_span_close(text, open_end)
        if close_start < 0:
            out.append(text[open_start:])
            break
        close_end = close_start + len("</span>")
        content = process(text[open_end:close_start])
        contains_strong = "<strong" in content

        before = text[:open_start]
        l_open  = before.rfind("<strong>")
        l_close = before.rfind("</strong>")
        in_strong = l_open > l_close
        after = text[close_end:]
        n_open  = after.find("<strong>")
        n_close = after.find("</strong>")
        ends_strong = n_close != -1 and (n_open == -1 or n_close < n_open)
        wrapped_excl = wrapped_extra = False
        if in_strong and ends_strong:
            inner_left  = before[l_open + len("<strong>"):]
            inner_right = after[:n_close]
            if inner_left.strip() == "" and inner_right.strip() == "":
                wrapped_excl = True
            else:
                wrapped_extra = True

        if contains_strong or wrapped_excl:
            out.append(content)
        elif wrapped_extra:
            snippet = re.sub(r"\s+", " ", text[open_start:close_end])[:200]
            label = ("post " + POST_ID + ": ") if POST_ID else ""
            sys.stderr.write(label + "WARNING: text-shadow inside <strong> with"
                             " surrounding bold text; left unchanged: "
                             + snippet + "\n")
            out.append(text[open_start:close_end])
        else:
            out.append("<strong>" + content + "</strong>")
        pos = close_end
    return "".join(out)

sys.stdout.write(process(text))
'
}

# Strips <span class="bbc_*">…</span> wrappers (bbc_size, bbc_color,
# bbc_font), preserving the inner content. GFM has no font-size, inline-
# colour or font-family concept and pandoc would otherwise leave the raw
# span as inline HTML in the output. The class and style attributes
# appear in either order in the source HTML, so the opening-tag pattern
# matches class="<bbc_class>" anywhere within the tag's attribute list.
# Uses span-depth tracking because these spans may contain other spans
# (e.g. bbc_u, text-shadow) and the matching </span> is not necessarily
# the next one. The outer pass loops until no more matches remain so that
# directly nested same-class spans (e.g. bbc_color inside bbc_color in
# post 50470, bbc_size inside bbc_size in post 42728) are both removed.
warcraft2_online_strip_bbc_class() {
  local cls="$1"
  CLS="$cls" python3 -c '
import os, re, sys
cls = os.environ["CLS"]
text = sys.stdin.read()
cls_open  = re.compile(r"<span\b[^>]*\bclass=\"" + re.escape(cls) + r"\"[^>]*>")
span_open = re.compile(r"<span\b[^>]*>")
span_close= re.compile(r"</span>")

def match_close(s, i):
    depth = 1
    while i < len(s):
        o = span_open.search(s, i)
        c = span_close.search(s, i)
        if c is None: return -1
        if o is not None and o.start() < c.start():
            depth += 1; i = o.end()
        else:
            depth -= 1
            if depth == 0: return c.start()
            i = c.end()
    return -1

while True:
    out, pos, changed = [], 0, False
    while True:
        m = cls_open.search(text, pos)
        if not m:
            out.append(text[pos:]); break
        out.append(text[pos:m.start()])
        cs = match_close(text, m.end())
        if cs < 0:
            out.append(text[m.start():]); break
        out.append(text[m.end():cs])
        pos = cs + len("</span>")
        changed = True
    text = "".join(out)
    if not changed: break
sys.stdout.write(text)
'
}

warcraft2_online_strip_bbc_size()  { warcraft2_online_strip_bbc_class bbc_size;  }
warcraft2_online_strip_bbc_color() { warcraft2_online_strip_bbc_class bbc_color; }
warcraft2_online_strip_bbc_font()  { warcraft2_online_strip_bbc_class bbc_font;  }

# Canonicalises inline emphasis tags so the downstream underline
# normaliser only has to reason about <b>/<i>/<u>:
#   <strong>…</strong>       → <b>…</b>
#   <em>…</em>               → <i>…</i>
#   <span class="bbc_u">…</span> → <u>…</u>  (balanced span tracking)
# The bbc_u span needs span-depth tracking because </span> is also used
# by other spans (e.g. text-shadow leftovers).
warcraft2_online_canonicalize_inline_tags() {
  sed -E '
    s#<strong>#<b>#g
    s#</strong>#</b>#g
    s#<em>#<i>#g
    s#</em>#</i>#g
  ' | python3 -c '
import re, sys
text = sys.stdin.read()
u_open    = re.compile(r"<span class=\"bbc_u\">")
span_open = re.compile(r"<span\b[^>]*>")
span_close= re.compile(r"</span>")

def match_close(s, i):
    depth = 1
    while i < len(s):
        o = span_open.search(s, i)
        c = span_close.search(s, i)
        if c is None: return -1
        if o is not None and o.start() < c.start():
            depth += 1; i = o.end()
        else:
            depth -= 1
            if depth == 0: return c.start()
            i = c.end()
    return -1

out, pos = [], 0
while True:
    m = u_open.search(text, pos)
    if not m:
        out.append(text[pos:]); break
    out.append(text[pos:m.start()])
    cs = match_close(text, m.end())
    if cs < 0:
        out.append(text[m.start():]); break
    out.append("<u>" + text[m.end():cs] + "</u>")
    pos = cs + len("</span>")
sys.stdout.write("".join(out))
'
}

# Per-post Markdown fixups applied before pandoc. Add a case arm here for
# each post ID that needs special treatment; the default arm is a no-op.
# Generic pre-pandoc fixes (YouTube embed rewrite, iframe rewrite, AEVA
# collapse, quote chrome, spoiler unwrap, text-shadow normalize,
# unsupported attr strip, bbc_size strip, bbc_color strip, inline tag
# canonicalisation, underline normalisation) are chained by the caller
# in thread_to_json; this function only handles per-post overrides.
warcraft2_online_pre_markdown_fixes() {
  local post_id="$1"
  case "$post_id" in
    60)
      # A YouTube playlist embed's "list=" ID is truncated by SMF's
      # embed BBCode parsing, leaving the tail of the ID ("QguZw") as a
      # stray text node directly after the embed (same truncation
      # quirk as the "i=TOKEN" share-link case handled generically in
      # warcraft2_online_rewrite_youtube_embeds). Drop the noise text.
      sed -e 's|</div></div>QguZw<br />|</div></div><br />|'
    ;;
    68895)
      sed -e 's|<span style="text-shadow: red 1px 1px 1px"><span class="bbc_u"><strong>THIS HAS BEEN EDITED AND REUPLOADED FOR A BONUS MAP <br />AND YOU CAN NOW OPEN THESE MAPS WITH MAP EDITOR<br /></strong></span></span>|<strong>THIS HAS BEEN EDITED AND REUPLOADED FOR A BONUS MAP <br />AND YOU CAN NOW OPEN THESE MAPS WITH MAP EDITOR<br /></strong>|'
    ;;
    82466|26899|21933)
      sed -e 's|!<div style|! <div style|g'
    ;;
    40702)
      sed -e 's|5. Controller for the slot|6. Controller for the slot|'
    ;;
    87053)
      sed -e 's|Warcraft 2 Combat Edition <br />-------------------------|<h2>Warcraft 2 Combat Edition</h2><br />|'
    ;;
    14689)
      sed -e 's|</*sup>||g'
    ;;
    102256|102257|103546)
      sed -E 's|<a href="http://www\.youtube\.com/\[member=3431" class="bbc_link" target="_blank" rel="noopener noreferrer">dannyldd\[/member\]\]http://www\.youtube\.com/<a href="https://forum\.warcraft2\.online/index\.php\?(PHPSESSID=[A-Za-z0-9]+&amp;)?action=profile;u=3431" class="mention">@dannyldd</a></a>|<a href="http://www.youtube.com/@dannyldd" class="bbc_link" target="_blank" rel="noopener noreferrer">http://www.youtube.com/@dannyldd</a>|g'
    ;;
    101478)
      sed -e 's|\[/url||'
    ;;
    101615)
      sed -e 's|\[url=http://Provincal Bloodshed.pud||'
    ;;
    43235)
      sed -e 's|\[/b\]||'
    ;;
    38710|103194)
      sed -e 's|<br />+ |<br />+|g'
    ;;
    26867)
      # Two independent source-HTML issues in this post:
      #  - A <strong> spanning the Jeff Berman quote crosses a <br /><br />
      #    paragraph break; split it into two separate <strong> pairs (one
      #    per paragraph) so pandoc does not leave an unclosed tag.
      #  - A second, unrelated <strong> ("However, hourly workers...")
      #    directly contains another <strong> ("Tom Stanton...") nested
      #    inside it. Since the inner text is already bold via the outer
      #    wrapper, unwrap the inner <strong> pair instead of keeping the
      #    same-tag nesting.
      sed -e 's|through.<br /><br />|through.</strong><br /><br /><strong>|' \
          -e 's|<strong>Tom Stanton, chief executive of Huntsville, Ala.-based Adtran Inc., says he wants his employees to view their roles as more than mere jobs, and go the extra mile when the telecommunications company needs them. </strong>|Tom Stanton, chief executive of Huntsville, Ala.-based Adtran Inc., says he wants his employees to view their roles as more than mere jobs, and go the extra mile when the telecommunications company needs them. |'
    ;;
    13586|13587|101134)
      sed -e 's|<strong><strong>|<strong>|' \
          -e 's|</strong></strong>|</strong>|'
    ;;
    93137)
      # Two malformed [b]/[/b] BBCode tags got interleaved with a
      # surrounding [color=red] span's own tags:
      #  - "[/b</span>]" is a [/b] closer whose "]" ended up on the far
      #    side of the color span's closing "</span>", so it is rewritten
      #    to close both the <strong> and the <span> in the correct order.
      #  - "[<span ...>b]" is a [b] opener whose "[" ended up on the near
      #    side of the color span's opening tag, so it is rewritten to
      #    open both in the correct order.
      #  - The matching close for that second <strong> is itself
      #    crossed with its enclosing color span's close ("</span></strong>"
      #    instead of "</strong></span>", with a stray "[/color]" BBCode
      #    tag glued on); uncross and drop the stray tag in one step.
      sed -e 's|\[/b</span>\]|</strong></span>|g' \
          -e 's|\[<span style="color: red;" class="bbc_color">b\]|<span style="color: red;" class="bbc_color"><strong>|' \
          -e 's|</span></strong>\[/color\]|</strong></span>|'
    ;;
    71537)
      sed -e 's|<strong><span class="bbc_u">|<em>|' \
          -e 's|</span></strong>|</em>|'
    ;;
    90455)
      sed -e 's|<em><br /><em>|<br /><em>|' \
          -e 's|</em></em>|</em>|'
    ;;
    93394)
      sed -e 's|<span style="font-size: 18pt;" class="bbc_size"><strong>any fashion</strong></span>|<em>any fashion</em>|' \
          -e 's|</span></span></span>.<br /></strong><br />|.</span></span></span></strong><br /><br />|'
    ;;
    93263)
      sed -e 's|<strong><br />3. <strong>|<br />3. <strong>|' \
          -e 's|</strong></span>|</span>|'
    ;;
    33126)
      sed -e 's|<br /></strong><br />|<br /><br /></strong>|' \
          -e 's|<strong>And finally|And finally|' \
          -e 's|</strong></strong>|</strong>|'
    ;;
    11440)
      sed -e 's|</a><strong>|</a>|' \
          -e 's|</a></strong>|</a>|'
    ;;
    10841)
      # The author's forum name was literally typed as "N>i<ght" (using
      # angle brackets stylistically). SMF left the ">"/"<" unescaped, so
      # the backup HTML shows a literal, unclosed "<em>" tag in the
      # middle of "N...ght". Escape the "&" in the replacement (sed
      # treats a bare "&" as "insert the whole match") so the result is
      # the literal entity text "N&gt;i&lt;ght", not a mangled
      # self-referential substitution.
      sed -e 's|N<em>ght|N\&gt;i\&lt;ght|g'
    ;;
    27082)
      sed -e 's|<strong><strong>\([^<]*\)</strong></strong>|<strong>\1</strong>|g' \
          -e 's|<em><em>\([^<]*\)</em></em>|<em>\1</em>|g'
    ;;
    12207)
      sed -e 's|<strong><span style="font-size: 24pt;" class="bbc_size">||' \
          -e 's|</span></strong><br /><span style="font-size: 14pt;" class="bbc_size">|<br />|' \
          -e 's|</a><br /><br /><strong><span|</a></strong><br /><br /><strong><span|' \
          -e 's|</a><br /><br /></span></strong></strong></span><div align="center"><strong>|</a></span></strong><br /><br /><div align="center">|' \
          -e 's|<br /><br /></strong></div></div>|</div></div><br /><br />|'
    ;;
    60254)
      sed -e 's|<br /><br /><span class="bbc_u"><strong><br />|<br /><br /><br /><span class="bbc_u"><strong>|'
    ;;
    61121)
      sed -e 's|<em><strong>WOMAN</strong></em>|<strong>WOMAN</strong>|g'
    ;;
    90051)
      sed -e 's|<strong><strong>\([^<]*\)</strong></strong>|<strong>\1</strong>|'
    ;;
    80207|80214)
      sed -e 's|<span class="bbc_u"><em><em><strong>\([^>]*\)</strong></em></em></span>|<em><strong>\1</strong></em>|'
    ;;
    48047)
      sed -e 's|<em>This <strong>could</strong> \*theoretically\*|This <strong>could</strong> <em>theoretically</em>|' \
          -e 's|joining player.</em>|joining player.|'
    ;;
    75598)
      sed -e 's|ROUND 2|ROUND 2</strong></span>|' \
          -e 's|<span style="text-shadow: red 1px 1px 1px"><strong></strong></span></strong></span>||' \
          -e 's|<table class="bbc_table"><tr><td>Guns + Omed<br />VS (BO3)<br />Mousey + Sunya[z][/b][/glow]<br /></td></tr></table>[/b][/glow]|[td]Guns + Omed<br />VS (BO3)<br />Mousey + Sunya[z]|'
    ;;
    4039)
      sed -e 's@<div style="margin-top: 15px;"><iframe width="560" height="315" src="https://www.youtube.com/embed/$2" frameborder="0" allowfullscreen></iframe></div><table class="bbc_table"><tr><td>Viruz &amp; StarTale vs. Braviet &amp; Knitterhemd | NWTR | Warcraft 2 Festival VI Tournament[/url]</td></tr></table><div style="margin-top: 15px;"><iframe width="560" height="315" src="https://www.youtube.com/embed/$2" frameborder="0" allowfullscreen></iframe></div><br /><a href="" target="_blank" class="aeva_link bbc_link new_win">Viruz &amp; StarTale vs. Braviet &amp; Knitterhemd | Warcraft 2 Festival VI Tournament | Artic Circle</a>@<a href="https://www.youtube.com/embed/$2">[td]Viruz &amp; StarTale vs. Braviet &amp; Knitterhemd | NWTR | Warcraft 2 Festival VI Tournament</a><br /><br /><a href="https://www.youtube.com/embed/$2">Viruz &amp; StarTale vs. Braviet &amp; Knitterhemd | Warcraft 2 Festival VI Tournament | Artic Circle</a>@'
    ;;
    83232)
      sed -e 's|<a href=\"http://ladder.war2.ru/record.php?player1=\" class=\"bbc_link\" target=\"_blank\" rel=\"noopener noreferrer\">http://ladder.war2.ru/record.php?player1=</a><table class=\"bbc_table\"><tr><td>ViRuZ&amp;player2=LoNe</td></tr></table><br /><br />add [ TD ] before viruz name, the forum code wont allow the link to be posted correctly|<a href="https://ladder.war2.ru/record.php?player1=[TD]ViRuZ&player2=LoNe">https://ladder.war2.ru/record.php?player1=[TD]ViRuZ&player2=LoNe</a>|'
    ;;
    67144)
      sed -e 's|<span style="color: rgb(0, 0, 0);" class="bbc_color"><span style="font-family: Times New Roman;" class="bbc_font"></span></span><table class="bbc_table"><tr><td><span style="font-size: 2.65em;" class="bbc_size"><span style="color: black;" class="bbc_color">|<br />|g' \
          -e 's|</span></span></td></tr></table>\[/color\]\[/font\]|<br />|g'
    ;;
    92996)
      sed -e 's|<a href="http://ladder.war2.ru/record.php?player1=" class="bbc_link" target="_blank" rel="noopener noreferrer">http://ladder.war2.ru/record.php?player1=</a><table class="bbc_table"><tr><td>baRa&amp;player2=LoNe</td></tr></table>|<a href="https://ladder.war2.ru/record.php?player1=[td]baRa&player2=LoNe">https://ladder.war2.ru/record.php?player1=[td]baRa&player2=LoNe</a>|'
    ;;
    15861|49885|47159|35509|23889|35578|28006|31669|43955|43986|45123|59878|38166|66693|41592|90530|17818|17883|62770|99696|41758|35321|23699|43184|37016|38647|49871|10927|2266|3018|14100|78764|29744)
      sed -e 's|<table class="bbc_table"><tr><td>|[td]|g' \
          -e 's|</td></tr></table>||g'
    ;;
    94636|94020|94635)
      sed -e 's|<table class="bbc_table"><tr><td>||g' \
          -e 's|</td></tr></table>||g'
    ;;
    13999)
      sed -e 's|\[table\]\[tr\]||' \
          -e 's|<table class=\"bbc_table\"><tr><td>Claw</td></tr></table>\[/td\]\[/tr\]\[/table\]|[td]Claw|'
    ;;
    103575)
      sed -e 's|https:// <a href="http://www.youtube" class="bbc_link" target="_blank" rel="noopener noreferrer">www.youtube</a>. com/watch?v=\([^<]*\)<br />|<a href="https://www.youtube.com/watch?v?=\1" class="bbc_link" target="_blank" rel="noopener noreferrer">https://www.youtube.com/watch?v?=\1</a><br />|g' \
          -e 's|This forum screw the links up to Youtube, so need to remove empty space for .com and www<br />||'
    ;;
    42291)
      sed -e 's|<a href="http://wap52\[/url" class="bbc_link" target="_blank" rel="noopener noreferrer">||'
    ;;
    30074)
      sed -e 's|<span class="bbc_u">||' \
          -e 's|</span>||'
    ;;
    57499)
      # Strips the three nested text-shadow spans (red, pink, purple)
      # around the plain-text body, leaving the outer bbc_size span
      # intact. Only the 3 closing </span> tags belonging to the
      # stripped spans are removed (one per chained command below); a
      # blanket "s|</span>||g" would also delete the outer bbc_size
      # span's own closing tag, leaving it unbalanced and unstripped by
      # the later warcraft2_online_strip_bbc_size pass.
      sed -e 's|<span style="text-shadow: [a-z]* 1px 1px 1px">||g' \
          -e 's|</span>||' \
          -e 's|</span>||' \
          -e 's|</span>||'
    ;;
    65435)
      sed -e 's|mailto:||'
    ;;
    101590)
      sed -e 's|\[url=http://Garden of War RU.pud||'
    ;;
    6185|6188)
      sed -e 's|<img src="http://\[url=\([^]]*\)\]\1\[/url\]" alt="" class="bbc_img" />|<img src="\1" />|g'
    ;;
    83099|8314|220226|49117|33626|51588)
      sed -e 's|<img src="\([^]]*\)\]\1" alt="" class="bbc_img" />|<img src="\1" />|g'
    ;;
    8133)
      sed -e 's|ready to go!<br /></span>|ready to go!</span><br />|'
    ;;
    76988)
      sed -e 's|should see that.<span class=\"bbc_u\"><br /><br /><br /></span></span>|should see that.</span><br /><br /><br />|'
    ;;
    53357|53369)
      sed -e 's|<span style="text-shadow: [a-z]* 1px 1px 1px">\([^<]*\)</span>|<i>\1</i>|g'
    ;;
    90697)
      sed -e 's|<br /><span class="bbc_u"><br />|<br /><br /><span class="bbc_u">|'
    ;;
    81263)
      sed -e 's|<br /><span class="bbc_u"><br />|<br /><br /><span class="bbc_u">|'
    ;;
    91759)
      sed -e 's|<br /><br />8.)|<br /><br />8)|'
    ;;
    90807)
      sed -e 's|<span class="bbc_u">Everyone who join TORA Tournament tomorow, the 6th June, will be automaticly add to my tournament before everyone else! <br />If we got by, they also gonna be the one choose for those by!<br />They also gonna be able to be watchers before everyone else! <br /></span><br /><strong>-No smurfs allowed<br />-AntiHack Needed</strong>|<span class="bbc_u">Everyone who join TORA Tournament tomorow, the 6th June, will be automaticly add to my tournament before everyone else! </span><br /><span class="bbc_u">If we got by, they also gonna be the one choose for those by!</span><br /><span class="bbc_u">They also gonna be able to be watchers before everyone else! </span><br /><br /><strong>-No smurfs allowed</strong><br /><strong>-AntiHack Needed</strong>|'
    ;;
    55522|55523|55524|55534|55557|55559|55893)
      sed -e 's|<img src="http://\[img\]\([^"]*\)" alt="[^"]*" class="bbc_img" />\[/img\]|<img src="\1" />|g'
    ;;
    56130)
      sed -e 's|<img src=\"http://i.imgur.com/SF264Hu.jpg/img\]<br /><br />\[img\]http://i.imgur.com/RJ4DcAe.jpg\" alt=\"\" class=\"bbc_img\" />|<img src=\"http://i.imgur.com/SF264Hu.jpg\" alt=\"\" class=\"bbc_img\" /><br /><br /><img src=\"http://i.imgur.com/RJ4DcAe.jpg\" alt=\"\" class=\"bbc_img\" />|'
    ;;
    55892)
      sed -e 's|<img src="http://\[img\]http://i.imgur.com/4BYRSrC.jpg" alt="" class="bbc_img" />\[/img\]<br /><br /><img src="http://\[img\]http://i.imgur.com/2WIRYBV.jpg" alt="" class="bbc_img" />\[/img\]|<img src="http://i.imgur.com/4BYRSrC.jpg" alt="" class="bbc_img" /><br /><br /><img src="http://i.imgur.com/2WIRYBV.jpg" alt="" class="bbc_img" />|'
    ;;
    56000|57729)
      sed -e 's|<img src="http://\[img\]http://i.imgur.com/98RSQ1J.jpg" alt="" class="bbc_img" />\[/img\]|<img src="http://i.imgur.com/98RSQ1J.jpg" alt="" class="bbc_img" />|'
    ;;
    82507|82508|82509|82510|82511)
      sed -e 's|<img src="http://\[url=https://www.noelshack.com/2019-33-5-1565933950-correct-version-for-polish.png\]https://www.noelshack.com/2019-33-5-1565933950-correct-version-for-polish.png\[/url\]" alt="" class="bbc_img" />|<img src="https://www.noelshack.com/2019-33-5-1565933950-correct-version-for-polish.png" alt="" class="bbc_img" />|g'
    ;;
    43126)
      sed -e 's|<img src="http://i65.tinypic.com/2eb4i6u.jpg\]" alt="" class="bbc_img" />|<img src="http://i65.tinypic.com/2eb4i6u.jpg" alt="" class="bbc_img" />|'
    ;;
    37285)
      sed -e 's|<img src="http://i68.tinypic.com/28but1k.jpg\]http://i68.tinypic.com/28but1k.jpg" alt="" class="bbc_img" />|<img src="http://i68.tinypic.com/28but1k.jpg" alt="" class="bbc_img" />|'
    ;;
    97011|96218|96229)
      # SMF inserts a space in "8)" to suppress the smiley, breaking
      # the otherwise contiguous "1) … 16)" plain-text numbering and
      # causing pandoc's --to=plain renderer to renumber every list
      # item after the gap. Restore "8)" so the sequence stays intact,
      # then normalize the "N)" markers to "N." so pandoc emits a
      # standard ordered-list style in the markdown.
      sed -e 's|>8 ) |>8) |' \
        | sed -E 's|>([0-9]+)\) |>\1. |g'
    ;;
    74589)
      # The original post's numbered list skips the closing paren on
      # item 8 ("8 Change PIN" instead of "8) Change PIN"), so pandoc's
      # ordered-list reader treats it as a lazy continuation of item 7
      # and renumbers every following item starting from 8 instead of
      # 9. Restore the missing "8)" marker so the sequence stays intact.
      sed -e 's|8 Change PIN|8) Change PIN|'
    ;;
    66831)
      sed -e 's|Python UDP hole punch client -- this can be compiled to EXE and started with War2Combat:<br />|Python UDP hole punch client -- this can be compiled to EXE and started with War2Combat:|' \
          -e 's|<span style="font-size: 18pt;" class="bbc_size"><span class="bbc_u"><strong>\([^<]*\)</strong></span></span><br />|<h3>\1</h3><br />|g' \
          -e 's|<span style="font-size: 18pt;" class="bbc_size"><span class="bbc_u">\([^<]*\)</span></span>|<h2>\1</h2>|g'
    ;;
    42728)
      sed -e 's|<span style="font-size: 12pt;" class="bbc_size"><em>&nbsp; &nbsp; &nbsp; The return of&nbsp; </em></span><span style="font-size: 24pt;" class="bbc_size"><strong><span style="font-family: comic sans ms;" class="bbc_font"><em> <span style="color: green;" class="bbc_color"><span style="text-shadow: blue 1px 1px 1px">The Gigantic Gob</span></span></em></span></strong></span>&nbsp; &nbsp; ( queue Scooby-Doo scary music now )<br /><br /><br /><br /><marquee><span style="font-size: 12pt;" class="bbc_size"><span style="color: red;" class="bbc_color"><strong>WARNING:</strong></span> Great big nerdy post ahead... continue at you own peril...</span></marquee>|<h1>The return of The Gigantic Gob</h1><br />( queue Scooby-Doo scary music now )<br /><strong>WARNING:</strong> Great big nerdy post ahead... continue at you own peril...|'
    ;;
    13929)
      sed -e 's|<span style="text-shadow: [^"]*">\([^<]*\)</span>|\1|g' \
          -e 's|</*strong>||g' \
          -e 's|<span class="bbc_u">If you would like to create your own map. Follow these steps.</span>|<strong>If you would like to create your own map. Follow these steps.</strong>|' \
          -e 's|<span class="bbc_u">How do i get the CPU to play for me?</span>|<strong>How do i get the CPU to play for me?</strong>|' \
          -e 's|<span class="bbc_u">Tips on the CPU game play / AI</span>|<strong>Tips on the CPU game play / AI</strong>|' \
          -e 's|<strong>not active!</strong>|not active!|'
    ;;
    51205)
      sed -e 's|+ some other cool covers on YT too|plus some other cool covers on YT too|'
    ;;
    11490)
      sed -e 's|\([^@]*\)@\([^\.]*\).com|<a href="mailto:\1@\2.com">\1@\2.com</a>|g'
    ;;
    103170|103173)
      sed -e 's|</*sub>||g'
    ;;
    103146|103147|107369)
      sed -e 's|\[<span style=\"color: red;\" *class=\"bbc_color\"><sup>√</sup></span>\]|[x]|g' \
          -e 's|\[<span style=\"color: blue;\" class=\"bbc_color\"><sup>√</sup></span>\]|[v]|g'
    ;;
    47934)
      sed -e 's|https://en.wikipedia.org/wiki/Warcraft II:Battle.net Edition|https://en.wikipedia.org/wiki/Warcraft_II:_Battle.net_Edition|g'
    ;;
    37934)
      # Turn the quote into a code block
      python3 -c '
import re, sys
text = sys.stdin.read()
def conv(m):
    body = re.sub(r"<br[ \t]*/?>", "\n", m.group(1))
    return "<pre><code>__FORUM_FENCE_OPEN__\n" + body + "\n__FORUM_FENCE_CLOSE__</code></pre>"
text = re.sub(r"<blockquote class=\"bbc_standard_quote\">(.*?)</blockquote>", conv, text, flags=re.DOTALL)
sys.stdout.write(text)
'
    ;;
    *)  cat ;;
  esac
}

# Pipeline filter applied after pandoc on each post's markdown.
# Promotes sentinel-wrapped indented code blocks emitted by per-post
# overrides into triple-backtick fenced blocks (see
# warcraft2_online_finalize_sentinel_fences), rewrites GFM autolinks
# (<URL>) to explicit [URL](URL) form, and GFM email autolinks
# (<user@host>, emitted by pandoc whenever a bbc_email link's text
# equals its own address, e.g. <a href="mailto:x" class="bbc_email">x</a>)
# to explicit [user@host](mailto:user@host) form, so the validator's
# "no raw HTML tags" check does not flag either. Ensures bare "---"
# dividers render as horizontal rules instead of setext H2 underlines
# (see warcraft2_online_separate_dash_rules). Finally escapes a handful
# of author-written "+"/"-" line-leading characters that would otherwise
# be misread as Markdown list markers (see
# warcraft2_online_escape_literal_list_markers). This last step must run
# after pandoc: if the "\" escape were inserted earlier, in the raw HTML
# (e.g. in warcraft2_online_pre_markdown_fixes), pandoc's GFM writer
# would itself escape that backslash, doubling it to "\\+"/"\\-" and
# breaking the round-trip through the validator's `pandoc --to=plain`
# re-render.
warcraft2_online_post_markdown_fixes() {
  local post_id="$1"
  warcraft2_online_finalize_sentinel_fences \
    | sed -E 's#<((https?|ftp)://[^>[:space:]]+)>#[\1](\1)#g' \
    | sed -E 's#<([^<>[:space:]]+@[^<>[:space:]]+)>#[\1](mailto:\1)#g' \
    | warcraft2_online_separate_dash_rules \
    | warcraft2_online_separate_adjacent_lists \
    | warcraft2_online_fix_ordered_list_numbering "$post_id" \
    | warcraft2_online_escape_literal_list_markers "$post_id"
}

# A handful of posts contain a literal "+" or "-" character at the very
# start of a line that the author wrote as plain punctuation — a
# free-hand "pros and cons" marker, or a continuation line introduced
# with "+" ("also"/"additionally") — not as a Markdown list. Because the
# character sits at the start of a line, pandoc's GFM writer already
# emits it unescaped, and any later CommonMark reader (including this
# project's own validator, which re-renders the saved Markdown with
# `pandoc --to=plain`) treats it as a genuine bullet-list marker,
# silently renumbering/rewriting it to "-" and losing the literal
# character the author actually wrote. Escaping the marker as "\+"/"\-"
# makes it round-trip as the literal character instead. This must run
# after pandoc (see warcraft2_online_post_markdown_fixes above), so it
# cannot be folded into warcraft2_online_pre_markdown_fixes.
#
# Each arm below matches only the specific line(s) known to need this
# for that post, so no other "+"/"-" usage in the same post (e.g. mid-
# line, or genuine list items) is affected.
warcraft2_online_escape_literal_list_markers() {
  local post_id="$1"
  case "$post_id" in
    47524)
      # A lone "+" on its own line (not followed by any text, other
      # than pandoc's trailing hard-break spaces).
      sed -E 's/^\+[ \t]*$/\\+/'
    ;;
    17917|73891|1170)
      # A "+ ..." continuation line ("also"/"additionally"), not a list.
      sed -E 's/^\+ /\\+ /'
    ;;
    54649)
      # A free-hand "pros and cons" list using "+" and "-" markers.
      sed -E -e 's/^\+ /\\+ /' -e 's/^- /\\- /'
    ;;
    54650)
      # Same "pros and cons" text as 54649, quoted one level deep here.
      sed -E -e 's/^> \+ /> \\+ /' -e 's/^> - /> \\- /'
    ;;
    *)
      cat
    ;;
  esac
}

# When the markdown contains two adjacent bullet-list-like blocks
# (paragraphs starting with "+", "-" or "*") separated by a single blank
# line, pandoc's GFM reader treats them as a single continuous list.
# Insert an HTML comment between them to force pandoc to treat them as
# separate lists. (Ordered-list markers, "1."/"1)", are handled more
# generally by warcraft2_online_fix_ordered_list_numbering below, which
# also covers cases this simple adjacency check cannot, such as markers
# not separated by any blank line at all.)
# The separating "blank" line is matched with [ \t]* rather than requiring
# it to be perfectly empty, since pandoc frequently emits it with a
# trailing two-space hard-break marker ("  ") instead of truly empty.
warcraft2_online_separate_adjacent_lists() {
  python3 -c '
import re, sys
text = sys.stdin.read()
pattern = re.compile(
    r"^([+\-*] .*\n)[ \t]*\n([+\-*] )",
    re.MULTILINE
)
# Insert <!-- --> in the blank line.
print(pattern.sub(r"\1\n<!-- -->\n\n\2", text), end="")
'
}

# Forum posts frequently contain plain-text lines that begin with
# "N." or "N)" but are not semantically an ordered list at all (numbered
# rules, tournament-bracket "N. Player vs. M. Player" pairings, ranked
# standings with tied/omitted numbers, etc). Because pandoc's HTML reader
# treats a run of such lines (joined only by <br />, with no real HTML
# list markup) as a single plain-text paragraph, its GFM *writer* emits
# them verbatim, unescaped, at the start of a line. Any later markdown
# parser (including this project's own validator, which re-renders the
# saved markdown with `pandoc --to=plain`) then reads that verbatim text
# as a *real* ordered list, and — per CommonMark — renumbers every item
# consecutively from the first item's number, discarding whatever digits
# the original text actually used for the rest.
#
# This function walks the markdown line by line, tracking the running
# "next expected number" for whatever ordered-list run is currently open,
# and inserts a paragraph break (blank line + `<!-- -->` + blank line)
# immediately before any line whose literal number does not match that
# expectation. Splitting there forces pandoc's *reader* to start a brand
# new list at that line, so the new list's start number is taken from
# the literal (correct) digits instead of being auto-incremented.
#
# A marker requires a real ASCII space/tab right after the "."/")" —
# matching what pandoc itself requires to recognize a new list item —
# so a line like "3.[Diablo II] ..." (no space) or "3)\xa0click ..."
# (a `&nbsp;` instead of a space, since SMF commonly pads a lone digit
# marker with `&nbsp;` to stop it being read as a smiley) is *not*
# treated as a marker here either, matching pandoc swallowing it as a
# lazy continuation of the previous item instead of a new one.
#
# A list run is considered still "open" across such a non-marker line
# only when that line immediately follows (no blank line) the previous
# marker line — mirroring CommonMark's "lazy continuation" rule, under
# which the line is swallowed into the previous item without
# contributing a new item, silently shifting every following item's
# number. The next *real* marker after it is then compared against the
# number the previous real item left behind, so the shift is detected
# and a break is inserted right there — even though no blank line
# separated them in the source. A non-marker line that instead follows
# a real blank line ends the list normally (as it would in any
# correctly-formed document), so tracking resets there and no separator
# is inserted.
#
# A handful of posts number their items in a way that was never meant
# to be a simple ascending sequence in the first place (a descending
# countdown, a joke ranking with a huge deliberate gap, or a changelog
# where the author themselves typed two adjacent numbers out of order).
# The generic "number doesn't match expectation" rule above would still
# "fix" these by forcing every mismatched item into its own one-item
# list, which is technically consistent with the literal source digits
# but is not the kind of conversion artifact this function targets.
# These are left untouched (skip the whole function) and fall back to
# plain pandoc auto-renumbering.
warcraft2_online_fix_ordered_list_numbering() {
  local post_id="$1"
  case "$post_id" in
    91759|108350|94603|94006)
      cat
      return
    ;;
  esac
  python3 -c '
import re, sys

text = sys.stdin.read()
lines = text.split("\n")

quote_re  = re.compile(r"^(> )*")
blank_re  = re.compile(r"^[ \t]*$")
marker_re = re.compile(r"^([0-9]+)[.)][ \t]+\S")

out = []
prev_num = None
prev_blank = True
prev_prefix = ""

for line in lines:
    qm = quote_re.match(line)
    prefix = qm.group(0)
    rest = line[qm.end():]
    is_blank = bool(blank_re.match(rest))
    m = None if is_blank else marker_re.match(rest)
    if m:
        num = int(m.group(1))
        effective_prev = prev_num if prefix == prev_prefix else None
        if effective_prev is not None and num != effective_prev + 1:
            out.append(prefix.rstrip())
            out.append(prefix + "<!-- -->")
            out.append(prefix.rstrip())
        out.append(line)
        prev_num = num
        prev_blank = False
        prev_prefix = prefix
    elif is_blank:
        out.append(line)
        prev_blank = True
    else:
        out.append(line)
        if prev_blank or prefix != prev_prefix:
            prev_num = None
        prev_blank = False
        prev_prefix = prefix

sys.stdout.write("\n".join(out))
'
}

# Per-post overrides (and warcraft2_online_rewrite_code_blocks) emit code
# bodies wrapped with __FORUM_FENCE_OPEN__ / __FORUM_FENCE_CLOSE__ marker
# lines inside a <pre><code>…</code></pre>. Pandoc's GFM writer renders
# that as a 4-space-indented code block whose first and last interior
# lines are those sentinels. When the original <pre><code> sits inside a
# <blockquote>, pandoc additionally prefixes every line with "> " (one
# pair per quote level). Detect both shapes via a backreferenced quote
# prefix capture and rewrite the region as a triple-backtick fenced
# block, preserving the quote prefix on every fence/code line so the
# fenced block stays nested inside the blockquote. Indented blocks
# without the sentinels are left alone so that legitimate 4-space-
# indented output (e.g. list continuation) is not mis-classified as code.
warcraft2_online_finalize_sentinel_fences() {
  python3 -c '
import re, sys
text = sys.stdin.read()
pattern = re.compile(
    r"^((?:> )*)    __FORUM_FENCE_OPEN__\n(.*?)\n\1    __FORUM_FENCE_CLOSE__$",
    re.DOTALL | re.MULTILINE,
)
def convert(m):
    qp = m.group(1)
    full_prefix = qp + "    "
    bare_qp = qp.rstrip()
    out_lines = []
    for line in m.group(2).split("\n"):
        if line.startswith(full_prefix):
            out_lines.append(qp + line[len(full_prefix):])
        elif line == "" or line == bare_qp or line == qp:
            out_lines.append(bare_qp)
        else:
            out_lines.append(line)
    body = "\n".join(out_lines)
    return qp + "```\n" + body + "\n" + qp + "```"
sys.stdout.write(pattern.sub(convert, text))
'
}

# When the source HTML uses a run of "-" characters as a plain-text
# divider preceded by a single <br />, pandoc emits the dashes directly
# under the previous text line. GFM then parses that as a setext H2
# heading, which both hides the dashes in rendered plain text and trips
# the validator's in-order segment check (the dashes match a later
# horizontal-rule row of "------"). Insert a blank line before any
# standalone run of three or more dashes that follows a non-blank line
# so the dashes render as a horizontal rule, matching both the behaviour
# of "---" preceded by <br /><br /> and the validator's HR detection.
#
# A standalone line of just one or two dashes triggers the same setext
# heading absorption, but inserting a blank line there merely turns it
# into an empty bullet list item, still losing the dash text. Escape the
# leading dash instead so it survives as literal text. Both checks
# tolerate a leading blockquote prefix ("> ", possibly repeated for
# nested quotes) so the fix also applies inside quoted post content.
warcraft2_online_separate_dash_rules() {
  awk '
    {
      line = $0
      match(line, /^(> )*/)
      prefix = substr(line, 1, RLENGTH)
      rest = substr(line, RLENGTH + 1)
      if (rest ~ /^-{3,}[[:space:]]*$/ && prev !~ /^[[:space:]]*$/) {
        print ""
        print line
      } else if (rest ~ /^-{1,2}[[:space:]]*$/ && prev !~ /^[[:space:]]*$/) {
        print prefix "\\-" substr(rest, 2)
      } else {
        print line
      }
      prev = line
    }
  '
}

# SMF on this site does not currently expose any polls in the scoped
# boards; the converter still emits a poll field for schema parity.
parse_poll() {
  echo "null"
}

thread_to_json() {
  html="$1"
  thread_id="$2"
  html="$(printf '%s' "$html" | warcraft2_online_normalize_text_bytes)"
  title="$(get_thread_title "$html" "$thread_id")"
  poll_json="$(parse_poll "$html")"

  posts_json="$(echo "$html" | LC_ALL=C awk '
    BEGIN { post_count = 0 }

    # ── New post boundary: <a id="msgNNN"></a> ────────────────────
    match($0, /<a id="msg([0-9]+)"><\/a>/, m) {
      if (post_id != "") flush_post()
      post_count++
      post_id    = m[1]
      post_num   = post_count
      post_url   = ""; timestamp = ""; timestamp_orig = ""
      author     = ""; author_id = ""; rank = ""; avatar_url = ""; signature = ""
      title_pfx  = ""; membergroup = ""; blurb = ""; total_posts = ""
      content    = ""
      in_content = 0; content_buf = ""; content_depth = 0
      in_modified = 0; modified_buf = ""
      edit_ts_orig = ""; edit_ts = ""; edit_author = ""
      attach_html = ""; in_attach_footer = 0; attach_depth = 0
    }

    # ── Author + author_id (poster block) ─────────────────────────
    post_id != "" && author == "" && match($0, /action=profile[?&;]u=([0-9]+)" title="View the profile of ([^"]+)">/, m) {
      author_id = m[1]
      author    = m[2]
    }

    # ── Custom title: <li class="title">"The Architect"</li> ──────
    post_id != "" && title_pfx == "" && match($0, /<li class="title">([^<]+)</, m) {
      title_pfx = m[1]
    }

    # ── Membergroup: <li class="membergroup">Global Moderator</li> ─
    post_id != "" && membergroup == "" && match($0, /<li class="membergroup">([^<]+)</, m) {
      membergroup = m[1]
    }

    # ── Postgroup (rank): <li class="postgroup">Death Knight</li> ─
    post_id != "" && rank == "" && match($0, /<li class="postgroup">([^<]+)</, m) {
      rank = m[1]
    }

    # ── Avatar: <img class="avatar" src="..." /> ──────────────────
    post_id != "" && avatar_url == "" && match($0, /<img class="avatar" src="([^"]+)"/, m) {
      avatar_url = m[1]
    }

    # ── Postcount: <li class="postcount">Posts: 5384</li> ─────────
    post_id != "" && total_posts == "" && match($0, /<li class="postcount">[^0-9<]*([0-9]+)/, m) {
      total_posts = m[1]
    }

    # ── Blurb: <li class="blurb">retired, be in music section</li> ─
    post_id != "" && blurb == "" && match($0, /<li class="blurb">([^<]+)</, m) {
      blurb = m[1]
    }

    # ── Subject anchor → post URL (h5 id="subject_NNN") ───────────
    post_id != "" && post_url == "" && match($0, /<a href="([^"]+)" rel="nofollow">/, m) {
      post_url = m[1]
    }

    # ── Timestamp: <strong>[Reply #N ]on:</strong> TS &#187; ──────
    post_id != "" && timestamp_orig == "" && match($0, /<strong>[^<]*on:<\/strong>[[:space:]]*([^<]+) &#187;/, m) {
      timestamp_orig = m[1]
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", timestamp_orig)
      timestamp = parse_smf_timestamp(timestamp_orig)
    }

    # ── Content: <div class="inner" id="msg_NNN">CONTENT</div> ────
    # Almost every SMF post has its body on a single physical line. A
    # handful of posts (e.g. 45695) carry a literal newline inside the
    # body between two block children, and a few others (e.g. 13450,
    # 35693, 40526) contain a <div> inside the body whose matching
    # </div> is *not* on this same physical line even though later
    # </div> tags (closing unrelated, already-balanced nested divs) do
    # appear on it. A naive greedy single-line regex match
    # (`<div ...id="msg_NNN">(.*)</div>`) would silently match up to
    # the *last* </div> on the line regardless of whether the capture
    # is actually balanced, truncating the post body right before its
    # real closing tag (which lives on a later physical line). Always
    # track <div>/</div> depth instead, only closing out the capture
    # once depth returns to 0, falling back to multi-line accumulation
    # (same shape as the in_attach_footer loop above) when the body
    # is not fully closed on the starting line.
    post_id != "" && content == "" && !in_content && index($0, "<div class=\"inner\" id=\"msg_" post_id "\">") {
      in_content = 1
      line = $0
      sub(/^.*<div class="inner" id="msg_[0-9]+">/, "", line)
      tmp = line; opens  = gsub(/<div[[:space:]>]/, "&", tmp)
      tmp = line; closes = gsub(/<\/div>/,          "&", tmp)
      content_depth = 1 + opens - closes
      if (content_depth <= 0) {
        sub(/<\/div>[^<]*$/, "", line)
        content = line
        in_content = 0
      } else {
        content_buf = line
        next
      }
    }
    in_content {
      tmp = $0; opens  = gsub(/<div[[:space:]>]/, "&", tmp)
      tmp = $0; closes = gsub(/<\/div>/,          "&", tmp)
      content_depth += opens - closes
      if (content_depth <= 0) {
        line = $0
        sub(/<\/div>[^<]*$/, "", line)
        content_buf = content_buf "\n" line
        content = content_buf
        in_content = 0; content_buf = ""
      } else {
        content_buf = content_buf "\n" $0
      }
    }

    # ── Edit notice: <div class="smalltext modified" id="modified_NNN"> ─
    post_id != "" && index($0, "<div class=\"smalltext modified\" id=\"modified_" post_id "\">") {
      in_modified = 1; modified_buf = ""
      sub(/^.*<div class="smalltext modified" id="modified_[0-9]+">/, "", $0)
    }
    in_modified {
      modified_buf = modified_buf $0 " "
      if (index($0, "</div>")) {
        sub(/<\/div>.*$/, "", modified_buf)
        gsub(/^[[:space:]]+|[[:space:]]+$/, "", modified_buf)
        if (modified_buf != "") {
          if (match(modified_buf, /Last Edit:<\/strong>[[:space:]]*([^<]+) <em>by<\/em>[[:space:]]*([^<]+) &#187;/, em)) {
            edit_ts_orig = em[1]
            gsub(/^[[:space:]]+|[[:space:]]+$/, "", edit_ts_orig)
            edit_ts = parse_smf_timestamp(edit_ts_orig)
            edit_author = em[2]
            gsub(/^[[:space:]]+|[[:space:]]+$/, "", edit_author)
          }
        }
        in_modified = 0; modified_buf = ""
      }
    }

    # ── Signature: <div class="signature" id="msg_NNN_signature">…</div> ─
    post_id != "" && signature == "" {
      pat = "<div class=\"signature\" id=\"msg_" post_id "_signature\">(.*)</div>"
      if (match($0, pat, m)) signature = m[1]
    }

    # ── Attachments: <div id="msg_NNN_footer" class="attachments smalltext"> ─
    # The footer block sits outside the inner content div and wraps a
    # nested <div style="overflow: auto;"> around the attachment links.
    # Track open/close <div> counts on each line so the buffer ends
    # exactly when the outer footer div closes, regardless of how many
    # inner divs SMF wraps around the attachment list.
    post_id != "" && !in_attach_footer && index($0, "<div id=\"msg_" post_id "_footer\" class=\"attachments smalltext\">") {
      in_attach_footer = 1
      attach_depth = 0
    }
    in_attach_footer {
      tmp = $0; opens  = gsub(/<div[[:space:]>]/, "&", tmp)
      tmp = $0; closes = gsub(/<\/div>/,          "&", tmp)
      attach_depth += opens - closes
      attach_html = attach_html $0 "\n"
      if (attach_depth <= 0) in_attach_footer = 0
    }

    END {
      if (post_id != "") flush_post()
    }

    function flush_post(    safe_content, safe_sig, safe_attach) {
      safe_content = content
      gsub(/\n/, "\x02", safe_content)
      safe_sig = signature
      gsub(/\n/, "\x02", safe_sig)
      safe_attach = attach_html
      gsub(/\n/, "\x02", safe_attach)
      print post_id "\x01" post_num "\x01" post_url \
            "\x01" timestamp_orig "\x01" timestamp \
            "\x01" author "\x01" author_id "\x01" rank "\x01" avatar_url "\x01" safe_sig \
            "\x01" title_pfx "\x01" membergroup "\x01" blurb "\x01" total_posts \
            "\x01" safe_content \
            "\x01" edit_ts_orig "\x01" edit_ts "\x01" edit_author \
            "\x01" safe_attach
      post_id = ""
    }

    function parse_smf_timestamp(ts,    i, months, month_num, m, mon, day, year, hour, min, sec, ampm) {
      split("January February March April May June July August September October November December", months, " ")
      for (i = 1; i <= 12; i++) month_num[months[i]] = i
      if (!match(ts, /([A-Za-z]+) ([0-9]+), ([0-9]+), ([0-9]+):([0-9]+):([0-9]+) ([AP])M/, m))
        return ""
      mon  = month_num[m[1]]
      day  = m[2] + 0
      year = m[3] + 0
      hour = m[4] + 0
      min  = m[5] + 0
      sec  = m[6] + 0
      ampm = m[7]
      if (ampm == "A" && hour == 12) hour = 0
      if (ampm == "P" && hour != 12) hour += 12
      return sprintf("%04d-%02d-%02dT%02d:%02d:%02d", year, mon, day, hour, min, sec)
    }
  ' | while IFS=$'\x01' read -r post_id post_num post_url timestamp_orig timestamp author author_id rank avatar_url signature title_pfx membergroup blurb total_posts content edit_ts_orig edit_ts edit_author attach_html; do
        content="$(printf '%s' "$content" | tr '\002' '\n')"
        signature="$(printf '%s' "$signature" | tr '\002' '\n')"
        attach_html="$(printf '%s' "$attach_html" | tr '\002' '\n')"
        avatar_url="$(warcraft2_online_normalize_avatar_url "$avatar_url" "$author_id" "$post_id")"

        # Each attachment in the SMF footer block is rendered as
        #   <a href="URL"><img …/>&nbsp;FILENAME</a>
        #   (SIZE - downloaded HITS times.)<br />
        # Pair the two lines up by reading the link first and emitting
        # a row once the matching size/hits line is seen.
        attachments_json="$(printf '%s' "$attach_html" | LC_ALL=C awk '
          match($0, /<a href="([^"]+)">[^<]*<img[^>]*\/>([^<]+)<\/a>/, m) {
            url = m[1]
            fname = m[2]
            sub(/^([[:space:]]|&nbsp;)+/, "", fname)
            sub(/[[:space:]]+$/,          "", fname)
          }
          match($0, /\(([^-]+) - downloaded ([0-9]+) times\.\)/, m) {
            if (url != "") {
              size = m[1]; gsub(/^[[:space:]]+|[[:space:]]+$/, "", size)
              hits = m[2]
              print fname "\x01" url "\x01" hits "\x01" size
              url = ""; fname = ""
            }
          }
        ' | while IFS=$'\x01' read -r fname furl fhits fsize; do
            filename_disk="$(asset_post_local_filename "$post_id" attachment "$furl" "$fname")"
            jq -n --arg fn "$fname" --arg fd "$filename_disk" --arg u "$furl" --arg h "$fhits" --arg s "$fsize" \
              '{"filename_orig": $fn, "filename_disk": $fd, "url": $u, "hits": ($h | tonumber), "size": $s}'
          done | jq -s '.')"

        markdown="$(printf '%s' "$content" \
          | warcraft2_online_pre_markdown_fixes "$post_id" \
          | warcraft2_online_rewrite_youtube_embeds \
          | warcraft2_online_rewrite_tweet_embeds \
          | warcraft2_online_rewrite_iframes \
          | warcraft2_online_fix_parenthetical_links \
          | warcraft2_online_collapse_aeva \
          | warcraft2_online_separate_exclamation_links \
          | warcraft2_online_strip_quote_chrome \
          | warcraft2_online_rewrite_code_blocks \
          | warcraft2_online_unwrap_spoilers \
          | warcraft2_online_strip_align_divs \
          | warcraft2_online_strip_meaction_divs \
          | warcraft2_online_normalize_text_shadows "$post_id" \
          | warcraft2_online_strip_unsupported_attrs \
          | warcraft2_online_strip_bbc_size \
          | warcraft2_online_strip_bbc_color \
          | warcraft2_online_strip_bbc_font \
          | warcraft2_online_canonicalize_inline_tags \
          | MARKUP_CONTEXT="post $post_id" normalize_underline_to_bold_italic \
          | pandoc_convert html gfm \
          | warcraft2_online_post_markdown_fixes "$post_id")"

        content_media_json="$(printf '%s' "$markdown" | extract_content_media_json)"

        # Use temp files for large fields to avoid ARG_MAX limits
        _cf="$(mktemp)" _mf="$(mktemp)"
        printf '%s' "$content"  > "$_cf"
        printf '%s' "$markdown" > "$_mf"

        jq -n \
          --arg pid            "$post_id"         \
          --arg pnum           "$post_num"        \
          --arg purl           "$post_url"        \
          --arg timestamp_orig "$timestamp_orig"  \
          --arg timestamp      "$timestamp"       \
          --arg author         "$author"          \
          --arg author_id      "$author_id"       \
          --arg rank           "$rank"            \
          --arg avatar_url     "$avatar_url"      \
          --arg signature      "$signature"       \
          --arg title_pfx      "$title_pfx"       \
          --arg membergroup    "$membergroup"     \
          --arg blurb          "$blurb"           \
          --arg total_posts    "$total_posts"     \
          --rawfile content    "$_cf"             \
          --rawfile markdown   "$_mf"             \
          --arg edit_ts_orig   "$edit_ts_orig"    \
          --arg edit_ts        "$edit_ts"         \
          --arg edit_author    "$edit_author"     \
          --argjson content_media "$content_media_json" \
          --argjson attachments "$attachments_json" \
          '{post: {id:$pid, num:$pnum, url:$purl},
            timestamp: {orig:$timestamp_orig, iso8601:$timestamp},
            author: {name:$author, profile_id:$author_id, rank:$rank, avatar_url:$avatar_url,
                     title:$title_pfx, membergroup:$membergroup, blurb:$blurb,
                     total_posts:$total_posts, signature:$signature},
            content: {orig:$content, markdown:$markdown, images:$content_media.images, links:$content_media.links,
              edited: (if $edit_author != "" then {timestamp: {orig: $edit_ts_orig, iso8601: $edit_ts}, editor: $edit_author} else null end),
              attachments: $attachments}}'

        rm -f "$_cf" "$_mf"
      done \
    | jq -s '.')"

  jq -n \
    --arg    tid   "$thread_id" \
    --arg    title "$title"     \
    --argjson poll "$poll_json" \
    '{thread_id:$tid, title:$title, poll:$poll, posts: input}' <<< "$posts_json"
}
