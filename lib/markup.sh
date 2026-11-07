# Generic inline-formatting helpers shared by forum converters.
#
# normalize_underline_to_bold_italic
#   Reads canonical HTML on stdin (plain <b>, <i>, <u> tags with no
#   attributes) and rewrites every <u>...</u> span according to the rules
#   below, writing the result to stdout. Each forum converter is responsible
#   for mapping its synonyms (e.g. <strong>, <em>, <span class="bbc_u">)
#   into and out of this canonical form before calling.
#
# Rules:
#   1. When a <u> participates in a full-wrap chain with <b> and/or <i>
#      (any permutation, with optional whitespace between the tags, and
#      tolerating source-level cross-closing such as <u><b>x</u></b>), the
#      <u> is dropped and the remaining <b>/<i> kept in their original
#      relative order. Concretely this is detected as either: <u> is the
#      sole non-whitespace content of an immediate <b>/<i> parent, or
#      <u>'s content is itself a full-wrap chain of <b>/<i>.
#   2. <i>text <u>x</u> rest</i> rewrites <u> as <b>.
#   3. <b>text <u>x</u> rest</b> rewrites <u> as <i>.
#   4. <i>text <b><u>x</u></b> rest</i> (and the <u><b>x</b></u> permutation)
#      reduce to <i>text <b>x</b> rest</i> via rule 1.
#   5. <b>text <i><u>x</u></i> rest</b> (and the <u><i>x</i></u> permutation)
#      reduce to <b>text <i>x</i> rest</b> via rule 1.
#   6. <u>plain</u> with no <b>/<i> parent rewrites to <i>plain</i>.
#   7. <u>text <b>x</b> rest</u> with no <b>/<i> parent rewrites <u> as
#      <i>, keeping the inner <b>.
#   8. <u>text <i>x</i> rest</u> rewrites <u> as <i> and swaps the inner
#      <i> to <b> to avoid directly-nested italics. The same swap rule
#      applies symmetrically inside <b>/<i> parents (rules 2 and 3): when
#      a rewrite would otherwise put a same-tag child directly inside the
#      new wrapper, the child is flipped to the other tag.
#   9. <u></u> (empty or whitespace-only) is stripped silently.
#  10. Any directly-nested same-tag pair (<b><b>...</b></b>, <i><i>...</i></i>,
#      <u><u>...</u></u>) — either present in the source or produced by
#      the rewrite — emits an alert. So does a <u> whose direct children
#      mix <b> and <i> (the rewrite is ambiguous): the <u> is left alone
#      and an alert is emitted.
#
# Additional alerts (the offending <u> span is left unchanged):
#   - A <u> with no matching </u>.
#   - A <u> whose matching </u> sits on the other side of a <br>, <p> or
#     </p>.
#
# Set MARKUP_CONTEXT (e.g. a post id) in the environment to prefix alerts.
normalize_underline_to_bold_italic() {
  python3 -c '
import os, re, sys

CTX = os.environ.get("MARKUP_CONTEXT", "")
src = sys.stdin.read()

def alert(msg, snippet=""):
    prefix = (CTX + ": ") if CTX else ""
    extra = (" \u2014 " + re.sub(r"\s+", " ", snippet)[:200]) if snippet else ""
    sys.stderr.write(prefix + "WARNING: " + msg + extra + "\n")

TAG_RE = re.compile(r"<(/?)([bui])>")
U_OPEN = re.compile(r"<u>")
BR_RE = re.compile(r"<br[^>]*>", re.IGNORECASE)
P_BREAK_RE = re.compile(r"</p>|<p[\s>]", re.IGNORECASE)

def find_matching_close(s, after, tag):
    op = re.compile(r"<" + tag + r">")
    cl = re.compile(r"</" + tag + r">")
    depth, i = 1, after
    while i < len(s):
        o = op.search(s, i)
        c = cl.search(s, i)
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

def rebalance(s):
    out, stack = [], []
    last = 0
    unclosed_opens = []
    for m in TAG_RE.finditer(s):
        out.append(s[last:m.start()])
        last = m.end()
        is_close = m.group(1) == "/"
        tag = m.group(2)
        if not is_close:
            stack.append(tag)
            out.append("<" + tag + ">")
        else:
            if tag not in stack:
                continue
            reopen = []
            while stack and stack[-1] != tag:
                t = stack.pop()
                out.append("</" + t + ">")
                reopen.append(t)
            stack.pop()
            out.append("</" + tag + ">")
            for t in reversed(reopen):
                stack.append(t)
                out.append("<" + t + ">")
    out.append(s[last:])
    return "".join(out), stack

def strip_empty_pairs(s):
    prev = None
    while prev != s:
        prev = s
        s = re.sub(r"<([bui])>\s*</\1>", "", s)
    return s

src, leftover_opens = rebalance(src)
for t in leftover_opens:
    if t != "u":
        alert("unclosed <" + t + "> in source (no matching </" + t + ">)")
src = strip_empty_pairs(src)

def has_cross_boundary(inner):
    return bool(BR_RE.search(inner)) or bool(P_BREAK_RE.search(inner))

def immediate_parent(s, pos):
    stack = []
    for m in TAG_RE.finditer(s, 0, pos):
        t = m.group(2)
        if m.group(1) == "":
            stack.append((t, m.end()))
        else:
            if stack and stack[-1][0] == t:
                stack.pop()
    return stack[-1] if stack else None

def parent_sole_content(s, parent_tag, parent_open_end, u_start, u_end):
    pc = find_matching_close(s, parent_open_end, parent_tag)
    if pc < 0:
        return False
    before = s[parent_open_end:u_start].strip()
    after = s[u_end:pc].strip()
    return before == "" and after == ""

def is_full_wrap_of_bi(inner):
    s = inner.strip()
    if s == "":
        return False
    m = re.match(r"<([bi])>", s)
    if not m:
        return False
    tag = m.group(1)
    cl = find_matching_close(s, m.end(), tag)
    if cl < 0:
        return False
    return cl + len("</" + tag + ">") == len(s.rstrip())

def direct_children_tags(inner):
    """Top-level <b>/<i> tag names that appear as direct children."""
    tags, depth = [], 0
    for m in TAG_RE.finditer(inner):
        is_close = m.group(1) == "/"
        t = m.group(2)
        if not is_close:
            if depth == 0 and t in ("b", "i"):
                tags.append(t)
            depth += 1
        else:
            depth -= 1
    return tags

def swap_top_level(inner, from_tag, to_tag):
    out, last, stack = [], 0, []
    for m in TAG_RE.finditer(inner):
        out.append(inner[last:m.start()])
        last = m.end()
        is_close = m.group(1) == "/"
        t = m.group(2)
        if not is_close:
            if not stack and t == from_tag:
                out.append("<" + to_tag + ">")
            else:
                out.append(m.group(0))
            stack.append(t)
        else:
            popped = stack[-1] if stack else None
            if stack and stack[-1] == t:
                stack.pop()
            if (not stack) and popped == from_tag and t == from_tag:
                out.append("</" + to_tag + ">")
            else:
                out.append(m.group(0))
    out.append(inner[last:])
    return "".join(out)

def has_directly_nested(s, tag):
    stack = []
    for m in TAG_RE.finditer(s):
        t = m.group(2)
        if m.group(1) == "":
            if t == tag and stack and stack[-1] == tag:
                return True
            stack.append(t)
        else:
            if stack and stack[-1] == t:
                stack.pop()
    return False

def process(s):
    out, pos = [], 0
    while True:
        m = U_OPEN.search(s, pos)
        if not m:
            out.append(s[pos:])
            break
        u_start, u_end = m.start(), m.end()
        u_close = find_matching_close(s, u_end, "u")
        if u_close < 0:
            alert("unclosed <u>; left unchanged", s[u_start:u_start+200])
            out.append(s[pos:])
            return "".join(out)
        close_end = u_close + len("</u>")
        out.append(s[pos:u_start])
        inner = s[u_end:u_close]

        if inner.strip() == "":
            pos = close_end
            continue
        if U_OPEN.search(inner):
            alert("nested <u> inside <u>; left unchanged",
                  s[u_start:close_end])
            out.append(s[u_start:close_end])
            pos = close_end
            continue

        crossed = has_cross_boundary(inner)
        if crossed:
            alert("<u> crosses <br>/<p> boundary",
                  s[u_start:close_end])

        parent = immediate_parent(s, u_start)
        is_sole = False
        if parent:
            ptag, popen_end = parent
            is_sole = parent_sole_content(s, ptag, popen_end, u_start, close_end)
        inner_fw = is_full_wrap_of_bi(inner)

        # Rule 1 only removes tags, so it is safe to apply even when the
        # <u> span crosses a <br>/<p> boundary.
        if is_sole or inner_fw:
            out.append(inner)
            pos = close_end
            continue

        # Other rewrites would wrap the cross-boundary content in a new
        # <b>/<i> tag, producing inline emphasis that does not survive
        # paragraph breaks in GFM. Leave the span for manual review.
        if crossed:
            out.append(s[u_start:close_end])
            pos = close_end
            continue

        kids = direct_children_tags(inner)
        if "b" in kids and "i" in kids:
            alert("<u> has both <b> and <i> as direct children; left unchanged",
                  s[u_start:close_end])
            out.append(s[u_start:close_end])
            pos = close_end
            continue

        if parent and parent[0] == "i":
            new_inner = swap_top_level(inner, "b", "i")
            out.append("<b>" + new_inner + "</b>")
        elif parent and parent[0] == "b":
            new_inner = swap_top_level(inner, "i", "b")
            out.append("<i>" + new_inner + "</i>")
        else:
            new_inner = swap_top_level(inner, "i", "b")
            out.append("<i>" + new_inner + "</i>")
        pos = close_end
    return "".join(out)

result = process(src)

for tag in ("b", "i"):
    if has_directly_nested(result, tag):
        alert("directly nested <" + tag + "> in result")

sys.stdout.write(result)
'
}

# tidy_emphasis_tags
#   Reads HTML on stdin with canonical <b>, <i>, <u> tags and writes it to
#   stdout with those tags cleaned up. It does not change what the post looks
#   like, only the shapes that GFM cannot express:
#     - Cross-closed tags are put in order (<u><b>x</u></b> -> <u><b>x</b></u>),
#       and closing tags with nothing to close are dropped.
#     - A tag inside another tag of the same kind is removed, as it adds nothing
#       (<b>[<b>Q</b>]</b> -> <b>[Q]</b>).
#     - Line breaks at the very start or end of a tag move outside of it
#       (<u><b><br />x</b></u> -> <br /><u><b>x</b></u>). Emphasis markers next
#       to a line break are not valid GFM: pandoc writes <b>x<br /></b> as **x\**.
#     - Tags left empty by this are removed.
tidy_emphasis_tags() {
  perl -0777 -pe '
    my (@open, %depth);
    s{<(/?)([bui])>}{
      my ($is_close, $tag) = ($1, $2);
      my $out = "<$is_close$tag>";
      if (!$is_close) {
        push @open, $tag;
      } elsif (!grep { $_ eq $tag } @open) {
        $out = "";
      } else {
        my @reopen;
        push @reopen, pop @open while $open[-1] ne $tag;
        pop @open;
        $out = join("", map { "</$_>" } @reopen) . "</$tag>";
        for my $t (reverse @reopen) { push @open, $t; $out .= "<$t>"; }
      }
      $out;
    }ge;

    s{<(/?)([bui])>}{
      my ($is_close, $tag) = ($1, $2);
      $is_close ? (--$depth{$tag} ? "" : "</$tag>")
                : ($depth{$tag}++ ? "" : "<$tag>");
    }ge;

    my $br = qr{<br[^>]*>};
    1 while s{<([bui])>(\s*$br(?:\s|$br)*)}{$2<$1>}g
          | s{((?:\s|$br)*$br\s*)</([bui])>}{</$2>$1}g
          | s{<([bui])>\s*</\1>}{}g;
  '
}

# split_underline_at_line_breaks
#   Reads HTML on stdin and closes and reopens each <u> around every <br> inside
#   it, along with any tags nested in the <u>:
#     <u><b>x<br />y</b></u> -> <u><b>x</b></u><br /><u><b>y</b></u>
#   Each line then fits normalize_underline_to_bold_italic, which leaves a <u>
#   that crosses a <br> unchanged. Expects the output of tidy_emphasis_tags.
split_underline_at_line_breaks() {
  perl -0777 -pe '
    my @open;
    s{<(/?)([bui])>|(<br[^>]*>)}{
      my ($is_close, $tag, $br) = ($1, $2, $3);
      my $out;
      if (defined $br) {
        $out = $br;
        if (grep { $_ eq "u" } @open) {
          my @reopen;
          while (@open) {
            my $t = pop @open;
            push @reopen, $t;
            last if $t eq "u";
          }
          $out = join("", map { "</$_>" } @reopen) . $br
               . join("", map { "<$_>" } reverse @reopen);
          push @open, reverse @reopen;
        }
      } else {
        if ($is_close) { pop @open } else { push @open, $tag }
        $out = "<$is_close$tag>";
      }
      $out;
    }ge;
    1 while s{<([bui])>\s*</\1>}{}g;
  '
}

# strip_link_image_attrs
#   Reads HTML on stdin and removes every attribute that Markdown cannot express
#   from <a> and <img> tags: only href and title stay on <a>, and src, alt and
#   title on <img>. Pandoc keeps a tag with any other attribute as raw HTML, which
#   also keeps it out of the lists from extract_content_media_json. A tag whose
#   quotes do not pair up, such as a link pasted into a src value, is not touched.
strip_link_image_attrs() {
  perl -0777 -pe '
    s{<(a|img)\b((?:[^<>"\x27]|"[^"]*"|\x27[^\x27]*\x27)*)>}{
      my ($tag, $attrs) = ($1, $2);
      my $keep = lc($tag) eq "a" ? qr/^(?:href|title)$/i : qr/^(?:src|alt|title)$/i;
      my $out = "<$tag";
      while ($attrs =~ /([a-zA-Z][\w-]*)\s*=\s*("[^"]*"|\x27[^\x27]*\x27|[^\s"\x27]+)/g) {
        my ($name, $value) = ($1, $2);
        $out .= " $name=$value" if $name =~ $keep;
      }
      $out . (lc($tag) eq "img" ? " />" : ">");
    }gie;
  '
}

# Reads Markdown on stdin and writes it to stdout with a blank line
# inserted wherever a blockquote-quoted line ("> ...") is directly
# followed by a non-quoted, non-blank line.
#
# Several forums' captured HTML has no <p> or blank line between a quoted
# line (the parent post being quoted) and the replying author's own text
# -- just one more line break. Once the source's own quote marker
# (WarDraft's "&gt;", Stals' ": ") has been turned into a real CommonMark
# ">", that missing separator means CommonMark's blockquote lazy
# continuation swallows the reply text into the quote. This closes the
# blockquote first. (The other direction -- plain text straight into a
# ">" line -- needs no fix: a block quote is allowed to interrupt a
# paragraph.) Either way the line before the change of block ends its
# paragraph, so a hard line break ("\\") at its end is dropped.
close_blockquote_before_reply() {
  python3 -c '
import sys

def drop_line_break(line):
    # An odd number of trailing backslashes ends in a hard line break; an
    # even number is escaped literal backslashes.
    trailing = len(line) - len(line.rstrip("\\"))
    return line[:-1] if trailing % 2 else line

lines = sys.stdin.read().split("\n")
out = []
in_quote = False
for line in lines:
    is_quote_line = line.lstrip().startswith(">")
    is_blank = line.strip() == ""
    if in_quote and not is_quote_line and not is_blank:
        out[-1] = drop_line_break(out[-1])
        out.append("")
    elif is_quote_line and out and out[-1].strip() and not out[-1].lstrip().startswith(">"):
        out[-1] = drop_line_break(out[-1])
    out.append(line)
    in_quote = is_quote_line if not is_blank else False
sys.stdout.write("\n".join(out))
'
}

