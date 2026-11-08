# JSON conversion for the BroodWarAI.com IP.Board forums.
#
# Layout on disk after wayback_place_topics has run:
#   $OUTPUT_DIR/<board_id> - <board_name>/<id> - <title>/<page>/<ts>.html
# Each <page> directory holds one or more snapshots of the same IPB
# topic page (20 posts max per page by default). For each page we pick
# the lexically-latest snapshot and parse its posts; posts from every
# page are concatenated into a single page.json at the topic root in
# the order they appear in the topic.
#
# Output:
#   $OUTPUT_DIR/<board_id> - <board_name>/<id> - <title>/page.json
# The per-post markdown is produced by a shell pipeline invoked from
# inside topic_to_json (same pattern as converters/stals.sh): each post
# body is piped through broodwarai_pre_markdown_fixes,
# broodwarai_canonicalize_inline_tags, normalize_underline_to_bold_italic
# (lib/markup.sh), pandoc, and broodwarai_post_markdown_fixes.

# Per-post Markdown fixups applied before the rest of the pipeline. Add
# a case arm here only for posts that need treatment beyond what the
# generic canonicalize/normalize stages can do. The default arm is a
# no-op pass-through.
broodwarai_pre_markdown_fixes() {
  local post_id="$1"
  case "$post_id" in
    8233|8922|10244)
      # Pandoc's gfm writer drops a punctuation character that directly
      # follows a backslash, so the closing quote in text such as
      # "unit\" would be lost. An empty span keeps the two apart; it
      # leaves no trace in the markdown.
      sed -e 's|&#092;&quot;|\&#092;<span></span>\&quot;|g'
    ;;
    6503)
      # Pandoc emits "<<...>>" as "\<\<...\>\>", which reads as a stray
      # HTML tag. Use square brackets instead.
      sed -e 's|&lt;&lt;UPDATED for 1.16.1 now&gt;&gt;|[[UPDATED for 1.16.1 now]]|'
    ;;
    *)  cat ;;
  esac
}

# Rewrites IPB's classic YouTube embed scaffolding
#   <object width="W" height="H">
#     <param name="movie" value="http://www.youtube.com/v/ID"></param>
#     <embed src="http://www.youtube.com/v/ID" type="application/x-shockwave-flash"
#            width="W" height="H"></embed>
#   </object>
# to a plain <a href="https://www.youtube.com/watch?v=ID">YouTube</a> so
# pandoc emits a normal markdown link rather than dropping the embed.
broodwarai_rewrite_youtube_embeds() {
  LC_ALL=C perl -0pe '
    s{<object\b[^>]*>\s*(?:<param\b[^>]*></param>\s*)*<embed\b[^>]*\bsrc="https?://(?:www\.)?youtube\.com/v/([A-Za-z0-9_-]+)"[^>]*></embed>\s*</object>}{<a href="https://www.youtube.com/watch?v=$1">YouTube</a>}gs;
  '
}

# Rewrites the mangled "(IMG:<a href='URL' target='_blank'>URL</a>)"
# shape that IPB renders inline-image and smiley BBCode as when the
# user is not logged in (the anti-leech / guest view). The href carries
# the original image URL; collapsing the whole parenthesised wrapper to
# a real <img> tag lets pandoc emit a normal "![alt](URL)" link in the
# resulting markdown (and the validator's segment-order check no longer
# has to look for "(IMG:" prefix text that the converter has already
# normalised away). The alt text is the URL's basename without its file
# extension, which yields "smile" for emoticons and matches the example
# requested in the issue.
broodwarai_rewrite_image_anchors() {
  python3 -c '
import html, os, re, sys, urllib.parse
text = sys.stdin.read()

PAT = re.compile(
    r"\(\s*IMG\s*:\s*<a\b[^>]*\bhref=[\x22\x27](?P<href>[^\x22\x27]+)[\x22\x27]"
    r"[^>]*>[^<]*</a>\s*\)",
    re.IGNORECASE | re.DOTALL,
)

def repl(m):
    href = m.group("href")
    base = os.path.basename(urllib.parse.urlparse(html.unescape(href)).path)
    stem = os.path.splitext(base)[0] or base or "image"
    return f"<img src=\"{href}\" alt=\"{stem}\" />"

sys.stdout.write(PAT.sub(repl, text))
'
}

# Promotes IPB code blocks into sentinel-fenced <pre><code> markers that
# broodwarai_finalize_sentinel_fences later rewrites into triple-backtick
# fenced blocks. Two variants are handled:
#   * IPB 2.x classic — <div class='codetop'>CODE</div><div class='codemain'
#       [style='…']><!--ec1-->BODY<!--c2--></div><!--ec2-->
#     The <!--ec1--> and <!--c2--> markers may be absent (some captures
#     drop them) so the matcher takes the entire div body via balanced
#     <div> depth tracking.
#   * IPB 3.x modern — <pre class='prettyprint'>BODY</pre>
# In both cases the body's <br /> tags are rewritten to newlines and
# &nbsp; runs are collapsed to spaces so the fenced block preserves the
# original line structure. Runs before broodwarai_canonicalize_inline_tags
# because the latter strips every HTML comment.
broodwarai_rewrite_code_blocks() {
  python3 -c '
import html, re, sys
text = sys.stdin.read()

DIV_OPEN  = re.compile(r"<div\b[^>]*>", re.IGNORECASE)
DIV_CLOSE = re.compile(r"</div>",       re.IGNORECASE)

def balanced_close(s, start):
    depth, i = 1, start
    while i < len(s):
        o = DIV_OPEN.search(s, i)
        c = DIV_CLOSE.search(s, i)
        if c is None:
            return -1
        if o and o.start() < c.start():
            depth += 1; i = o.end()
        else:
            depth -= 1
            if depth == 0: return c.start()
            i = c.end()
    return -1

def normalise_body(body):
    body = re.sub(r"<!--\s*ec1\s*-->", "", body)
    body = re.sub(r"<!--\s*c2\s*-->",  "", body)
    body = re.sub(r"<br\s*/?>", "\n", body, flags=re.IGNORECASE)
    body = body.replace("&nbsp;", " ")
    return html.unescape(body).strip("\n")

def fence(body):
    return ("<pre><code>__FORUM_FENCE_OPEN__\n"
            + body + "\n__FORUM_FENCE_CLOSE__</code></pre>")

CLASSIC_OPEN = re.compile(
    r"(?:<!--\s*c1\s*-->\s*)?"
    r"<div\s+class=[\x22\x27]codetop[\x22\x27][^>]*>[^<]*</div>\s*"
    r"<div\s+class=[\x22\x27]codemain[\x22\x27][^>]*>",
    re.IGNORECASE)

out, pos = [], 0
while True:
    m = CLASSIC_OPEN.search(text, pos)
    if not m:
        out.append(text[pos:]); break
    out.append(text[pos:m.start()])
    end = balanced_close(text, m.end())
    if end < 0:
        out.append(text[m.start():]); break
    body = normalise_body(text[m.end():end])
    out.append(fence(body))
    pos = end + len("</div>")
    while text[pos:pos+13] == "<!--ec2-->":
        pos += 10
text = "".join(out)

PRE = re.compile(
    r"<pre\s+class=[\x22\x27]prettyprint[\x22\x27][^>]*>(.*?)</pre>",
    re.IGNORECASE | re.DOTALL)
text = PRE.sub(lambda m: fence(normalise_body(m.group(1))), text)

sys.stdout.write(text)
'
}

# Rewrites IPB quote scaffolding into a citation paragraph plus a
# <blockquote>. Two source shapes are handled:
#   * Classic + 3.x bbc — <!--quoteo[(…)]--><div class="quotetop">QUOTE
#       [(name @ date) <a><img snapback/></a>]</div>
#       <div class="quotemain"><!--quotec-->BODY<!--QuoteEnd--></div>
#       <!--QuoteEEnd-->
#     The leading "<!--quoteo-->" and trailing "<!--QuoteEnd/EEnd-->"
#     markers may be absent; the matcher tolerates the optional forms.
#     The snapback anchor inside quotetop is dropped (it links back to
#     the original post and renders only as an icon).
#   * 3.x citation + blockquote/quote — <p class="citation"><a
#       class="snapback"><img/></a>NAME, on DATE, said:</p>
#       <div class="blockquote"><div class="quote">BODY</div></div>
#     Whichever quotetop attribution text is present is preserved as a
#     plain paragraph above the blockquote so the attribution still
#     appears in the rendered markdown.
# Both shapes are processed until no further matches remain so nested
# quotes (a quote whose body itself contains another full quote block)
# are unwrapped layer by layer; without the loop only the outermost
# quote would be converted and the inner chrome would leak through to
# the markdown.
broodwarai_convert_quotes() {
  python3 -c '
import re, sys
text = sys.stdin.read()

DIV_OPEN  = re.compile(r"<div\b[^>]*>", re.IGNORECASE)
DIV_CLOSE = re.compile(r"</div>",       re.IGNORECASE)
SNAPBACK  = re.compile(
    r"\s*<a\s[^>]*href=[\x22\x27][^\x22\x27]*findpost[^\x22\x27]*[\x22\x27][^>]*>"
    r".*?</a>",
    re.IGNORECASE | re.DOTALL)

def balanced_close(s, start):
    depth, i = 1, start
    while i < len(s):
        o = DIV_OPEN.search(s, i)
        c = DIV_CLOSE.search(s, i)
        if c is None:
            return -1
        if o and o.start() < c.start():
            depth += 1; i = o.end()
        else:
            depth -= 1
            if depth == 0: return c.start()
            i = c.end()
    return -1

CLASSIC = re.compile(
    r"(?:<!--\s*quoteo(?:\([^)]*\))?\s*-->\s*)?"
    r"<div\s+class=[\x22\x27]quotetop[\x22\x27][^>]*>(.*?)</div>\s*"
    r"<div\s+class=[\x22\x27]quotemain[\x22\x27][^>]*>",
    re.IGNORECASE | re.DOTALL)

CITATION = re.compile(
    r"<p\s+class=[\x22\x27]citation[\x22\x27][^>]*>(.*?)</p>\s*"
    r"<div\s+class=[\x22\x27]blockquote[\x22\x27][^>]*>\s*"
    r"<div\s+class=[\x22\x27]quote[\x22\x27][^>]*>",
    re.IGNORECASE | re.DOTALL)

def emit(label, body):
    label = SNAPBACK.sub("", label).strip()
    if label:
        return ("<p>" + label + "</p><blockquote>" + body + "</blockquote>")
    return "<blockquote>" + body + "</blockquote>"

def sweep(pat, text, citation):
    out, pos, changed = [], 0, False
    while True:
        m = pat.search(text, pos)
        if not m:
            out.append(text[pos:]); break
        out.append(text[pos:m.start()])
        end = balanced_close(text, m.end())
        if end < 0:
            out.append(text[m.start():]); break
        body = text[m.end():end]
        new_pos = end + len("</div>")
        if citation:
            close_outer = balanced_close(text, new_pos)
            if close_outer < 0:
                out.append(text[m.start():]); break
            new_pos = close_outer + len("</div>")
        else:
            body = re.sub(r"<!--\s*quotec\s*-->",   "", body)
            body = re.sub(r"<!--\s*QuoteEnd\s*-->", "", body)
        out.append(emit(m.group(1), body))
        pos = new_pos
        while text[pos:pos+18] == "<!--QuoteEEnd-->":
            pos += 16
        changed = True
    return "".join(out), changed

for pat in (CLASSIC, CITATION):
    while True:
        text, changed = sweep(pat, text, pat is CITATION)
        if not changed: break
sys.stdout.write(text)
'
}

# Rewrites IPB spoiler boxes into a "Spoiler:" label + blockquote, matching
# the shape used by warcraft2_online_unwrap_spoilers. Three source variants
# are handled:
#   * IPB 2.x vBulletin — <div style="margin:20px;…">
#       <div class="smallfont"><input type="button" value="Show / Hide"
#         onClick="…"></div>
#       <div class="alt2"><div style="display: none;">BODY</div></div>
#     </div>
#   * IPB 3.x bbc spoiler wrapper — <div class="bbc_spoiler_wrapper">
#       <div class="bbc_spoiler_content" style="display:none;">BODY</div>
#     </div>
#   * IPB 3.x bare bbc spoiler — <div class="bbc_spoiler">BODY</div>
# All <div> matching uses depth tracking so nested wrappers (and the inner
# display:none body) close on the correct </div>; each variant is then
# iterated until no further matches remain so nested spoilers unwrap
# layer by layer.
broodwarai_convert_spoilers() {
  python3 -c '
import re, sys
text = sys.stdin.read()

DIV_OPEN  = re.compile(r"<div\b[^>]*>", re.IGNORECASE)
DIV_CLOSE = re.compile(r"</div>",       re.IGNORECASE)

VB_OUTER = re.compile(
    r"<div\s+style=[\x22\x27][^\x22\x27]*\bmargin:20px[^\x22\x27]*[\x22\x27][^>]*>\s*"
    r"<div\s+class=[\x22\x27]smallfont[\x22\x27][^>]*>\s*"
    r"<input\b[^>]*value=[\x22\x27]Show / Hide[\x22\x27][^>]*>\s*"
    r"</div>\s*"
    r"<div\s+class=[\x22\x27]alt2[\x22\x27][^>]*>\s*"
    r"<div\s+style=[\x22\x27]display:\s*none;[\x22\x27]>",
    re.IGNORECASE)

BBC_WRAP = re.compile(
    r"<div\s+class=[\x22\x27]bbc_spoiler_wrapper[\x22\x27][^>]*>\s*"
    r"<div\s+class=[\x22\x27]bbc_spoiler_content[\x22\x27][^>]*>",
    re.IGNORECASE)

BBC_BARE = re.compile(
    r"<div\s+class=[\x22\x27]bbc_spoiler[\x22\x27][^>]*>",
    re.IGNORECASE)

def balanced_close(s, start):
    depth, i = 1, start
    while i < len(s):
        o = DIV_OPEN.search(s, i)
        c = DIV_CLOSE.search(s, i)
        if c is None: return -1
        if o and o.start() < c.start():
            depth += 1; i = o.end()
        else:
            depth -= 1
            if depth == 0: return c.start()
            i = c.end()
    return -1

def emit(body):
    return ("<p><b>Spoiler:</b></p><blockquote>" + body + "</blockquote>")

def sweep(pat, text, extra_closes):
    out, pos, changed = [], 0, False
    while True:
        m = pat.search(text, pos)
        if not m:
            out.append(text[pos:]); break
        out.append(text[pos:m.start()])
        end = balanced_close(text, m.end())
        if end < 0:
            out.append(text[m.start():]); break
        new_pos = end + len("</div>")
        for _ in range(extra_closes):
            close = text.find("</div>", new_pos)
            if close < 0: break
            new_pos = close + len("</div>")
        out.append(emit(text[m.end():end]))
        pos = new_pos
        changed = True
    return "".join(out), changed

for pat, extras in ((VB_OUTER, 2), (BBC_WRAP, 1), (BBC_BARE, 0)):
    while True:
        text, changed = sweep(pat, text, extras)
        if not changed: break
sys.stdout.write(text)
'
}

# Replaces IPB attachment chrome with a bracketed "[ATTACHMENT: name]"
# tombstone (kept inline so readers see where each attachment was
# referenced) and strips the surrounding "Attached File(s)" / Downloads-
# count / IBF.ATTACHMENT placeholder scaffolding. The structured data is
# extracted separately by extract_attachments_from_html (Python helper
# inside topic_to_json) and surfaced as content.attachments. Five source
# variants are handled:
#   * IPB 2.x classic file footer — <div><strong><span class="edit">
#       Attached File(s)</span></strong><div>(<a><img/></a>&nbsp;<a>
#       FILENAME</a> (SIZE)<span class="desc">Number of downloads: N
#       </span><br/>)+</div></div><div>&nbsp;</div>
#   * IPB 3.x file footer (rounded box) — <div id="attach_wrap" class=
#       "rounded clearfix"><h4>Attached File(s)</h4><ul>(<li class="clear">
#       <a><img/></a>&nbsp;<a>FILENAME</a> <span class="desc"><strong>
#       (SIZE)</strong></span><br/><span class="desc info">Number of
#       downloads: N</span></li>)+</ul></div>
#   * IPB 3.x inline-image attachment — <a class="resized_img" rel=
#       "lightbox[…]" href="…attach_id=N" title="FILENAME - Size: S,
#       Downloads: D"><img class="attach" …/></a>
#   * IPB 3.x inline-image attachment wrapped in a layout table —
#       <table id="ipb-attach-table-…">…<a id="ipb-attach-url-…"
#       href="…attach_id=N" title="FILENAME - Size: S, Downloads: D">
#       <img class="attach"/></a>…</table>[<script>…</script>]
#   * IPB 2.x and 3.x snapback placeholders — <!--IBF.ATTACHMENT_N-->
# The two inline-image variants are rewritten to a plain <img src=
# "ATTACH_URL" alt="FILENAME"/> so the image is extracted into
# content.images and the attachment URL is the asset URL. The file-
# footer variants emit "[ATTACHMENT: FILENAME]<br/>" tombstones in row
# order so the in-order segment-check validator can rely on the exact
# text shape.
broodwarai_strip_attachment_chrome() {
  python3 -c '
import html, re, sys
text = sys.stdin.read()

text = re.sub(r"<!--\s*IBF\.ATTACHMENT_\d+\s*-->", "", text)

# Drop the <script>…</script> blocks IPB 3.x emits after the attach
# table to wire up the lightbox handler. They carry no rendered text
# and trip the validators stray-HTML check otherwise.
text = re.sub(r"<script\b[^>]*>.*?</script>", "", text,
              flags=re.IGNORECASE | re.DOTALL)

# Rewrite both the bare and table-wrapped inline-image attachments to
# a plain <img>. The matcher tolerates the id/class attribute swap
# between the two variants (resized_img vs ipb-attach-url-…) and the
# href-shape swap between 2.x classic (act=attach&type=post&id=N) and
# 3.x modern (attach_id=N) by keying off the title attribute, which
# both share. The rewritten <img> keeps the original href verbatim
# (entities and all) so pandocs gfm output carries the same encoded
# URL the validator extracts from the raw HTML via HTMLParser.
INLINE_IMG = re.compile(
    r"<a\s[^>]*\b(?:class=[\x22\x27]resized_img[\x22\x27]|id=[\x22\x27]ipb-attach-url-[^\x22\x27]+[\x22\x27])"
    r"[^>]*\bhref=[\x22\x27](?P<href>[^\x22\x27]*"
    r"(?:act=attach[^\x22\x27]*id=\d+|attach_id=\d+)[^\x22\x27]*)[\x22\x27][^>]*"
    r"\btitle=[\x22\x27](?P<title>[^\x22\x27]*)[\x22\x27][^>]*>\s*"
    r"<img\b[^>]*\bclass=[\x22\x27]attach[\x22\x27][^>]*/?>\s*</a>",
    re.IGNORECASE | re.DOTALL)

def inline_img(m):
    href = m.group("href")
    title = m.group("title")
    name = title.split(" - Size:", 1)[0].strip() or "Attached Image"
    return f"<img src=\"{href}\" alt=\"{name}\" />"

text = INLINE_IMG.sub(inline_img, text)

# Unwrap the 3.x table-layout attachment wrapper around the rewritten
# <img>. Each table contains one image with surrounding ipb-attach-*
# div scaffolding; the table itself plus the inner divs are dropped
# and only the <img> survives.
text = re.sub(
    r"<table\b[^>]*\bid=[\x22\x27]ipb-attach-table-[^\x22\x27]+[\x22\x27][^>]*>"
    r"\s*<tr[^>]*>\s*<td[^>]*>\s*"
    r"<div\b[^>]*\bid=[\x22\x27]ipb-attach-div-[^\x22\x27]+[\x22\x27][^>]*>\s*"
    r"<div\b[^>]*\bid=[\x22\x27]ipb-attach-ct-[^\x22\x27]+[\x22\x27][^>]*></div>\s*"
    r"(?P<img><img\b[^>]*/?>)\s*"
    r"<div\b[^>]*\bid=[\x22\x27]ipb-attach-cb-[^\x22\x27]+[\x22\x27][^>]*></div>\s*"
    r"</div>\s*</td>\s*</tr>\s*</table>",
    lambda m: m.group("img"), text, flags=re.IGNORECASE | re.DOTALL)

# Classic + 3.x file-attachment rows.
ROW = re.compile(
    r"<a\s+href=[\x22\x27](?P<href>[^\x22\x27]*"
    r"(?:act=attach[^\x22\x27]*id=\d+|attach_id=\d+)[^\x22\x27]*)[\x22\x27][^>]*>"
    r"\s*<img\b[^>]*\balt=[\x22\x27]Attached File[\x22\x27][^>]*/?>\s*</a>"
    r"(?:&nbsp;|\s)*"
    r"<a\s+href=[\x22\x27](?P=href)[\x22\x27][^>]*>(?P<name>[^<]+)</a>"
    r"\s*(?:<span\s+class=[\x22\x27]desc[\x22\x27][^>]*>\s*<strong[^>]*>)?"
    r"\s*\(?\s*(?P<size>[0-9][0-9.,]*\s*[A-Za-z]*)\s*\)?\s*"
    r"(?:</strong>\s*</span>)?"
    r"(?:\s*<br\s*/?>\s*)?"
    r"(?:<span\s+class=[\x22\x27]desc(?:\s+info)?[\x22\x27][^>]*>\s*"
    r"Number of downloads:\s*\d+\s*</span>\s*(?:<br\s*/?>\s*)?)?",
    re.IGNORECASE | re.DOTALL)

def row(m):
    name = html.unescape(m.group("name")).strip()
    return f"[ATTACHMENT: {name}]<br />"

text = ROW.sub(row, text)

# 2.x classic footer heading <strong><span class="edit">Attached
# File(s)</span></strong> and 3.x rounded-box <h4>Attached File(s)</h4>
# / <strong class="bbc">Downloads:</strong>. None survive the row
# rewrite above so drop the labels entirely.
text = re.sub(
    r"<strong[^>]*>\s*<span\s+class=[\x22\x27]edit[\x22\x27][^>]*>"
    r"\s*Attached (?:File|Image)\(s\)\s*</span>\s*</strong>"
    r"(?:\s*<br\s*/?>)?", "", text, flags=re.IGNORECASE)
text = re.sub(
    r"<h4[^>]*>\s*Attached (?:File|Image)\(s\)\s*</h4>",
    "", text, flags=re.IGNORECASE)
text = re.sub(
    r"<strong\s+class=[\x22\x27]bbc[\x22\x27][^>]*>\s*Downloads:\s*</strong>"
    r"(?:\s*<br\s*/?>)?", "", text, flags=re.IGNORECASE)

# Drop the per-row <li class="clear">…</li> wrappers (3.x rounded box).
text = re.sub(r"<li\s+class=[\x22\x27]clear[\x22\x27][^>]*>", "", text,
              flags=re.IGNORECASE)
text = re.sub(r"</li>", "", text, flags=re.IGNORECASE)

# Strip the <ul>…</ul> wrapper that sits inside the 3.x attach_wrap
# div around the now-bare attachment tombstones. Pandoc drops bare
# text that sits directly inside <ul> (since its not in a <li>), so
# the tombstones would otherwise vanish from the markdown. Only the
# tags are removed; the tombstone content survives as a sibling of
# the surrounding paragraph.
text = re.sub(
    r"<ul\b[^>]*>(?P<body>(?:\s|<br\s*/?>|\[ATTACHMENT:[^\n\]]*\])*)</ul>",
    lambda m: m.group("body"), text, flags=re.IGNORECASE)
text = re.sub(r"<ul\b[^>]*>\s*</ul>", "", text, flags=re.IGNORECASE)

# Drop the now-content-free wrappers — the 3.x rounded box and the
# 2.x classic <div>…</div> / <div>&nbsp;</div> trailer.
text = re.sub(
    r"<div\b[^>]*\bid=[\x22\x27]attach_wrap[\x22\x27][^>]*>"
    r"(?:\s|<br\s*/?>)*</div>",
    "", text, flags=re.IGNORECASE)
text = re.sub(
    r"<div>\s*&nbsp;\s*</div>", "", text, flags=re.IGNORECASE)

sys.stdout.write(text)
'
}

# Strip empty paired inline tags (<b></b>, <i></i>, <u></u>, with
# optional whitespace between them). IPB's anti-spam URL filter
# injects empty <b></b> markers into authored URLs and plain text to
# defeat link recognition (e.g. "regular-exp<b></b>ressi&#111;ns"
# rather than "regular-expressions" inside an href). Stripping them
# before any later transform lets the bbc-attrs / canonicalize sweeps
# match URLs that would otherwise look like broken HTML to a regex
# that cannot cross "<" boundaries.
broodwarai_strip_empty_inline_tags() {
  LC_ALL=C perl -0pe '
    1 while s{<(b|i|u|strong|em)\b[^>]*>\s*</\1>}{}gsi;
  '
}

# Strip the IPB "edit footer" that classic 2.x appends to the bottom
# of a post body after the author edits it:
#   <br /><br /><span class='edit'>This post has been edited by
#     <b>NAME</b>: DATE</span>[ <div class='post-edit-reason'>Reason
#     for edit: REASON</div>]
# Both pieces are extracted separately into content.edited by the
# topic_to_json Python helper, so removing them from the markdown
# stream (and from the validator's HTML view of the same body) keeps
# the in-order segment check from looking for the structured edit text
# inside the prose. The leading <br /><br /> separator IPB adds is
# also dropped since it is purely chrome.
broodwarai_strip_edit_markers() {
  LC_ALL=C perl -0pe '
    s{(?:<br\s*/?>\s*){0,2}<span\s+class=[\x22\x27]edit[\x22\x27][^>]*>\s*This post has been edited by\s*<b>[^<]*</b>\s*:[^<]*</span>\s*(?:<div\s+class=[\x22\x27]post-edit-reason[\x22\x27][^>]*>.*?</div>\s*)?}{}gsi;
  '
}

# Strip attributes that GFM cannot represent from <a> and <img> tags so
# pandoc emits proper markdown links/images instead of preserving the
# raw HTML. Without this every 3.x "bbc"-classed link
#   <a href="URL" class="bbc_url" title="External link" rel="nofollow">…</a>
# and image
#   <img src="URL" class="bbc_(img|emoticon)" alt="…" />
# survives as raw HTML in the pandoc GFM output and trips the validator's
# "no raw HTML" check. Strips: class, title, rel, target on <a>; class,
# width, height on <img>. The transforms intentionally leave the href /
# src / alt attributes untouched so the resulting markdown still carries
# the URL and the visible link/alt text.
broodwarai_strip_bbc_attrs() {
  LC_ALL=C perl -0pe '
    s{(<a\b[^>]*?)\s+(?:class|title|rel|target)=(?:"[^"]*"|\x27[^\x27]*\x27)}{$1}gs while m{<a\b[^>]*?\s+(?:class|title|rel|target)=(?:"[^"]*"|\x27[^\x27]*\x27)};
    s{(<img\b[^>]*?)\s+(?:class|width|height)=(?:"[^"]*"|\x27[^\x27]*\x27)}{$1}gs while m{<img\b[^>]*?\s+(?:class|width|height)=(?:"[^"]*"|\x27[^\x27]*\x27)};
  '
}

# Unwrap layout-only <div> wrappers that GFM cannot represent, keeping
# the inner content but discarding the wrapper itself. Without this,
# pandoc leaves the raw <div> as inline HTML in the markdown output.
# Currently handles:
#   <div class="bbc_center">       (3.x bbc center alignment wrapper)
#   <div class="post-edit-reason"> (3.x edit-reason chrome)
#   <div id="attach_wrap" …>       (3.x attachment-block wrapper that
#                                   survived broodwarai_strip_attachment_
#                                   chrome when its body was non-empty)
#   <div align="…">                (legacy align attribute on a bare div)
# Uses depth-aware <div> tracking so wrappers that contain other <div>
# nesting also unwrap correctly. Iterates until no further matches
# remain so nested wrappers (e.g. a bbc_center inside a post-edit-reason)
# unwrap layer by layer.
broodwarai_unwrap_layout_divs() {
  python3 -c '
import re, sys
text = sys.stdin.read()

DIV_OPEN  = re.compile(r"<div\b[^>]*>", re.IGNORECASE)
DIV_CLOSE = re.compile(r"</div>",       re.IGNORECASE)

LAYOUT_OPEN = re.compile(
    r"<div\b[^>]*?"
    r"(?:\bclass=[\x22\x27](?:bbc_center|post-edit-reason)[\x22\x27]"
    r"|\bid=[\x22\x27]attach_wrap[\x22\x27]"
    r"|\balign=[\x22\x27][^\x22\x27]+[\x22\x27])"
    r"[^>]*>",
    re.IGNORECASE)

# Bare <div> (no attributes at all) is purely layout markup; pandoc
# emits it as raw HTML unless we strip it. Match only the exact
# attribute-less form so semantically meaningful divs are left
# untouched.
BARE_OPEN = re.compile(r"<div>", re.IGNORECASE)

def balanced_close(s, start):
    depth, i = 1, start
    while i < len(s):
        o = DIV_OPEN.search(s, i)
        c = DIV_CLOSE.search(s, i)
        if c is None: return -1
        if o and o.start() < c.start():
            depth += 1; i = o.end()
        else:
            depth -= 1
            if depth == 0: return c.start()
            i = c.end()
    return -1

for pat in (LAYOUT_OPEN, BARE_OPEN):
    while True:
        out, pos, changed = [], 0, False
        while True:
            m = pat.search(text, pos)
            if not m:
                out.append(text[pos:]); break
            out.append(text[pos:m.start()])
            end = balanced_close(text, m.end())
            if end < 0:
                out.append(text[m.start():]); break
            out.append(text[m.end():end])
            pos = end + len("</div>")
            changed = True
        text = "".join(out)
        if not changed: break
sys.stdout.write(text)
'
}

# Canonicalize broodwarai's inline-formatting markup into the <b>/<i>/<u>
# shape expected by normalize_underline_to_bold_italic (lib/markup.sh).
# Steps, in order:
#   * strip every HTML comment. IPB 2.x's BBCode renderer emits paired
#     <!--coloro:X--><!--/coloro--> / <!--sizeo:N--><!--/sizec--> /
#     <!--quotec--><!--QuoteEnd--><!--QuoteEEnd--> / <!--ec1--><!--c2-->
#     <!--ec2--> markers around every span it generates, plus a
#     <!--cached-DATE--> snapshot header and <!--IBF.ATTACHMENT_N-->
#     placeholders. None carry post-body semantics and they would
#     otherwise leak into the in-order segment check during validation.
#   * fold <strong>/<em>/<strike> (with or without attributes) to
#     <b>/<i>/<s>.
#   * unwrap <span style="color:..">, <span style="font-size:..">,
#     <span style="line-height:..">, <span style="font-family:..">.
#     GFM has no equivalent for any of these so pandoc would otherwise
#     leave the raw <span> as inline HTML. Span rewriting uses balanced
#     span-depth tracking so each </span> resolves to its matching
#     opener even when the body nests other spans (e.g. color inside
#     font-size).
#   * unwrap modern-skin chrome spans (<span class="desc">,
#     <span class="edit">, <span class="desc info">,
#     <span class="bbc_underline">). The first three are styling-only
#     wrappers around inline text fragments left over after the
#     attachment-chrome stripper runs. bbc_underline is mapped to <u> so
#     it flows through normalize_underline_to_bold_italic.
broodwarai_canonicalize_inline_tags() {
  LC_ALL=C perl -0pe 's/<!--.*?-->//gs' \
    | sed -E '
        s#<strong\b[^>]*>#<b>#g
        s#</strong>#</b>#g
        s#<em\b[^>]*>#<i>#g
        s#</em>#</i>#g
        s#<strike\b[^>]*>#<s>#g
        s#</strike>#</s>#g
        s#<sup\b[^>]*>##g
        s#</sup>##g
        s#<sub\b[^>]*>##g
        s#</sub>##g
      ' \
    | python3 -c '
import re, sys
text = sys.stdin.read()

UNWRAP = re.compile(
    r"<span\b[^>]*\bstyle=(?P<q>[\"\x27])[^\"\x27]*\b"
    r"(?:color|font-size|line-height|font-family):\s*"
    r"[^\"\x27]*(?P=q)[^>]*>",
    re.IGNORECASE,
)
CLASS_UNWRAP = re.compile(
    r"<span\b[^>]*\bclass=[\"\x27](?:desc(?:\s+info)?|edit)[\"\x27][^>]*>",
    re.IGNORECASE,
)
U_OPEN = re.compile(
    r"<span\b[^>]*\bclass=[\"\x27]bbc_underline[\"\x27][^>]*>",
    re.IGNORECASE,
)
SPAN_OPEN  = re.compile(r"<span\b[^>]*>", re.IGNORECASE)
SPAN_CLOSE = re.compile(r"</span>",       re.IGNORECASE)

def next_tag(s, i):
    m = None
    for r in (U_OPEN, UNWRAP, CLASS_UNWRAP, SPAN_OPEN, SPAN_CLOSE):
        mm = r.search(s, i)
        if mm and (m is None or mm.start() < m[0].start()):
            m = (mm, r)
    return m

out, pos, stack = [], 0, []
while True:
    nx = next_tag(text, pos)
    if nx is None:
        out.append(text[pos:])
        break
    mm, kind = nx
    out.append(text[pos:mm.start()])
    pos = mm.end()
    if kind is SPAN_CLOSE:
        if not stack:
            out.append(mm.group(0))
            continue
        k = stack.pop()
        if k == "S":
            out.append(mm.group(0))
        elif k == "U":
            out.append("</u>")
        # UNWRAP / CLASS_UNWRAP drop the close
    elif kind is U_OPEN:
        stack.append("U")
        out.append("<u>")
    elif kind is UNWRAP or kind is CLASS_UNWRAP:
        stack.append("X")
    else:
        stack.append("S")
        out.append(mm.group(0))
sys.stdout.write("".join(out))
'
}

# Promotes the __FORUM_FENCE_OPEN__ / __FORUM_FENCE_CLOSE__ sentinel pair
# (emitted by broodwarai_rewrite_code_blocks inside <pre><code>) into a
# triple-backtick fenced block in the produced markdown. Mirrors the
# behaviour of warcraft2_online_finalize_sentinel_fences, including
# correct handling of fences nested inside a <blockquote> (where pandoc
# prefixes every line with a "> " quote marker).
broodwarai_finalize_sentinel_fences() {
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

# Pipeline filter applied after pandoc on each post markdown. Promotes
# sentinel-wrapped indented code blocks into triple-backtick fenced
# blocks, then rewrites GFM autolinks (<URL> and <email>) to explicit
# [URL](URL) / [email](mailto:email) form so they render as visible
# link text rather than as bare autolinks (matching the other adapters).
broodwarai_post_markdown_fixes() {
  local post_id="$1"
  broodwarai_finalize_sentinel_fences \
    | sed -E \
        -e 's#<(https?://[^>[:space:]]+)>#[\1](\1)#g' \
        -e 's#<([A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]+)>#[\1](mailto:\1)#g' \
    | broodwarai_post_specific_markdown_fixes "$post_id"
}

# Per-post Markdown fixups applied after pandoc, for changes that depend
# on text generated earlier in the pipeline. Rewrites that alter the
# text need a matching arm in validators/broodwarai.sh.
broodwarai_post_specific_markdown_fixes() {
  local post_id="$1"
  case "$post_id" in
    67)
      # The "Spoiler:" label comes from broodwarai_convert_spoilers, so
      # it can only be merged with the preceding line from here.
      perl -0pe 's/Click Here for more details:\n\n\*\*Spoiler:\*\*/**More details:**/'
    ;;
    *)  cat ;;
  esac
}

topic_to_json() {
  topic_dir="$1"
  python3 - "$topic_dir" <<'PY'
import sys, os, re, json, subprocess
from datetime import datetime, timezone

topic_dir = sys.argv[1].rstrip('/')
basename = os.path.basename(topic_dir)
if ' - ' in basename:
    topic_id, dir_title = basename.split(' - ', 1)
else:
    topic_id, dir_title = basename, ''

URL_FMT = "http://broodwarai.com/forums/index.php?showtopic={tid}&view=findpost&p={pid}"

# IPB renders one <table class='ipbtable'> per post, each preceded by
# an HTML comment carrying the canonical post id:
#   <!--Begin Msg Number 1601-->
# Splitting on this marker yields one slab per post (the slab before
# the first marker is the page header and is discarded).
MSG_SPLIT_RE = re.compile(r'<!--\s*Begin\s+Msg\s+Number\s+(\d+)\s*-->')

# Two IPB skins appear in the broodwarai captures:
#   * "classic" (IPB 2.x, ~2007-2009): post body is
#       <div class="postcolor" id='post-NNNN'>...</div>
#     wrapped in a <table class='ipbtable'>. Author lives in a
#     <span class="normalname">, the date in a <span class="postdetails">,
#     and the cross-page sequence number in an onclick="link_to_post(...)"
#     anchor.
#   * "modern" (IPB 3.x, 2010+): post body is
#       <div class='post entry-content'>...</div>
#     inside a <div class='post_block ...' id='post_id_NNNN'>. Author is a
#     <span class="author vcard">, date is a <abbr class="published"
#     title="ISO8601">..</abbr>, and the sequence number is a
#     <span class='post_id'><a ... title='Link to post #N'>#N</a>.
# Both share the <!--Begin Msg Number NNNN--> slab delimiter, so we just
# split on that and try each skin's extractors per slab.

# --- classic skin ---
CLASSIC_BODY_OPEN_RE = re.compile(
    r"""<div\s+class="postcolor"\s+id=['"]post-(\d+)['"]\s*>""",
    re.IGNORECASE,
)
CLASSIC_AUTHOR_RE = re.compile(
    r'<span\s+class="normalname">.*?'
    r'<a\s+href=[\'"][^\'"]*?showuser=(\d+)[\'"][^>]*>([^<]+)</a>',
    re.DOTALL | re.IGNORECASE,
)
CLASSIC_DATE_RE = re.compile(
    r'<span\s+class="postdetails">.*?'
    r'([A-Za-z]{3}\s+\d{1,2}\s+\d{4},\s+\d{1,2}:\d{2}\s+[APap][Mm])',
    re.DOTALL | re.IGNORECASE,
)
CLASSIC_POSTNUM_RE = re.compile(
    r'link_to_post\(\d+\)[^"]*"[^>]*>#(\d+)<', re.IGNORECASE)
# IPB 2.x renders the author's gender as a sidebar image in the slab
# head, with the user id encoded in the marker:
#   <img src='…/folder_profile_portal/gender_(male|female).png'
#        id='pp-entry-gender-img-<USERID>'…/>
# Anchoring on the id ensures we read the gender for the post author
# rather than a "View this user" sidebar from a different profile that
# may also be linked elsewhere in the slab head.
CLASSIC_GENDER_RE = re.compile(
    r"gender_(?P<g>[A-Za-z0-9_-]+)\.png[\x22\x27]\s+"
    r"id=[\x22\x27]pp-entry-gender-img-(?P<uid>\d+)[\x22\x27]",
    re.IGNORECASE,
)

# --- modern skin ---
MODERN_BODY_OPEN_RE = re.compile(
    r"""<div\s+class=['"]post\s+entry-content['"]\s*>""",
    re.IGNORECASE,
)
MODERN_AUTHOR_RE = re.compile(
    r'<span\s+class="author\s+vcard">\s*'
    r'<a\s+[^>]*href=[\'"][^\'"]*?showuser=(\d+)[\'"][^>]*>([^<]+)</a>',
    re.DOTALL | re.IGNORECASE,
)
MODERN_DATE_RE = re.compile(
    r'<abbr\s+class="published"\s+title="([^"]+)">([^<]+)</abbr>',
    re.IGNORECASE,
)
MODERN_POSTNUM_RE = re.compile(
    r"<span\s+class=['\"]post_id['\"][^>]*>.*?>#(\d+)<",
    re.DOTALL | re.IGNORECASE,
)

DIV_OPEN_RE  = re.compile(r'<div\b', re.IGNORECASE)
DIV_CLOSE_RE = re.compile(r'</div>', re.IGNORECASE)


def extract_div_body(slab, open_re):
    """Return (body, opener_match) for the first <div> matched by open_re,
    extending to its balanced </div>. Returns (None, None) on failure."""
    m = open_re.search(slab)
    if not m:
        return None, None
    start = m.end()
    depth = 1
    i = start
    while i < len(slab) and depth > 0:
        m_open  = DIV_OPEN_RE.search(slab, i)
        m_close = DIV_CLOSE_RE.search(slab, i)
        if not m_close:
            return None, None
        if m_open and m_open.start() < m_close.start():
            depth += 1
            i = m_open.end()
        else:
            depth -= 1
            i = m_close.end()
    return slab[start:i-6].strip(), m


def parse_classic_date(date_orig):
    try:
        return datetime.strptime(date_orig, '%b %d %Y, %I:%M %p') \
            .replace(tzinfo=timezone.utc).isoformat()
    except ValueError:
        return None


MD_IMAGE_RE    = re.compile(r'!\[(?:[^\[\]\\]|\\[\s\S]|\[(?:[^\[\]\\]|\\[\s\S])*\])*\]\(([^)\s]+)(?:\s+"[^"]*")?\)')
MD_LINK_RE     = re.compile(r'(?<!\!)\[(?:[^\[\]\\]|\\[\s\S]|\[(?:[^\[\]\\]|\\[\s\S])*\])*\]\(([^)\s]+)(?:\s+"[^"]*")?\)')
MD_AUTOLINK_RE = re.compile(r'<((?:https?|ftp)://[^>]+)>')


def extract_media_from_markdown(md):
    images = list(dict.fromkeys(MD_IMAGE_RE.findall(md)))
    links  = list(dict.fromkeys(MD_LINK_RE.findall(md)
                              + MD_AUTOLINK_RE.findall(md)))
    return images, links


# Parse the IPB attachment chrome in a raw post body and return a list of
# attachment rows in the shape used by the rest of the toolchain:
#   {filename_orig, filename_disk, url, hits, size}
# filename_disk is computed by asset_post_local_filename so the asset
# sync writes each download to the same stable, hashed name surfaced in
# the JSON (matching the convention used by staredit and warcraft2-online).
# Three source variants are captured (matching broodwarai_strip_attachment_chrome):
#   * Classic + 3.x file attachment rows (the icon-anchor / filename-anchor
#     pair, with the size in parens and the optional "Number of downloads"
#     span).
#   * 3.x inline image attachments (the resized_img anchor whose title
#     carries the filename, size and download count).
# Duplicate URLs are deduplicated (so an attachment that appears in both a
# downloads-list row and a preview thumbnail is only emitted once).
ATTACH_ROW_RE = re.compile(
    r'<a\s+href=["\']'
    r'(?P<href>[^"\']*'
    r'(?:act=attach[^"\']*id=(?P<idA>\d+)|attach_id=(?P<idB>\d+))[^"\']*)["\'][^>]*>'
    r'\s*<img\b[^>]*\balt=["\']Attached File["\'][^>]*/?>\s*</a>'
    r'(?:&nbsp;|\s)*'
    r'<a\s+href=["\'](?P=href)["\'][^>]*>(?P<name>[^<]+)</a>'
    r'\s*(?:<span\s+class=["\']desc["\'][^>]*>\s*<strong[^>]*>)?'
    r'\s*\(?\s*(?P<size>[0-9][0-9.,]*\s*[A-Za-z]*)\s*\)?\s*'
    r'(?:</strong>\s*</span>)?'
    r'(?:\s*<br\s*/?>\s*)?'
    r'(?:<span\s+class=["\']desc(?:\s+info)?["\'][^>]*>\s*'
    r'Number of downloads:\s*(?P<hits>\d+)\s*</span>)?',
    re.IGNORECASE | re.DOTALL,
)

ATTACH_IMG_RE = re.compile(
    r'<a\s[^>]*\b(?:class=["\']resized_img["\']'
    r'|id=["\']ipb-attach-url-[^"\']+["\'])'
    r'[^>]*\bhref=["\'](?P<href>[^"\']*'
    r'(?:act=attach[^"\']*id=\d+|attach_id=\d+)[^"\']*)["\'][^>]*'
    r'\btitle=["\'](?P<title>[^"\']*)["\'][^>]*>\s*'
    r'<img\b[^>]*\bclass=["\']attach["\'][^>]*/?>\s*</a>',
    re.IGNORECASE | re.DOTALL,
)

ATTACH_TITLE_META_RE = re.compile(
    r'^\s*(?P<name>.+?)\s*-\s*Size:\s*(?P<size>[^,]+?),\s*Downloads:\s*(?P<hits>\d+)\s*$'
)


# Edit footer appended by IPB 2.x at the bottom of the post body when
# the author has edited it. The optional <div class='post-edit-reason'>
# block holds the free-form reason text and may be absent (only the
# author/date span is mandatory in the source).
EDIT_MARKER_RE = re.compile(
    r"<span\s+class=['\"]edit['\"][^>]*>\s*"
    r"This post has been edited by\s*<b>(?P<editor>[^<]+)</b>"
    r"\s*:\s*(?P<date>[^<]+)</span>"
    r"(?:\s*<div\s+class=['\"]post-edit-reason['\"][^>]*>"
    r"\s*(?:Reason for edit:\s*)?(?P<reason>.*?)</div>)?",
    re.IGNORECASE | re.DOTALL,
)


def extract_edit_from_html(body):
    m = EDIT_MARKER_RE.search(body)
    if not m:
        return None
    date_orig = m.group('date').strip()
    reason = m.group('reason')
    if reason is not None:
        reason = re.sub(r'\s+', ' ', html_unescape(reason)).strip() or None
    return {
        'count':     1,
        'timestamp': {'orig': date_orig,
                      'iso8601': parse_classic_date(date_orig)},
        'editor':    html_unescape(m.group('editor')).strip(),
        'reason':    reason,
    }


def compute_filename_disk(post_id, url, filename_hint):
    res = subprocess.run(
        ['bash', '-c',
         '. ./lib/common.sh; . ./lib/assets.sh; '
         'asset_post_local_filename "$1" attachment "$2" "$3"',
         '_', post_id, url, filename_hint],
        capture_output=True, text=True,
    )
    return res.stdout.strip() if res.returncode == 0 else ''


def extract_attachments_from_html(html_body, post_id):
    seen, rows = set(), []

    def push(href, name, size, hits):
        url = html_unescape(href)
        if url in seen:
            return
        seen.add(url)
        name = name.strip()
        rows.append({
            'filename_orig': name,
            'filename_disk': compute_filename_disk(post_id, url, name),
            'url':           url,
            'hits':          (int(hits) if hits is not None else None),
            'size':          (size.strip() if size else None),
        })

    for m in ATTACH_IMG_RE.finditer(html_body):
        meta = ATTACH_TITLE_META_RE.match(m.group('title'))
        if meta:
            push(m.group('href'), meta.group('name'),
                 meta.group('size'), meta.group('hits'))
        else:
            push(m.group('href'), m.group('title').strip(),
                 None, None)

    for m in ATTACH_ROW_RE.finditer(html_body):
        push(m.group('href'), m.group('name'),
             m.group('size'), m.group('hits'))

    return rows


def html_unescape(s):
    import html as _h
    return _h.unescape(s)


def html_to_markdown(html, post_id):
    if not html.strip():
        return ''
    cmd = (
        '. ./lib/markup.sh; '
        '. ./converters/broodwarai.sh; '
        'broodwarai_pre_markdown_fixes "$POST_ID" '
        '| broodwarai_strip_edit_markers '
        '| broodwarai_strip_empty_inline_tags '
        '| broodwarai_rewrite_image_anchors '
        '| broodwarai_rewrite_youtube_embeds '
        '| broodwarai_rewrite_code_blocks '
        '| broodwarai_convert_quotes '
        '| broodwarai_convert_spoilers '
        '| broodwarai_strip_attachment_chrome '
        '| broodwarai_unwrap_layout_divs '
        '| broodwarai_strip_bbc_attrs '
        '| broodwarai_canonicalize_inline_tags '
        '| MARKUP_CONTEXT="post $POST_ID" normalize_underline_to_bold_italic '
        '| pandoc --from=html --to=gfm --wrap=none --lua-filter=./lib/pandoc_breaks.lua '
        '| broodwarai_post_markdown_fixes "$POST_ID"'
    )
    env = {**os.environ, 'POST_ID': post_id}
    res = subprocess.run(
        ['bash', '-c', cmd],
        input=html, text=True, capture_output=True, env=env,
    )
    if res.returncode != 0:
        print(f'  WARN: pandoc failed for post {post_id}: '
              f'{res.stderr.strip()}', file=sys.stderr)
        return ''
    if res.stderr.strip():
        sys.stderr.write(res.stderr)
    return res.stdout.strip()


def extract_classic_gender(head, author_id):
    if not author_id:
        return None
    for m in CLASSIC_GENDER_RE.finditer(head):
        if m.group('uid') == author_id:
            return m.group('g').lower()
    return None


def parse_slab_classic(slab, post_id):
    body, opener = extract_div_body(slab, CLASSIC_BODY_OPEN_RE)
    if body is None or opener.group(1) != post_id:
        return None
    head = slab[:opener.start()]
    author_id, author, date_orig, num_str = None, '', '', None
    am = CLASSIC_AUTHOR_RE.search(head)
    if am:
        author_id, author = am.group(1), am.group(2).strip()
    dm = CLASSIC_DATE_RE.search(head)
    if dm:
        date_orig = dm.group(1).strip()
    nm = CLASSIC_POSTNUM_RE.search(head)
    if nm:
        num_str = nm.group(1)
    gender = extract_classic_gender(head, author_id)
    return (body, author, author_id, gender,
            date_orig, parse_classic_date(date_orig), num_str)


def parse_slab_modern(slab, post_id):
    body, opener = extract_div_body(slab, MODERN_BODY_OPEN_RE)
    if body is None:
        return None
    head = slab[:opener.start()]
    author_id, author, date_orig, date_iso, num_str = None, '', '', None, None
    am = MODERN_AUTHOR_RE.search(head)
    if am:
        author_id, author = am.group(1), am.group(2).strip()
    dm = MODERN_DATE_RE.search(head)
    if dm:
        date_iso  = dm.group(1).strip()
        date_orig = dm.group(2).strip()
    nm = MODERN_POSTNUM_RE.search(head)
    if nm:
        num_str = nm.group(1)
    # The 3.x modern skin used by broodwarai does not surface a gender
    # marker in the post sidebar, so the field is left null.
    return body, author, author_id, None, date_orig, date_iso, num_str


def parse_page(html, page_no, snapshot_ts):
    parts = MSG_SPLIT_RE.split(html)
    out = []
    for i in range(1, len(parts), 2):
        post_id, slab = parts[i], parts[i+1]
        parsed = parse_slab_classic(slab, post_id) \
              or parse_slab_modern(slab, post_id)
        if parsed is None:
            continue
        body, author, author_id, gender, date_orig, date_iso, num_str = parsed
        attachments = extract_attachments_from_html(body, post_id)
        edited = extract_edit_from_html(body)
        markdown = html_to_markdown(body, post_id)
        images, links = extract_media_from_markdown(markdown)
        out.append({
            'post': {
                'id':          post_id,
                'num':         num_str,
                'page':        page_no,
                'url':         URL_FMT.format(tid=topic_id, pid=post_id),
                'snapshot_ts': snapshot_ts,
            },
            'timestamp': {'orig': date_orig, 'iso8601': date_iso},
            'author':    {'name': author, 'profile_id': author_id,
                          'gender': gender},
            'content':   {'orig': body, 'markdown': markdown,
                          'images': images, 'links': links,
                          'edited': edited,
                          'attachments': attachments},
        })
    return out


# The topic dir name went through sanitize_filepath, which is lossy ("?"
# becomes "_", and so on), so the real title has to come from the HTML.
def page_title(page_html):
    m = re.search(r'<title>\s*([^<]+?)\s*</title>', page_html, re.IGNORECASE)
    if not m:
        return None
    title = re.sub(r'\s+-\s+BroodWarAi\.com(?:\s+-\s+Page\s+\d+)?\s*$', '',
                   m.group(1), flags=re.IGNORECASE).strip()
    return html_unescape(title) or None


# Pages declare iso-8859-1, but the Wayback captures are a mix: most are
# plain UTF-8 and older ones still hold raw Windows-1252 bytes (0x92 for
# a curly apostrophe, and so on). No capture mixes the two, so decoding
# is decided per file.
def read_snapshot(path):
    try:
        with open(path, encoding='utf-8') as fh:
            return fh.read()
    except UnicodeDecodeError:
        with open(path, encoding='cp1252', errors='replace') as fh:
            return fh.read()


posts = []
title = None
title_ts = ''
for entry in sorted(os.listdir(topic_dir),
                    key=lambda s: int(s) if s.isdigit() else -1):
    p = os.path.join(topic_dir, entry)
    if not (entry.isdigit() and os.path.isdir(p)):
        continue
    snaps = sorted(s for s in os.listdir(p) if s.endswith('.html'))
    if not snaps:
        continue
    chosen = snaps[-1]
    page_html = read_snapshot(os.path.join(p, chosen))
    page_posts = parse_page(page_html, int(entry), chosen[:-5])
    posts.extend(page_posts)
    # Threads get renamed, so use the newest snapshot's title. Only trust
    # a snapshot that had posts; error pages carry a generic title.
    if page_posts and chosen > title_ts:
        new_title = page_title(page_html)
        if new_title:
            title, title_ts = new_title, chosen

json.dump({'thread_id': topic_id, 'title': title or dir_title or None, 'posts': posts},
          sys.stdout, indent=2, ensure_ascii=False)
sys.stdout.write('\n')
PY
}

# Override the lib's page.html-centric run_convert_mode for the wayback
# layout: walk every top-level "<digits> - *" board dir under
# $OUTPUT_DIR (so all of the boards a topic was placed under by
# wayback_place_topics are covered, not just the synthetic staging dir
# from BOARDS), and emit one page.json per topic dir. Topics whose
# snapshots contain no parseable posts (e.g. IPB "Board Message" error
# pages) are skipped instead of producing an empty page.json that
# would later fail validation.
run_convert_mode() {
  : "${OUTPUT_DIR:?OUTPUT_DIR is required}"
  [ -d "$OUTPUT_DIR" ] || { echo "Output dir not found: $OUTPUT_DIR" >&2; exit 1; }

  # JSON report target: convert only the topic dirs listed in the report.
  if [ -n "${TARGET_JSON:-}" ]; then
    convert_topics_from_json_target
    return
  fi

  convert_topic_dirs < <(
    for board_dir in "$OUTPUT_DIR"/*/; do
      [ -d "$board_dir" ] || continue
      bname="$(basename "$board_dir")"
      case "$bname" in
        [0-9]*\ -\ *) ;;
        *) continue ;;
      esac

      for topic_dir in "$board_dir"*/; do
        [ -d "$topic_dir" ] || continue
        name="$(basename "$topic_dir")"
        tid="${name%% - *}"
        case "$tid" in
          ""|*[!0-9]*) continue ;;
        esac

        printf '%s\0' "$topic_dir"
      done
    done
  )
}
