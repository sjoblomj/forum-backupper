campaigncreations_normalize_text_bytes() {
  python3 -c '
import sys

raw = sys.stdin.buffer.read()
text = raw.decode("utf-8", "surrogateescape")
cp1252 = {
    0x80: "\u20ac", 0x82: "\u201a", 0x83: "\u0192", 0x84: "\u201e",
    0x85: "\u2026", 0x86: "\u2020", 0x87: "\u2021", 0x88: "\u02c6",
    0x89: "\u2030", 0x8A: "\u0160", 0x8B: "\u2039", 0x8C: "\u0152",
    0x8E: "\u017d", 0x91: "\u2018", 0x92: "\u2019", 0x93: "\u201c",
    0x94: "\u201d", 0x95: "\u2022", 0x96: "\u2013", 0x97: "\u2014",
    0x98: "\u02dc", 0x99: "\u2122", 0x9A: "\u0161", 0x9B: "\u203a",
    0x9C: "\u0153", 0x9E: "\u017e", 0x9F: "\u0178",
}

out = []
for ch in text:
    code = ord(ch)
    # Surrogate-escaped raw byte from the upstream HTML (a stray
    # Windows-1252 byte that did not round-trip as valid UTF-8).
    if 0xDC80 <= code <= 0xDCFF:
        b = code - 0xDC00
        if b in cp1252:
            out.append(cp1252[b])
        elif b in (0x09, 0x0A, 0x0D):
            out.append(chr(b))
        elif b < 0x20 or 0x80 <= b <= 0x9F:
            continue
        else:
            out.append(chr(b))
        continue
    # Already-decoded codepoint that sits in the Windows-1252 control
    # range (U+0080..U+009F). The upstream forum sometimes stores
    # Windows-1252 punctuation as the matching ISO-8859-1 codepoint
    # rather than the intended Unicode character, so remap it to the
    # intended glyph (e.g. U+0092 -> U+2019).
    if 0x80 <= code <= 0x9F and code in cp1252:
        out.append(cp1252[code])
        continue
    if code < 0x20 and ch not in "\t\n\r":
        continue
    out.append(ch)

sys.stdout.write("".join(out))
'
}

# Avatar URL normalizer. Malformed avatar URLs can here be fixed.
campaigncreations_normalize_avatar_url() {
  local url="$1" user_id="$2" post_id="$3"
  if [ "$user_id" = "1904" ]; then
    url="${url#http://width=100 height=100]}"
  fi
  printf '%s' "$url"
}

# Per-post Markdown fixups applied before pandoc.
# Add a case arm here only for posts that need treatment beyond what the
# generic s9e mediaembed rewriter (campaigncreations_strip_s9e_embeds) can
# do — e.g. non-default link text or rewriting surrounding text. The default
# arm is a no-op pass-through.
campaigncreations_pre_markdown_fixes() {
  local post_id="$1"
  case "$post_id" in
    25910|56259|28781|23601|23794|24497|24512|25264|58326|24077)
      sed -E 's|^(<strong class="text-strong">)?(- ){3,}-? *(</strong>)?<br>$|<hr /><br>|'
    ;;
    30072|10244|6719|59526|36434|582|47070|1154|65479|65632|65845|66078)
      # Contiguous "-----…-<br>" pseudo-rulers (and the bare-line and
      # </div></details>-on-same-line variants) are rewritten to a real
      # <hr /><br>. For the Path-of-Exile thread (65479+) the dash run
      # shares its line with the closing </div></details> of the
      # surrounding spoiler box; the closing tags are preserved so the
      # box still nests correctly.
      sed -E \
        -e 's|^-{2,}</div></details>$|<hr /><br></div></details>|' \
        -e 's|^-{2,}<br>$|<hr /><br>|' \
        -e 's|^-{2,}$|<hr /><br>|'
    ;;
    57955)
        sed -e 's|this (<iframe data-s9e-mediaembed="pastebin" allowfullscreen="" loading="lazy" scrolling="" src="//pastebin.com/embed_iframe.php?i=h3ESV50N" style="border:0;height:300px;resize:vertical;width:100%"></iframe>|<a href="https://pastebin.com/embed_iframe.php?i=h3ESV50N">this</a> (|'
    ;;
    61199)
      sed -e 's|<iframe data-s9e-mediaembed="steamstore" allowfullscreen="" loading="lazy" scrolling="no" src="//store.steampowered.com/widget/335670" style="border:0;height:190px;max-width:900px;width:100%"></iframe>|<a href="https://store.steampowered.com/widget/335670">this</a>|'
    ;;
    25262)
      sed -e 's|<div style="text-align:center">Adjustments to any Details are in <span style="text-decoration:underline"><em class="text-italics">italic underline</em></span><em class="text-italics">.</em></div><em class="text-italics">|Adjustments to any Details are in <strong class="text-strong"><em class="text-italics">bold italic</em></strong>.|' \
          -e 's|<span style="text-decoration:underline"><em class="text-italics">and may involve any period between the four years. (You may use time lapse such as "one year later" in your story to pace through the timeline.)</em></span><em class="text-italics">|<strong class="text-strong"><em class="text-italics">and may involve any period between the four years. (You may use time lapse such as "one year later" in your story to pace through the timeline.)</em></strong>|' \
          -e 's|<span style="text-decoration:underline"><em class="text-italics"><strong class="text-strong">The overall project must involve sometime directly related to an occurance within the four years, and may, if you wish, be established by using the Brood War timeline, and may, if you wish, be concluded using the StarCraft II timeline.</strong><em class="text-italics"></em></em></span><em class="text-italics"><em class="text-italics"><br>|<strong class="text-strong"><em class="text-italics">The overall project must involve sometime directly related to an occurance within the four years, and may, if you wish, be established by using the Brood War timeline, and may, if you wish, be concluded using the StarCraft II timeline.</em></strong><br>|' \
          -e 's|<li><em class="text-italics"><em class="text-italics"><em class="text-italics"><em class="text-italics">|<li>|g' \
          -e 's|</em></em></em></em></li>|</li>|g' \
          -e 's|</ul><em class="text-italics"><em class="text-italics"><em class="text-italics"><em class="text-italics"><br>|</ul><br>|' \
          -e 's|</em></em></em></em></div>|</div>|'
    ;;
    26793)
      sed -e 's|<marquee><span style="filter:shadow(color=);height:20"><span style="font-size:990%;line-height:116%"><span style="filter: Glow(color={COLOR, strength=2); height:20"><span style="text-decoration:underline"><strong class="text-strong"><em class="text-italics">I</em></strong></span></span></span></span></marquee>|<strong class="text-strong"><em class="text-italics">I</em></strong>|'
    ;;
    55819)
      sed -e 's|<span style="font-size:200%;line-height:116%"><span style="text-decoration:underline"><em class="text-italics">HotS Masochist Edition:  A Preview of Things to Come.</em></span></span>|<h1>HotS Masochist Edition: A Preview of Things to Come.</h1>|'
    ;;
    1557)
      sed -e 's|<strong class="text-strong"><span style="text-decoration:underline">SEGMENT 42a</span></strong><span style="text-decoration:underline"> - AI editing|<h2>SEGMENT 42a - AI editing</h2>|'
    ;;
    53941)
      sed -e 's|<span style="text-decoration:underline"><em class="text-italics"><span style="font-size:150%;line-height:116%"><span style="color:#FF4000">The</span> <span style="color:#00BF40">NOMAD</span> <span style="color:#FF4000">Saga</span> Universe</span></em></span><br>\n<em class="text-italics"><span style="font-size:130%;line-height:116%">Main Campaigns</span></em>|<h2>The NOMAD Saga Universe</h2><br><h3>Main Campaigns</h3><br>|' \
          -e 's|<em class="text-italics"><span style="font-size:130%;line-height:116%">Extended Universe</span></em>|<h3>Extended Universe</h3>|' \
          -e 's|<span style="text-decoration:underline"><em class="text-italics"><span style="font-size:150%;line-height:116%"><span style="color:#80BF40">StarCraft: Gas</span> Universe</span></em></span>|<h2>StarCraft: Gas Universe</h2>|' \
          -e 's|<span style="text-decoration:underline"><em class="text-italics"><span style="font-size:150%;line-height:116%">Standalone Projects</span></em></span>|<h2>Standalone Projects</h2>|' \
          -e 's|<span style="text-decoration:underline"><em class="text-italics"><span style="font-size:150%;line-height:116%">The Archives</span></em></span>|<h2>The Archives</h2>|'
    ;;
    27197)
      sed -e 's|<marquee><span style="filter: Glow(color={COLOR, strength=2); height:20"><span style="text-decoration:underline"><em class="text-italics"><strong class="text-strong"><span style="font-size:990%;line-height:116%">meh</span> </strong> </em></span></span></marquee>  |<strong class="text-strong"><em class="text-italics">meh</em></strong>|'
    ;;
    51319)
      sed -e 's|<span style="text-decoration:underline"><em class="text-italics">italic underline</em></span>|<strong class="text-strong"><em class="text-italics">bold italic</em></strong>|' \
          -e 's|<span style="text-decoration:underline"><em class="text-italics">\([^<]*\)</em></span>|<strong class="text-strong"><em class="text-italics">\1</em></strong>|'
    ;;
    16800)
      sed -e 's|<strong class="text-strong"><span style="text-decoration:underline">we are all doomed.</span></strong><span style="text-decoration:underline">|<strong class="text-strong">we are all doomed.</strong>|'
    ;;
    14093)
      sed -e 's|<strong class="text-strong"><span style="text-decoration:underline">\([^<]*\)</span></strong><span style="text-decoration:underline"><br>|<strong class="text-strong">\1</strong><br>|g' \
          -e "s|<strong class=\"text-strong\"><span style=\"filter: Glow(color={COLOR, strength=2); height:20\">The rest of this post is explanation about arrays, feel free to skip the rest of this post if you don't want to read it.</span></strong><br>|<strong class=\"text-strong\">The rest of this post is explanation about arrays, feel free to skip the rest of this post if you don't want to read it.</strong><br>|"
    ;;
    39546)
      sed -e 's|<span style="text-decoration:underline"><strong class="text-strong"> <br>||' \
          -e 's|Mob Wars / Starcraft 2</strong></span><br>|<h1>Mob Wars / Starcraft 2</h1><br>|' \
          -e 's| *<span style="text-decoration:underline"><strong class="text-strong">\([0-9]*\. *[A-Z ]*\)</strong></span><br>|<h2>\1</h2><br>|g'
    ;;
    22689)
      sed -e 's|<span style="color:limegreen"><strong class="text-strong"><em class="text-italics">Dreams of Eternity<br>|<h1>Dreams of Eternity</h1>|' \
          -e 's|[ \t]*<span style="color:red">Ulrezaj (part 1)</span><br>|<h2>Ulrezaj (part 1)</h2>|' \
          -e 's|</em></strong></span><br>|<br>|' \
          -e 's|<div style="text-align:center">\* \* \*</div>||'
    ;;
    26915)
      sed -e 's|<em class="text-italics"><span style="color:limegreen"><strong class="text-strong">Dreams of Eternity</strong></span><strong class="text-strong">|<h1>Dreams of Eternity</h1>|' \
          -e 's|[ \t]*<span style="color:red"><strong class="text-strong"> Ulrezaj (part 2)</strong></span></strong></em><strong class="text-strong"><strong class="text-strong"><br>|<h2>Ulrezaj (part 2)</h2><br>|' \
          -e 's|The murmur continued\.</strong></strong>|The murmur continued.|' \
          -e 's|<div style="text-align:center"><strong class="text-strong"><strong class="text-strong">\* \* \*</strong></strong></div><strong class="text-strong"><strong class="text-strong"><br>|<hr /><br>|' \
          -e 's|looking Zeratul straight in the eye\.</strong></strong>|looking Zeratul straight in the eye.|'
    ;;
    26475)
      sed -e 's|Link to Map #1 of 4</strong></span><strong class="text-strong"><br>|Link to Map #1 of 4</strong></span><br>|' \
          -e 's|Video of any kind</strong></div>|Video of any kind</div>|'
    ;;
    16576)
      sed -e 's|<em class="text-italics"><strong class="text-strong">meaningless political bickering!!</strong><em class="text-italics"></em></em>|<em class="text-italics"><strong class="text-strong">meaningless political bickering!!</strong></em>|' \
          -e 's|</em></em> </div></blockquote><em class="text-italics"><em class="text-italics"><br>|</em></div></blockquote><br>|' \
          -e 's|<em class="text-italics"><em class="text-italics">|<em class="text-italics">|'
    ;;
    36863)
      sed -e 's|<strong class="text-strong">If there is a tie in the votes, the player who received the maximum vote <strong class="text-strong">first</strong> will be lynched.</strong>|<em class="text-italics">If there is a tie in the votes, the player who received the maximum vote <strong class="text-strong">first</strong> will be lynched.</em>|'
    ;;
    1665)
      sed -e "s|My friend<strong class=\"text-strong\">'</strong>s cousin works f<strong class=\"text-strong\">o\]/b\]r blizzard, he says there is go<strong class=\"text-strong\">ing to </strong>be a warcraft 4. Any<strong class=\"text-strong\">one</strong> know dates, <strong class=\"text-strong\">or</strong> details about this?</strong>|My friend's cousin works fo\]/b\]r blizzard, he says there is going to be a warcraft 4. Anyone know dates, or details about this?|" \
          -e 's|</div></blockquote><strong class="text-strong"><br>|</div></blockquote><br>|' \
          -e 's|</strong></div>|</div>|'
    ;;
    38043)
      sed -e 's|<em class="text-italics">StarCraft 2</em>|<strong class="text-strong">StarCraft 2</strong>|'
    ;;
    35656)
      sed -e 's|<span style="text-decoration:underline"><strong class="text-strong">D12) Spawn terrain/B]</strong></span><strong class="text-strong"><br>|<span style="text-decoration:underline"><strong class="text-strong">D12) Spawn terrain</strong></span><br>|' \
          -e 's|(ex : Move command iinto the 3rd row of commands).</strong></div>|(ex : Move command iinto the 3rd row of commands).</div>|'
    ;;
    57219)
      sed -e 's|<span style="text-decoration:underline">exclusive, <em class="text-italics"><strong class="text-strong">irrevocable</strong></em>, royalty-free, assignable, sublicensable, unlimited right to use</span>|<em class="text-italics">exclusive, <strong class="text-strong">irrevocable</strong>, royalty-free, assignable, sublicensable, unlimited right to use</em>|'
    ;;
    66211)
      sed -e 's|</span><br>|<br>|' \
          -e 's|<span style="text-decoration:underline">Mythic Blackwater Behemoth<br>|<span style="text-decoration:underline">Mythic Blackwater Behemoth</span><br>|'
    ;;
    66711)
      sed -e 's|<span style="text-decoration:underline"><br>||' \
          -e "s|Mythic Shad'har the Insatiable</span><br>|<span style=\"text-decoration:underline\">Mythic Shad'har the Insatiable</span><br>|"
    ;;
    65056)
      sed -e 's|<span style="text-decoration:underline"><br>||' \
          -e "s|Heroic Kin'Garoth</span><br>|<span style=\"text-decoration:underline\">Heroic Kin'Garoth</span><br>|"
    ;;
    29258)
      sed -e "s|<span style=\"text-decoration:underline\"> if you're going to create a campaign<br>|<span style=\"text-decoration:underline\"> if you're going to create a campaign</span><br>|" \
          -e 's|</span> that is up to|that is up to|'
    ;;
    9137)
      sed -e 's|<strong class="text-strong">Aeon of the Hawk - Special Edition</strong>|<h1>Aeon of the Hawk - Special Edition</h1>|' \
          -e 's|<strong class="text-strong"><span style="color:limegreen"><strong class="text-strong">\([0-9]*[^<]*\)</strong></span></strong><br>|<h2>\1</h2><br>|g' \
          -e 's|<strong class="text-strong"><span style="color:limegreen">\([0-9]*[a-z]*- *\)<strong class="text-strong">\([^<]*\)</strong> *</span> *</strong> *- *\([^<]*\)<br>|<h3>\1\2</h3><br>\3<br>|g' \
          -e 's|<strong class="text-strong"><span style="color:limegreen">\([0-9]*[a-z]*- *\)</strong> *</span> *- *\([^<]*\)<br>|<h3>\1</h3><br>\2<br>|g'
    ;;
    22801)
      sed -e 's|<span style="text-decoration:underline">2.5 Fallback<br>|<span style="text-decoration:underline">2.5 Fallback</span><br>|' \
          -e 's|2.6 Tribute<br>|<span style="text-decoration:underline">2.6 Tribute</span><br>|' \
          -e 's|2.7 The Thing That Should Not Be<br>|<span style="text-decoration:underline">2.7 The Thing That Should Not Be</span><br>|' \
          -e 's|^2.8 Until It Sleeps</span><br>$|<span style="text-decoration:underline">2.8 Until It Sleeps</span><br>|'
    ;;
    3711)
      sed -e 's|<span style="text-decoration:underline"> "change| "change|' \
          -e 's|</span></div>|</div>|'
    ;;
    28899)
      sed -e 's|<span style="text-decoration:underline">Datedit<br>|<span style="text-decoration:underline">Datedit</span><br>|' \
          -e 's|^Winmpq<br>$|<span style="text-decoration:underline">Winmpq</span><br>|' \
          -e 's|^Mpqdraft</span><br>$|<span style="text-decoration:underline">Mpqdraft</span><br>|'
    ;;
    54181|54484|54485)
      sed -e 's|\[youtube\]<a href="\([^"]*\)" class="postlink">\([^>]*\)</a>\[/youtube\]</div>|<a href="\1">\2</a>|g'
    ;;
    918)
      sed -e 's|3 (Optional)\. |3. (Optional) |'
    ;;
    16799)
      # The author used non-standard "3a." and "3b." markers for two
      # alternative sub-steps of what is logically step 3. Pandoc does
      # not recognise them as ordered-list markers and absorbs them as
      # continuation text of item 2, shifting items 4–6 to 3–5.
      # Restructure to a proper HTML <ol>: items 1–2, item 3 as an empty
      # <li> containing a <ul> with the "3a."/"3b." sub-steps, then
      # items 4–6. This preserves the original numbering throughout.
      LC_ALL=C perl -pe '
          s|^1\. (.*?)\s*<br>$|<ol>\n<li>$1</li>|;
          s|^2\. (.*?)\s*<br>$|<li>$1</li>|;
          s|^3a\. (.*?)\s*<br>$|<li><ul><li>3a. $1</li>|;
          s|^3b\. (.*?)\s*<br>$|<li>3b. $1</li></ul></li>|;
          s|^4\. (.*?)\s*<br>$|<li>$1</li>|;
          s|^5\. (.*?)\s*<br>$|<li>$1</li>|;
          s|^6\. (.*?)\s*<br>$|<li>$1</li>\n</ol>|;
      '
    ;;
    41760)
      sed -e "s|'<br>|<br>|"
    ;;
    15617)
      sed -e 's|-<br>|N/A<br>|g'
    ;;
    51796)
      sed -e 's|<img src="%5B/quote%5D[^>]*>||' \
          -e 's|<img src="%5Bi%5D%5Balign=center%5DZeus%3A[^>]*>|<em class="text-italics">Zeus: Master of Olympus</em>|'
    ;;
    27751)
      sed -e 's|<strong class="text-strong">\([0-9]*\.\) \([^<]*\)</strong>|\1 <strong class="text-strong">\2</strong>|g'
    ;;
    29702)
      sed -e 's|<strong class="text-strong"><span style="text-decoration:underline">Character Related Items: <br>|<strong class="text-strong"><span style="text-decoration:underline">Character Related Items:</span></strong><br>|' \
          -e 's|^</span></strong> <br>$||'
    ;;
    32749)
      sed -e 's|<span style="text-decoration:underline"><strong class="text-strong"><br>||' \
          -e 's|Conversation between Arcturus Mengsk and Admiral Makarov Armani(You will see the admiral in the first mission of the Terran Campaign)</strong></span><br>|<br><span style="text-decoration:underline"><strong class="text-strong">Conversation between Arcturus Mengsk and Admiral Makarov Armani(You will see the admiral in the first mission of the Terran Campaign)</strong></span><br>|'
    ;;
    38941|38851|34703|38459|66770)
      sed -e 's|\[/*li\]||g' \
          -e 's|</ul> *<br>|</ul>|' \
          -e 's|<li>\([^<]*\)<br>|<li>\1|g' \
          | LC_ALL=C perl -0pe 's{</ul>\s*<ul>}{}gs;'
    ;;
    36413|36452|36458)
      sed -e 's|dog%5B9%5D|dog|'
    ;;
    62667)
      sed -e 's|<sup style="vertical-align:super;font-size:smaller">th</sup>|th|'
    ;;
    9572)
      sed -e 's|<sup style="vertical-align:super;font-size:smaller">2</sup>|^2|'
    ;;
    15107|15124)
      sed -e 's|<sup style="vertical-align:super;font-size:smaller">To The Bitter End.</sup>|<em class="text-italics">To The Bitter End.</em>|'
    ;;
    52992|66905)
      sed -e 's|^+ |- |g'
    ;;
    # Posts where leading "+ " / "- " on a line is authorial punctuation
    # (pro/con bullets typed by the author), not a markdown list. Pandoc
    # would otherwise emit them un-escaped and any GFM renderer would
    # reparse them as list items. Handled in
    # campaigncreations_post_markdown_fixes by escaping the marker in
    # the produced markdown ("\+ " / "\- "), which renders back to
    # literal "+ " / "- " in plain text without triggering list parsing.
    64132)
      sed -e 's|<bdo dir="rtl"></bdo>||'
    ;;
    44893)
      # Patch-notes post authored as a flat <br>-delimited dump with
      # hand-typed bullet markers and four section labels. Reconstructs
      # the implied structure into proper HTML so pandoc can render it:
      #   "General" / "Balance" / "StarCraft II Editor" / "Bug Fixes"
      #     → <h2>
      #   "* "  (any leading whitespace) → <ul> level 1
      #   "o "                            → <ul> level 2
      #   "+ "                            → <ul> level 3
      #   "# "                            → folded into the previous list
      #                                     item as " (text)" — appears
      #                                     only once in this post
      python3 -c '
import re, sys
text = sys.stdin.read()
HEADINGS = {"General", "Balance", "StarCraft II Editor", "Bug Fixes"}
LEVEL = {"*": 1, "o": 2, "+": 3, "#": 4}
items = []
for raw in re.split(r"<br\s*/?>", text):
    line = raw.strip()
    if not line:
        continue
    m = re.match(r"^([*o+#])\s+(.*)$", line, re.DOTALL)
    if m:
        items.append(("list", LEVEL[m.group(1)], m.group(2).strip()))
    elif line in HEADINGS:
        items.append(("heading", line))
    else:
        items.append(("para", line))
collapsed = []
for it in items:
    if it[0] == "list" and it[1] == 4:
        for j in range(len(collapsed) - 1, -1, -1):
            if collapsed[j][0] == "list":
                old = collapsed[j]
                collapsed[j] = ("list", old[1], old[2] + " (" + it[2] + ")")
                break
        else:
            collapsed.append(("para", it[2]))
    else:
        collapsed.append(it)
out, depth = [], 0
for it in collapsed:
    if it[0] == "heading":
        while depth > 0:
            out.append("</li></ul>"); depth -= 1
        out.append("<h2>" + it[1] + "</h2>")
    elif it[0] == "para":
        while depth > 0:
            out.append("</li></ul>"); depth -= 1
        out.append("<p>" + it[1] + "</p>")
    else:
        target, body = it[1], it[2]
        while depth > target:
            out.append("</li></ul>"); depth -= 1
        if depth == target:
            out.append("</li>")
        while depth < target:
            out.append("<ul>"); depth += 1
        out.append("<li>" + body)
while depth > 0:
    out.append("</li></ul>"); depth -= 1
sys.stdout.write("".join(out))
'
    ;;
    41871)
      # The post ends with text immediately followed by two inline-attachment
      # divs, with no <br> in between. Without a separator, pandoc emits
      # "text*\[ATTACHMENT: ...\]*" where the "*" is not preceded by
      # whitespace and is therefore not recognised as italic by GFM renderers.
      # Insert a <br> before the first inline-attachment div so the attachment
      # markers land on their own paragraph, matching every other post.
      sed -e 's|screenshots<div class="inline-attachment"|screenshots<br><div class="inline-attachment"|'
    ;;
    54377)
      # The post begins with an inline-attachment div immediately followed by
      # text, with no <br> in between. Without a separator, pandoc emits
      # "*\[ATTACHMENT: ...\]*text" where the closing "*" is not followed by
      # whitespace and is therefore not recognised as italic by GFM renderers.
      # Insert a <br> after the closing </div> of the attachment so the marker
      # lands on its own paragraph, matching every other post.
      sed -e 's|</div>I'\''m attaching|</div><br>I'\''m attaching|'
    ;;
    30168)
      # The post has two ISSUES, each followed by a "Questions:" label and
      # then a numbered sub-list. Because "Questions:" is only separated
      # from the preceding item by a <br> (same block element), pandoc
      # absorbs it as lazy continuation text of that item. This pushes the
      # sub-questions' numbers up by one (1. becomes 2., etc.). Wrap each
      # "Questions:" in <p> tags so it becomes a block-level paragraph,
      # which terminates the preceding list and lets the sub-questions
      # restart at 1.
      sed -e 's|Questions:<br>|<p>Questions:</p>|g'
    ;;
    40414)
      # Under Q2, "After some time:" appears between "2) Custom Maps" and
      # a second "2) Custom Maps". Without a paragraph break before it,
      # pandoc absorbs "After some time:" as lazy continuation of the
      # "2) Custom Maps" item, renumbering the second "2)" to "3)". Wrap
      # the label in <p> tags so it becomes a block-level separator,
      # terminating the first list and letting the second "2) Custom Maps"
      # start a new list at 2.
      sed -e 's|After some time:<br>|<p>After some time:</p>|g'
    ;;
    25221)
      # Item 2 in the original HTML has a non-breaking space (U+00A0)
      # between the marker and the text ("2.\u00a0 StarCraft 2's
      # terrain…"). Pandoc preserves the NBSP and then treats the item
      # as sub-content of item 1 rather than a new top-level list item,
      # renumbering items 3–6 to 2–5. Replace the NBSP with a regular
      # space so all six items form a single ordered list.
      LC_ALL=C sed -e 's/\xc2\xa0/ /g'
    ;;
    28006)
      # The dragon slayer list uses zero-padded N) markers (01) through
      # 16)). Strip the leading zero and convert ) to . so pandoc renders
      # the items as a standard ordered list with unpadded numbers in
      # plain text, matching what the validator can find from the
      # original HTML.
      perl -pe 's/\b0*([1-9][0-9]*)\) /$1. /g'
    ;;
    42187)
      # The tracklist uses zero-padded N. markers (01. through 09.). Strip
      # the leading zero so pandoc renders the items as a standard ordered
      # list with unpadded numbers in plain text.
      sed -E 's/0([1-9])\. /\1. /g'
    ;;
    43505)
      # Item 8 is a phpBB cool-face emoji (<img alt="8)">), which pandoc
      # converts to an inline image that absorbs into item 7 as
      # sub-content, causing items 9-16 to be renumbered to 8-15.
      # Replace the image with the literal text "8)" and then normalize
      # all N) markers to N. so pandoc renders a single continuous
      # ordered list.
      sed -E \
        -e 's|<img [^>]*alt="8\)"[^>]*>|8)|' \
        -e 's/([0-9]+)\) /\1. /g'
    ;;
    52301)
      # The "Old changes" list has two items both numbered 4). Renumber
      # the second one to 5) and then convert all N) markers to N. so
      # pandoc renders a properly numbered ordered list in plain text.
      sed -E \
        -e 's/4\) Another fix attempt/5) Another fix attempt/' \
        -e 's/([0-9]+)\) /\1. /g'
    ;;
    65733|68669|68672|68673|68679|68680|68681|68925|68928|68929|59470|63306|68688|68691|68694|68695|68752|68761|68815|68882|68904|68916|65199|67579|68649|68805|68879|68891|68900|68902|68903|68905|68909|68913|68914|68915|68917|68922|68924|65198|59879|68648|64679|65260|68811|68813|68814|68816|68817|68819|68836|68866|68873|68876|63305|59468|64036|68650|67580)
      # These posts have images and links pointing at
      # "www.wos.campaigncreations.org"; drop the "www." from them all.
      sed -e 's|www\.wos\.campaigncreations\.org|wos.campaigncreations.org|g'
    ;;
    *)  cat ;;
  esac
}

campaigncreations_image_inclusions() {
  sed -e 's|\[imgwh [0-9]*x[0-9]*\]<*\([^\[>]*\)>*\[/imgwh\]|<img src="\1" />|g' \
      -e 's|\[imgwh [0-9]*x[0-9]*\]<a href="\([^"]*\)" class="postlink">[^<]*</a>\[/imgwh\]|<img src="\1" />|g'
}

# Replace any s9e mediaembed element with a plain <a href="...">link</a>.
# Handles both shapes seen in the source HTML:
#   * <iframe data-s9e-mediaembed="X" ... src="Y" ...></iframe>
#   * <span data-s9e-mediaembed="X" ...><span ...><iframe ... src="Y" ...></iframe></span></span>
# Protocol-relative URLs (//foo) are normalized to https://foo. For YouTube
# embeds the src is rewritten from .../embed/<ID> to .../watch?v=<ID> and the
# link text becomes "YouTube".
campaigncreations_strip_s9e_embeds() {
  LC_ALL=C perl -0pe '
    sub _emit {
      my ($prov, $src) = @_;
      $src = "https:$src" if $src =~ m{^//};
      if ($prov eq "youtube") {
        $src =~ s{^(https?://(?:www\.)?youtube\.com)/embed/(.*)$}{$1/watch?v=$2};
        return qq(<a href="$src">YouTube</a>);
      }
      return qq(<a href="$src">link</a>);
    }
    s{<span\b[^>]*\bdata-s9e-mediaembed="([^"]+)"[^>]*>\s*<span\b[^>]*>\s*<iframe\b[^>]*\bsrc="([^"]+)"[^>]*></iframe>\s*</span>\s*</span>}{_emit($1, $2)}gse;
    s{<iframe\b[^>]*\bdata-s9e-mediaembed="([^"]+)"[^>]*></iframe>}{
      my ($prov, $tag) = ($1, $&);
      my ($src) = $tag =~ /\bsrc="([^"]+)"/;
      defined $src ? _emit($prov, $src) : $tag
    }gse;
  '
}

# Rewrite phpBB spoiler markup to bold title + blockquote body. The source
# shape is:
#   <details class="spoiler">
#     <summary class="spoiler-header">
#       <span class="spoiler-title">TITLE</span>
#       <span class="spoiler-status">…icon…</span>
#     </summary>
#     <div class="spoiler-body">BODY</div>
#   </details>
# Pandoc has no GFM mapping for <details>, so without rewriting it would
# leave all of the above as raw HTML. Spoilers can be nested and can also
# appear inside <blockquote>; the substitution loop processes innermost
# spoilers first so each pass only operates on a leaf.
campaigncreations_convert_spoilers() {
  LC_ALL=C perl -0pe '
    1 while s{
      <details\s+class="spoiler">\s*
        <summary\s+class="spoiler-header">\s*
          <span\s+class="spoiler-title">([^<]*)</span>\s*
          (?:<span\s+class="spoiler-status">(?:(?!</summary>).)*?</span>\s*)?
        </summary>\s*
        <div\s+class="spoiler-body">((?:(?!<details\s+class="spoiler">).)*?)</div>\s*
      </details>
    }{
      my ($title, $body) = ($1, $2);
      $title =~ s/^\s+|\s+$//g;
      $title = "Spoiler" if $title eq "";
      $title .= ":" unless $title =~ /:\s*$/;
      "<p><strong class=\"text-strong\">" . $title . "</strong></p><blockquote>" . $body . "</blockquote>"
    }gsxe;
  '
}

# Rewrite the four other phpBB / CC "titled box" widgets into the same
# bold-title + blockquote shape that campaigncreations_convert_spoilers
# emits. Uses a depth-aware <div> walker so nested boxes (and boxes whose
# body contains unrelated nested <div>s) are matched on the actual outer
# close rather than the first stray </div> inside the body.
# Handled wrappers:
#   * <div class="spoilwrapper"><div class="spoiltitle">…</div>
#     <div class="spoilcontent">BODY</div></div>
#       (alternate phpBB spoiler; the title button text is dropped and a
#        literal "Spoiler" label is emitted to match the canonical shape)
#   * <div class="offtopic"><div class="offtopic_title">TITLE</div>
#     <div class="offtopic_text">BODY</div></div>
#   * <div class="hidebox hidebox_hidden">
#       <div class="hidebox_title hidebox_hidden">TITLE</div>
#       <div class="hidebox_hidden">BODY</div></div>
#   * Legacy CC dark-blue spoiler box
#     <div style="…background-color:#0a1832…">
#       <div style="text-transform:uppercase;border-bottom:1px solid #24488c…">
#         <span onclick="…toggle…"></span><b>Spoiler: </b><a href="#">show</a></div>
#       <div class="quotecontent"><div style="display:none">BODY</div></div>
#     </div>
campaigncreations_convert_boxed_content() {
  python3 -c '
import re, sys
text = sys.stdin.read()

DIV_OPEN_ANY = re.compile(r"<div\b[^>]*>")
SPOILWRAP_RE = re.compile(r"<div\s+class=\"spoilwrapper\"[^>]*>")
OFFTOPIC_RE  = re.compile(r"<div\s+class=\"offtopic\"[^>]*>")
HIDEBOX_RE   = re.compile(r"<div\s+class=\"hidebox\s+hidebox_hidden\">")
LEGACY_RE    = re.compile(r"<div\s+style=\"[^\"]*\bbackground-color:#0a1832\b[^\"]*\">")

OPENERS = [
    ("spoilwrap", SPOILWRAP_RE),
    ("offtopic",  OFFTOPIC_RE),
    ("hidebox",   HIDEBOX_RE),
    ("legacy",    LEGACY_RE),
]

def balanced_div_end(s, start):
    m = DIV_OPEN_ANY.match(s, start)
    if not m:
        return -1
    pos = m.end()
    depth = 1
    while pos < len(s):
        if s.startswith("</div>", pos):
            depth -= 1
            pos += 6
            if depth == 0:
                return pos
            continue
        mo = DIV_OPEN_ANY.match(s, pos)
        if mo:
            depth += 1
            pos = mo.end()
            continue
        pos += 1
    return -1

def extract_child(inner, opener_re):
    pos = 0
    while pos < len(inner) and inner[pos].isspace():
        pos += 1
    m = opener_re.match(inner, pos)
    if not m:
        return None
    end = balanced_div_end(inner, m.start())
    if end < 0:
        return None
    return (inner[m.end():end-6], end)

SPOILTITLE_RE   = re.compile(r"<div\s+class=\"spoiltitle\"[^>]*>")
SPOILCONTENT_RE = re.compile(r"<div\s+class=\"spoilcontent\"[^>]*>")
OFFTOPIC_TITLE  = re.compile(r"<div\s+class=\"offtopic_title\"[^>]*>")
OFFTOPIC_TEXT   = re.compile(r"<div\s+class=\"offtopic_text\"[^>]*>")
HIDEBOX_TITLE   = re.compile(r"<div\s+class=\"hidebox_title\s+hidebox_hidden\">")
HIDEBOX_BODY    = re.compile(r"<div\s+class=\"hidebox_hidden\">")
LEGACY_TITLE    = re.compile(r"<div\s+style=\"[^\"]*\btext-transform:uppercase;border-bottom:1px\s+solid\s+#24488c\b[^\"]*\">")
QUOTECONTENT    = re.compile(r"<div\s+class=\"quotecontent\">")
DISPLAY_NONE    = re.compile(r"<div\s+style=\"display:none\">")

def emit_box(title, body):
    if not title.rstrip().endswith(":"):
        title = title.rstrip() + ":"
    return ("<p><strong class=\"text-strong\">" + title +
            "</strong></p><blockquote>" + body + "</blockquote>")

def transform(name, inner):
    if name == "spoilwrap":
        t = extract_child(inner, SPOILTITLE_RE)
        if not t: return None
        c = extract_child(inner[t[1]:], SPOILCONTENT_RE)
        if not c: return None
        return emit_box("Spoiler", c[0])
    if name == "offtopic":
        t = extract_child(inner, OFFTOPIC_TITLE)
        if not t: return None
        title = t[0].strip() or "Off topic"
        c = extract_child(inner[t[1]:], OFFTOPIC_TEXT)
        if not c: return None
        return emit_box(title, c[0])
    if name == "hidebox":
        t = extract_child(inner, HIDEBOX_TITLE)
        if not t: return None
        title = t[0].strip() or "Hidden Content"
        c = extract_child(inner[t[1]:], HIDEBOX_BODY)
        if not c: return None
        return emit_box(title, c[0])
    if name == "legacy":
        t = extract_child(inner, LEGACY_TITLE)
        if not t: return None
        q = extract_child(inner[t[1]:], QUOTECONTENT)
        if not q: return None
        d = extract_child(q[0], DISPLAY_NONE)
        if not d: return None
        return emit_box("Spoiler", d[0])
    return None

def process(s):
    out = []
    i = 0
    while i < len(s):
        best = None
        for name, pat in OPENERS:
            m = pat.search(s, i)
            if m and (best is None or m.start() < best[0].start()):
                best = (m, name)
        if not best:
            out.append(s[i:])
            break
        m, name = best
        out.append(s[i:m.start()])
        end = balanced_div_end(s, m.start())
        if end < 0:
            out.append(s[m.start()])
            i = m.start() + 1
            continue
        inner = process(s[m.end():end-6])
        rep = transform(name, inner)
        out.append(rep if rep is not None else s[m.start():m.end()] + inner + "</div>")
        i = end
    return "".join(out)

sys.stdout.write(process(text))
'
}

# Unwrap layout-only <div> wrappers that GFM cannot represent, keeping the
# inner content but discarding the wrapper itself (pandoc would otherwise
# leave the raw <div> tags in the output). Currently handles:
#   <div style="text-align:center|left|right">…</div>
#   <div style="float:left|right…">…</div>
#   <div align="justify">…</div>
# Depth-aware so wrappers that contain other <div>/<blockquote> nesting
# also unwrap correctly.
campaigncreations_strip_layout_divs() {
  LC_ALL=C perl -0e '
    local $/; my $s = <STDIN>;
    my (@stack, @kill);
    while ($s =~ m{<div\b[^>]*>|</div>}gc) {
      my ($tag, $start, $end) = ($&, $-[0], $+[0]);
      if ($tag eq "</div>") {
        my $opener = pop @stack;
        next unless $opener;
        push @kill, [$opener->[0], $opener->[1]], [$start, $end] if $opener->[2];
      } else {
        my $is_layout = (
          $tag =~ m{\btext-align:\s*(?:center|left|right)\b} ||
          $tag =~ m{\bfloat:\s*(?:left|right)\b} ||
          $tag =~ m{\balign="justify"}
        ) ? 1 : 0;
        push @stack, [$start, $end, $is_layout];
      }
    }
    for my $k (sort { $b->[0] <=> $a->[0] } @kill) {
      substr($s, $k->[0], $k->[1] - $k->[0]) = "";
    }
    print $s;
  '
}

# Replace <div class="inline-attachment"><!-- iaN -->FILENAME<!-- iaN --></div>
# placeholders in the post body with a "[ATTACHMENT: FILENAME]" tombstone.
# phpBB renders these as bookended comment markers around a filename
# string; when the scrape was made without download permissions the
# surrounding download anchor is absent, so the div carries no
# information beyond the filename. The filenames themselves are also
# captured separately by campaigncreations_extract_inline_attachments_json
# and exposed on the post object as content.attachments, but a marker
# is left inline so readers can see where the author placed each
# attachment within the post. The <em class="text-italics"> wrapper is
# the converter's canonical italic form (see
# campaigncreations_canonicalize_inline_tags) and is later folded into
# <i>...</i> before pandoc renders it as italic markdown.
campaigncreations_strip_inline_attachments() {
  LC_ALL=C perl -0pe '
    s{<div\s+class="inline-attachment">\s*<!--\s*ia\d+\s*-->\s*([^<]*?)\s*<!--\s*ia\d+\s*-->\s*</div>}{<em class="text-italics">[ATTACHMENT: $1]</em>}gs;
  '
}

# Scan raw post HTML for inline-attachment placeholders and emit a JSON
# array matching the shape used elsewhere (see staredit attachments):
#   {filename_orig, filename_disk, url, hits, size}
# Only filename_orig is populated; the other fields are null because
# the campaigncreations scrape lacks download permissions and the
# usual attachbox <a href="./download/file.php?id=…"> markup is
# replaced by a "no permission" notice. Entries are deduplicated by
# the upload-order index parsed from <!-- iaN --> and sorted ascending
# by that index, so the output reflects the post's stored attachment
# order rather than the author's inline-display order.
campaigncreations_extract_inline_attachments_json() {
  python3 -c '
import json, re, sys

html = sys.stdin.read()
pat = re.compile(
    r"<div\s+class=\"inline-attachment\">\s*"
    r"<!--\s*ia(\d+)\s*-->"
    r"([^<]*)"
    r"<!--\s*ia\d+\s*-->\s*"
    r"</div>",
    re.DOTALL,
)
seen = {}
for m in pat.finditer(html):
    idx = int(m.group(1))
    name = m.group(2).strip()
    if idx in seen:
        continue
    seen[idx] = name
items = [
    {"filename_orig": seen[k], "filename_disk": None,
     "url": None, "hits": None, "size": None}
    for k in sorted(seen)
]
json.dump(items, sys.stdout)
'
}

campaigncreations_strip_blockquote_div_wrapper() {
  # Iterate inside-out so nested quotes unwrap correctly. The tempered
  # subpattern forbids another <blockquote …><div> inside the matched span,
  # ensuring each pass only collapses leaf wrappers; the loop repeats until
  # the outermost wrapper has been stripped.
  LC_ALL=C perl -0pe '
    1 while s{<blockquote(\s[^>]*)?><div>((?:(?!<blockquote(?:\s[^>]*)?><div>).)*?)</div></blockquote>}{<blockquote$1>$2</blockquote>}gs;
  '
}

# Normalize schemeless <a href="www.…"> links by prepending http:// to the
# URL so pandoc emits a proper Markdown link instead of leaving the <a> tag
# as raw HTML (it cannot resolve a schemeless href). When the visible link
# text equals the original href, the text is rewritten in lockstep so the
# resulting Markdown is [http://…](http://…).
campaigncreations_normalize_schemeless_links() {
  LC_ALL=C perl -0pe '
    s{<a\b([^>]*)>([^<]*)</a>}{
      my ($attrs, $text) = ($1, $2);
      if ($attrs =~ /\bhref="(www\.[^"]+)"/) {
        my $url = $1;
        my $new_url = "http://" . $url;
        (my $new_attrs = $attrs) =~ s/\bhref="\Q$url\E"/href="$new_url"/;
        my $new_text = ($text eq $url) ? $new_url : $text;
        qq(<a$new_attrs>$new_text</a>);
      } else {
        $&;
      }
    }gse;
  '
}

# Strip <img> attributes that GFM cannot represent (class, width, height).
# When any of these are present pandoc keeps the <img> as raw HTML instead of
# emitting ![alt](src "title"), which also keeps the image out of the
# extracted images list in extract_content_media_json.
campaigncreations_normalize_img_attrs() {
  LC_ALL=C perl -0pe 's{(<img\b[^>]*>)}{ my $t=$1; $t =~ s/\s+(?:class|width|height)="[^"]*"//g; $t }gse'
}

# Rewrite Campaign Creations' inline-formatting markup into the canonical
# <b>/<i>/<u> shape expected by normalize_underline_to_bold_italic (lib/markup.sh):
#   <strong> / <strong class="text-strong">     → <b>…</b>
#   <em>     / <em class="text-italics">        → <i>…</i>
#   <span style="text-decoration:underline">…</span>  → <u>…</u>
#   <span style="color:…">…</span>              → unwrap (drop wrapper)
#   <span style="font-size:…">…</span>          → unwrap (drop wrapper)
#   <span style="line-height:…">…</span>        → unwrap (drop wrapper)
#   <span style="font-family:…">…</span>        → unwrap (drop wrapper)
#   <span style="filter:Glow(…)…">…</span>      → unwrap (drop wrapper)
#   <span style="filter:shadow(…)…">…</span>    → unwrap (drop wrapper)
#   <span class="abbc3_strike" …>…</span>       → unwrap (drop wrapper)
#   <span class="glow" …>…</span>               → unwrap (drop wrapper)
#   <span class="responsive-hide">…</span>      → unwrap (drop wrapper)
#   <span class="shadow" …>…</span>             → unwrap (drop wrapper)
#   <span class="blur" …>…</span>               → unwrap (drop wrapper)
#   <span class="mention">…</span>              → unwrap (drop wrapper)
#   <span class="fadeEffect">…</span>           → unwrap (drop wrapper)
#   <span dir="rtl">…</span>                    → unwrap (drop wrapper)
# Other <span> flavours (spoiler-title, the s9e mediaembed wrappers, etc.)
# are left alone. Span rewriting uses balanced span-depth tracking so each
# </span> resolves to its matching opener.
campaigncreations_canonicalize_inline_tags() {
  sed -E '
    s#<strong class="text-strong">#<b>#g
    s#<strong>#<b>#g
    s#</strong>#</b>#g
    s#<em class="text-italics">#<i>#g
    s#<em>#<i>#g
    s#</em>#</i>#g
  ' | python3 -c '
import re, sys
text = sys.stdin.read()

U_OPEN    = re.compile(r"<span style=\"text-decoration:underline\">")
COLOR     = re.compile(r"<span style=\"color:[^\"]+\">")
SIZE      = re.compile(r"<span style=\"(?:font-size|line-height):[^\"]+\">")
STRIKE    = re.compile(r"<span\b[^>]*\bclass=\"abbc3_strike\"[^>]*>")
GLOW      = re.compile(r"<span\b[^>]*\bclass=\"glow\"[^>]*>")
UNWRAP    = re.compile(
    r"<span\b[^>]*(?:"
    r"\bclass=\"(?:responsive-hide|shadow|blur|mention|fadeEffect)\b[^\"]*\""
    r"|\bstyle=\"[^\"]*\bfont-family:"
    r"|\bstyle=\"[^\"]*\bfilter:\s*(?:Glow|shadow)\b"
    r"|\bdir=\"rtl\""
    r")[^>]*>"
)
SPAN_OPEN = re.compile(r"<span\b[^>]*>")
SPAN_CLOSE= re.compile(r"</span>")

def next_tag(s, i):
    m = None
    for r in (U_OPEN, COLOR, SIZE, STRIKE, GLOW, UNWRAP, SPAN_OPEN, SPAN_CLOSE):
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
        if k == "U":
            out.append("</u>")
        elif k == "S":
            out.append(mm.group(0))
        # COLOR, SIZE, STRIKE, GLOW and UNWRAP drop the close
    elif kind is U_OPEN:
        stack.append("U")
        out.append("<u>")
    elif kind is COLOR:
        stack.append("C")
    elif kind is SIZE:
        stack.append("Z")
    elif kind is STRIKE:
        stack.append("K")
    elif kind is GLOW:
        stack.append("G")
    elif kind is UNWRAP:
        stack.append("X")
    else:
        stack.append("S")
        out.append(mm.group(0))
sys.stdout.write("".join(out))
'
}

# Strip <a> attributes that GFM cannot represent, applied before pandoc. Pandoc
# keeps an anchor as raw HTML when it carries any of these, so BBVideo links
# (class="bbvideo" target rel) and quoted-post back-links (aria-label
# data-post-id onclick) are reduced to plain href anchors, which pandoc emits
# as ordinary Markdown links. Newer back-links show an icon instead of the
# older "↑" text. It is an <i> with attributes, which
# normalize_underline_to_bold_italic leaves unclosed, turning the rest of the
# post italic and losing the link, so it is swapped for "↑".
campaigncreations_strip_anchor_attrs() {
  LC_ALL=C perl -0pe '
    s{(<a\b[^>]*>)}{ my $t=$1; $t =~ s/\s+(?:class="bbvideo"|target="_blank"|rel="noreferrer"|aria-label="[^"]*"|data-post-id="[^"]*"|onclick="if\(document\.getElementById[^"]*")//g; $t }gse;
    s{<i class="icon fa-arrow-circle-up fa-fw" aria-hidden="true"></i></a>}{↑</a>}g;
  '
}

# Per-post removal of the draggable attribute from twemoji <img> tags,
# applied before pandoc. Like class/width/height (see
# campaigncreations_normalize_img_attrs), it makes pandoc keep the <img> as
# raw HTML instead of emitting ![alt](src).
campaigncreations_strip_img_draggable() {
  local post_id="$1"
  case "$post_id" in
    1870|54717|66544|66604|66839|66971|68955|68987)
      LC_ALL=C perl -0pe 's{(<img\b[^>]*>)}{ my $t=$1; $t =~ s/\s+draggable="[^"]*"//g; $t }gse'
    ;;
    *)  cat ;;
  esac
}

# Per-post protection of literal backslashes, applied before pandoc. Pandoc's
# gfm writer drops a punctuation character that directly follows a backslash
# in text ("File\*.MPQ" becomes "File\\.MPQ"), losing it from the markdown. An
# empty span keeps the two apart and leaves no trace in the output. Tags are
# matched first so backslashes inside attribute values are left alone.
campaigncreations_protect_backslash_punctuation() {
  local post_id="$1"
  case "$post_id" in
    918|1554|1625|4980|5710|9402|9403|9529|9838|9980|10260|10972|10981|10982|10983|10988|\
    14464|14751|17485|18343|18637|18985|19539|19563|20508|23968|26618|26629|28375|30131|\
    33286|33288|33630|33921|34394|36758|37602|44492|45396|46202|50972|55015|59562|61916|\
    62684|64290|66441)
      LC_ALL=C perl -0pe 's{(<[^>]*>)|\\(?=[!-;=?-\@\[-`\{-~])}{ defined $1 ? $1 : "\\<span></span>" }ge'
    ;;
    *)  cat ;;
  esac
}

# Per-post escaping of typed list markers, applied after pandoc. In the listed
# posts "1) foo" / "1. foo" at the start of a line is text the author typed
# between <br>s, but the gfm reader takes it for a real ordered list and
# renumbers or merges it. "1\) foo" keeps the author's own number; fenced code
# is left alone.
campaigncreations_escape_typed_list_markers() {
  local post_id="$1"
  case "$post_id" in
    3945|4980|6785|6829|8050|8725|9226|9812|16689|17045|19393|21184|22619|24561|25170|27015|\
    29036|29276|29362|29709|30797|31206|33286|34402|35259|35284|35568|35656|37602|40410|\
    40448|40457|41760|44907|44950|45105|47272|50266|51783|54830|55468|55575|56078|56205|\
    56306|56696|57902|57916|57956|57976|60516|60587|61040|66373)
      perl -pe '
        if (/^(?:> )*```/) { $fence = !$fence; }
        s/^((?:> ?)*)([0-9]+)([.)])(?=[ \t\xc2])/$1$2\\$3/ unless $fence;
      '
    ;;
    *)  cat ;;
  esac
}

# Per-post removal of escapes inside URL-like link text, applied after pandoc.
# The gfm reader auto-links the bare URL inside "[http://a\_b](...)" before it
# handles the escape, so a literal backslash would show up in the link text.
# The same goes for a bare "www.…" hostname followed by an escaped backtick.
campaigncreations_unescape_url_text() {
  local post_id="$1"
  case "$post_id" in
    5232|5239|6576|6908|7610|13449|13450|13459|13784|15310|15312|19820|21316|21673|23865|\
    29228|29692|29693|43344|45006|48409|52076|55241|55355|56404|56414|56436|56821|57219|\
    60188|61054|61762|62299|64161|64339|65427|66648)
      perl -pe '
        s{\[((?:https?://|www\.)[^\]\n]*)\]\(}{ my $t=$1; $t =~ s/\\([_*~])/$1/g; "[$t](" }ge;
        s{(?<![\[(/])\b((?:https?://|www\.)\S*)}{ my $t=$1; $t =~ s/\\([_*~`])/$1/g; $t }ge;
      '
    ;;
    *)  cat ;;
  esac
}

# Per-post rewrite of literal angle-bracket text, applied after pandoc. The
# author typed text such as "<Actor>", which pandoc escapes as "\<Actor\>";
# that still reads as a stray tag. "&lt;" renders to the same "<" without
# changing the author's text.
campaigncreations_entity_escape_angle_text() {
  local post_id="$1"
  case "$post_id" in
    46162|46337|47378|48636|48966|49297|50401|52414|55313|55651|60372|61643|62258|64788|\
    64789|68654)
      sed -E 's#\\<([A-Za-z/])#\&lt;\1#g'
    ;;
    *)  cat ;;
  esac
}

# Pipeline filter applied after pandoc on each post's markdown. Promotes
# <div class="codebox"> blocks into triple-backtick fenced blocks, then
# rewrites GFM autolinks (<URL> and <email>) to explicit [URL](URL) /
# [email](mailto:email) form so they render as visible link text rather
# than as bare autolinks.
#
# Codeboxes that survived inside a quoted reply (pandoc renders the
# enclosing <blockquote> as "> " prefixes) are handled too: the awk picks
# up the prefix on the opening <div class="codebox"> line and re-emits it
# on every line of the fenced block, so the code stays nested inside the
# blockquote in the output.
#
# A trailing per-post case escapes leading "+ " / "- " on lines for
# posts where the author used those characters as inline punctuation
# rather than as bullet-list markers. The escape ("\+ " / "\- ")
# survives in the markdown source and renders back to literal "+ " /
# "- " in plain text without triggering list parsing.
campaigncreations_post_markdown_fixes() {
  local post_id="$1"
  awk '
    {
      line = $0
      if (match(line, /^> /)) {
        prefix   = "> "
        rest_str = substr(line, 3)
      } else if (line == ">") {
        prefix   = ">"
        rest_str = ""
      } else {
        prefix   = ""
        rest_str = line
      }

      if (!in_cb && rest_str == "<div class=\"codebox\">") {
        cb_prefix = prefix
        print cb_prefix "```"
        in_cb = 1; saw_code = 0; buf = ""
        next
      }
      if (in_cb && rest_str == "</div>") {
        print cb_prefix "```"
        in_cb = 0; buf = ""
        next
      }
      if (in_cb && match(rest_str, /^    /)) {
        saw_code = 1
        printf "%s", buf
        buf = ""
        print cb_prefix substr(rest_str, 5)
        next
      }
      if (in_cb && saw_code) {
        buf = buf cb_prefix "\n"
        next
      }
      if (in_cb) { next }
      print
    }
  ' \
    | sed -E \
        -e 's#<(https?://[^>[:space:]]+)>#[\1](\1)#g' \
        -e 's#<([A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]+)>#[\1](mailto:\1)#g' \
    | { case "$post_id" in
          43751|43754|55872|50708|36612|\
          9137|12906|12928|12941|20288|30890|43271|44867|45241|\
          50183|52992|53857|66905|68773|68774)
            # Posts where leading "+ " / "- " on a line is authorial
            # punctuation (pros/cons bullets, section markers, etc.),
            # not a markdown list. Escape the marker ("\+ " / "\- ")
            # so it renders back to literal "+ " / "- " in plain text
            # without triggering list parsing.
            # The second sed handles the same markers when they appear
            # inside a blockquote (">" prefix), e.g. "> + text".
            sed -E 's/^([+-]) /\\\1 /' \
              | sed -E 's/^(> *)\+ /\1\\+ /'
          ;;
          40418)
            # The respondent only ticked certain poll options, leaving gaps
            # (Q2: 1,2,4; Q3: 1,4,7; Q4: 1,4,6). Pandoc (html→gfm)
            # preserves the original numbers in the markdown, but pandoc
            # (gfm→plain) then re-renders them as a sequential ordered
            # list (1,2,3). Escape the ")" so GFM no longer treats these
            # as ordered-list markers; plain text then outputs the literal
            # numbers (1, 2, 4 etc.), matching what the validator expects
            # from the original HTML.
            sed 's/^\([0-9]*\)) /\1\\) /'
          ;;
          24561)
            # Inside the spoiler blockquote there are three separate 1–6
            # ordered lists (groups: Four Guardians…Darm, Metallus…Razlia,
            # Mad Tea Party…Rhea). The first group's items are already
            # escaped by pandoc (html→gfm) as "1\. Four Guardians", so
            # they render as literal text and stay separate. Groups 2 and 3
            # are unescaped ordered-list items; a blank blockquote line
            # (">   ") between them is not enough to reset the counter in
            # CommonMark, so pandoc (gfm→plain) merges them into items
            # 1–12 (Mad Tea Party becomes 7, etc.). Insert "> ---" between
            # the groups to produce a thematic break that terminates the
            # first list; group 3 then restarts at 1.
            perl -0777 -pe \
              's|(> 6\. Razlia[^\n]*\n)(>[ ]+\n)(> 1\. Mad Tea Party)|$1$2> ---\n$2$3|'
          ;;
          20134)
            # Item 5 in the original HTML has no space between the marker
            # and the text ("5.What Protoss unit…"). Pandoc (html→gfm)
            # preserves this and then (gfm→plain) absorbs it as
            # sub-content of item 4, renumbering item 6 to 5. Insert the
            # missing space so all six items form a single ordered list.
            sed -e 's/^5\.What /5. What /'
          ;;

          12642)
            # The author used a bare "+" as a visual separator between
            # two images. Pandoc (html→gfm) emits it as an empty list
            # item "+  "; pandoc (gfm→plain) then drops the content.
            # Escape it to "\+" so it survives as a literal "+" in
            # plain text and the in-order segment check can find it.
            sed 's/^+[[:space:]]*$/\\+/'
          ;;
          62485|8355|23041)
            # Posts where one or more bare "-" lines appear — used as
            # visual separators (8355, 62485) or as "N/A" placeholders
            # in a structured table (23041). Pandoc (html→gfm) emits
            # each as an empty list item "-  "; pandoc (gfm→plain) then
            # drops the content, causing the in-order segment check to
            # fail when searching for "-". Escape each bare dash to "\-"
            # so it survives as a literal "-" in plain text.
            sed 's/^-[[:space:]]*$/\\-/'
          ;;
          55183)
            # The trailing "--" signature line directly follows a hard
            # break, so the gfm reader would take it as a setext heading
            # underline and drop it. Escape it to keep it as literal text.
            sed 's/^--$/\\-\\-/'
          ;;
          *)
            cat
          ;;
        esac
      } \
    | campaigncreations_escape_typed_list_markers "$post_id" \
    | campaigncreations_unescape_url_text "$post_id" \
    | campaigncreations_entity_escape_angle_text "$post_id"
}

parse_poll() {
  local html="$1"
  local poll_data question total_votes options_json

  poll_data="$(printf '%s' "$html" | LC_ALL=C awk '
    /class="topic_poll"/ { in_poll = 1 }
    in_poll && /class="poll-title"/ {
      if (match($0, /class="poll-title"[^>]*>([^<]+)</, m))
        question = m[1]
    }
    in_poll && /class="poll_total_vote_cnt"/ {
      if (match($0, /class="poll_total_vote_cnt"[^>]*>([0-9]+)</, m))
        total_votes = m[1] + 0
    }
    in_poll && /data-poll-option-id=/ {
      in_row = 1; cur_answer = ""; cur_votes = 0; cur_pct = ""
    }
    in_row && /<dt[^>]*>/ {
      if (match($0, /<dt[^>]*>([^<]*)</, m))
        cur_answer = m[1]
    }
    in_row && /class="pollbar/ {
      if (match($0, /class="pollbar[0-9]+"[^>]*>([0-9]+)</, m))
        cur_votes = m[1] + 0
    }
    in_row && /class="poll_option_percent"/ {
      if (match($0, /class="poll_option_percent"[^>]*>([0-9]+%)</, m))
        cur_pct = m[1]
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", cur_answer)
      if (cur_answer != "") print cur_answer "\x01" cur_votes "\x01" cur_pct
      in_row = 0
    }
    in_poll && /<\/form>/ { in_poll = 0 }
    END {
      if (question != "") print "METADATA\x01" question "\x01" total_votes
    }
  ')"

  question="$(printf '%s' "$poll_data" | grep '^METADATA' | cut -d$'\x01' -f2)"
  [ -z "$question" ] && { echo "null"; return; }
  total_votes="$(printf '%s' "$poll_data" | grep '^METADATA' | cut -d$'\x01' -f3)"

  options_json="$(printf '%s' "$poll_data" | grep -v '^METADATA' | \
    while IFS=$'\x01' read -r answer votes pct; do
      jq -n --arg a "$answer" --argjson v "${votes:-0}" --arg p "$pct" \
        '{answer:$a, votes:$v, percentage:$p}'
    done | jq -s '.')"

  jq -n \
    --arg    q    "$question"         \
    --argjson tv  "${total_votes:-0}" \
    --argjson opts "$options_json"    \
    '{question:$q, total_votes:$tv, options:$opts}'
}

thread_to_json() {
  html="$1"
  thread_id="$2"
  html="$(printf '%s' "$html" | campaigncreations_normalize_text_bytes)"
  title="$(get_thread_title "$html" "$thread_id")"
  poll_json="$(parse_poll "$html")"

  posts_json="$(echo "$html" | LC_ALL=C awk '
    # ── State flags ───────────────────────────────────────────────
    # in_content   : inside <div class="content">, depth-tracked
    # in_signature : inside <div ... class="signature">, depth-tracked

    BEGIN { post_count = 0 }

    # ── New post ──────────────────────────────────────────────────
    match($0, /id="p([0-9]+)" class="post/, m) {
      if (post_id != "") flush_post()
      post_count++
      post_id   = m[1]
      post_num  = post_count
      post_url  = ""; timestamp = ""; timestamp_orig = ""
      author    = ""; author_id = ""; rank = ""; avatar_url = ""; signature = ""
      location  = ""; total_posts = ""
      content   = ""; in_content = 0; content_depth = 0
      in_signature = 0; sig_depth = 0
      edit_count = 0; edit_ts_orig = ""; edit_ts = ""; edit_author = ""; edit_reason = ""
    }

    # ── Avatar ────────────────────────────────────────────────────
    post_id != "" && /class="avatar" src=/ {
      if (avatar_url == "" && match($0, /<img class="avatar" src="([^"]+)"/, m))
        avatar_url = m[1]
    }

    # ── Rank ──────────────────────────────────────────────────────
    post_id != "" && /class="profile-rank"/ {
      if (match($0, /class="profile-rank">([^<]+)</, m))
        rank = m[1]
    }

    # ── Total posts ───────────────────────────────────────────────
    post_id != "" && /class="profile-posts"/ {
      if (match($0, /class="profile-posts"><strong>Posts:<\/strong> ([0-9]+)/, m))
        total_posts = m[1]
    }

    # ── Location ──────────────────────────────────────────────────
    post_id != "" && /profile-phpbb_location/ {
      if (match($0, /profile-phpbb_location[^>]*><strong>Location:<\/strong> (.+)$/, m)) {
        location = m[1]
        sub(/<\/dd>.*$/, "", location)
      }
    }

    # ── Post URL ──────────────────────────────────────────────────
    post_id != "" && /class="unread"/ {
      if (post_url == "" && match($0, /class="unread" href="([^"]+)"/, m))
        post_url = m[1]
    }

    # ── Author, profile ID, timestamps (all on the "by ... time" line) ──
    post_id != "" && /class="username/ && /datetime=/ {
      if (match($0, /class="username[^"]*">([^<]+)<\/a>/, m))
        author = m[1]
      if (match($0, /viewprofile&amp;u=([0-9]+)/, m))
        author_id = m[1]
      if (match($0, /datetime="([^"]+)"/, m))
        timestamp = m[1]
      if (match($0, /<time[^>]*>([^<]+)<\/time>/, m))
        timestamp_orig = m[1]
    }

    # ── Content: open ─────────────────────────────────────────────
    post_id != "" && /class="content"/ && !in_content {
      in_content    = 1
      content_depth = 1
      line = $0
      sub(/^.*class="content">/, "", line)
      content_depth += count_pattern(line, "<div[ >]") - count_pattern(line, "</div>")
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", line)
      if (content_depth <= 0) {
        sub(/<\/div>[^<]*$/, "", line)
        content    = line
        in_content = 0
      } else {
        content = line "\n"
      }
      next
    }

    # ── Content: collect ──────────────────────────────────────────
    in_content {
      line = $0
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", line)
      content_depth += count_pattern(line, "<div[ >]") - count_pattern(line, "</div>")
      if (content_depth <= 0) {
        sub(/<\/div>[^<]*$/, "", line)
        gsub(/^[[:space:]]+|[[:space:]]+$/, "", line)
        if (line != "") content = content line "\n"
        gsub(/([[:space:]]|<br[[:space:]]*\/?>)+$/, "", content)
        in_content = 0
      } else {
        content = content line "\n"
      }
    }

    # ── Edit notice (sibling of content, before next post) ────────
    # The opening <div class="notice"> and the body text live on
    # separate lines, so trigger on the body text directly — that
    # phrase only appears inside the notice div.
    post_id != "" && /Last edited by/ {
      if (match($0, /Last edited by[^<]*<[^>]+>([^<]+)<\/(a|span)>[^<]*on ([A-Za-z]+ [A-Za-z]+ [0-9]+, [0-9]+ [0-9]+:[0-9]+ [ap]m), edited ([0-9]+) time(s)? in total/, m)) {
        edit_author  = m[1]
        edit_ts_orig = m[3]
        edit_count   = m[4] + 0
        edit_ts      = parse_phpbb_timestamp(edit_ts_orig)
      }
    }
    post_id != "" && /Reason:/ && edit_author != "" && edit_reason == "" {
      if (match($0, /Reason: ?([^<]+)</, m)) {
        edit_reason = m[1]
        gsub(/^[[:space:]]+|[[:space:]]+$/, "", edit_reason)
      }
    }

    # ── Signature: open ───────────────────────────────────────────
    post_id != "" && /class="signature"/ && !in_signature {
      in_signature = 1
      sig_depth    = 1
      line = $0
      sub(/^.*class="signature">/, "", line)
      sig_depth += count_pattern(line, "<div[ >]") - count_pattern(line, "</div>")
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", line)
      if (sig_depth <= 0) {
        sub(/<\/div>.*$/, "", line)
        signature    = line
        in_signature = 0
      } else {
        signature = line "\n"
      }
      next
    }

    # ── Signature: collect ────────────────────────────────────────
    in_signature {
      line = $0
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", line)
      sig_depth += count_pattern(line, "<div[ >]") - count_pattern(line, "</div>")
      if (sig_depth <= 0) {
        sub(/<\/div>.*$/, "", line)
        gsub(/^[[:space:]]+|[[:space:]]+$/, "", line)
        if (line != "") signature = signature line
        gsub(/([[:space:]]|<br[[:space:]]*\/?>)+$/, "", signature)
        in_signature = 0
      } else {
        signature = signature line "\n"
      }
    }

    END {
      if (post_id != "") flush_post()
    }

    function flush_post(    safe_content, safe_sig) {
      safe_content = content
      gsub(/\n/, "\x02", safe_content)
      safe_sig = signature
      gsub(/\n/, "\x02", safe_sig)
      print post_id "\x01" post_num "\x01" post_url \
            "\x01" timestamp_orig "\x01" timestamp \
            "\x01" author "\x01" author_id "\x01" rank "\x01" avatar_url "\x01" safe_sig \
            "\x01" location "\x01" total_posts \
            "\x01" safe_content \
            "\x01" edit_count "\x01" edit_ts_orig "\x01" edit_ts "\x01" edit_author "\x01" edit_reason
      post_id = ""
    }

    function parse_phpbb_timestamp(ts,    i, months, month_num, m, mon, day, year, hour, min, ampm) {
      split("Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec", months, " ")
      for (i = 1; i <= 12; i++) month_num[months[i]] = i
      if (!match(ts, /([A-Za-z]+) ([0-9]+), ([0-9]+) ([0-9]+):([0-9]+) ([ap]m)/, m))
        return ""
      mon  = month_num[m[1]]
      day  = m[2] + 0
      year = m[3] + 0
      hour = m[4] + 0
      min  = m[5] + 0
      ampm = m[6]
      if (ampm == "am" && hour == 12) hour = 0
      if (ampm == "pm" && hour != 12) hour += 12
      return sprintf("%04d-%02d-%02dT%02d:%02d:00", year, mon, day, hour, min)
    }

    function count_pattern(str, pat,    n, tmp) {
      n = 0
      tmp = str
      while (match(tmp, pat)) {
        n++
        tmp = substr(tmp, RSTART + RLENGTH)
      }
      return n
    }
  ' | while IFS=$'\x01' read -r post_id post_num post_url timestamp_orig timestamp author author_id rank avatar_url signature location total_posts content edit_count edit_ts_orig edit_ts edit_author edit_reason; do
        content="$(printf '%s' "$content" | tr '\002' '\n')"
        signature="$(printf '%s' "$signature" | tr '\002' '\n')"
        avatar_url="$(campaigncreations_normalize_avatar_url "$avatar_url" "$author_id" "$post_id")"

        attachments_json="$(printf '%s' "$content" | campaigncreations_extract_inline_attachments_json)"

        markdown="$(printf '%s' "$content" \
          | campaigncreations_pre_markdown_fixes "$post_id" \
          | campaigncreations_image_inclusions \
          | campaigncreations_strip_s9e_embeds \
          | campaigncreations_convert_spoilers \
          | campaigncreations_convert_boxed_content \
          | campaigncreations_strip_layout_divs \
          | campaigncreations_strip_inline_attachments \
          | campaigncreations_strip_blockquote_div_wrapper \
          | sed 's/ class="postlink"//g' \
          | campaigncreations_strip_anchor_attrs \
          | campaigncreations_protect_backslash_punctuation "$post_id" \
          | campaigncreations_normalize_schemeless_links \
          | campaigncreations_normalize_img_attrs \
          | campaigncreations_strip_img_draggable "$post_id" \
          | campaigncreations_canonicalize_inline_tags \
          | MARKUP_CONTEXT="post $post_id" normalize_underline_to_bold_italic \
          | pandoc --from=html --to=gfm --wrap=none \
          | campaigncreations_post_markdown_fixes "$post_id")"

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
          --arg location       "$location"        \
          --arg total_posts    "$total_posts"     \
          --rawfile content    "$_cf"             \
          --rawfile markdown   "$_mf"             \
          --arg edit_count     "$edit_count"      \
          --arg edit_ts_orig   "$edit_ts_orig"    \
          --arg edit_ts        "$edit_ts"         \
          --arg edit_author    "$edit_author"     \
          --arg edit_reason    "$edit_reason"     \
          --argjson content_media "$content_media_json" \
          --argjson attachments   "$attachments_json"   \
          '{post: {id:$pid, num:$pnum, url:$purl},
            timestamp: {orig:$timestamp_orig, iso8601:$timestamp},
            author: {name:$author, profile_id:$author_id, rank:$rank, avatar_url:$avatar_url,
                     location:$location, total_posts:$total_posts, signature:$signature},
            content: {orig:$content, markdown:$markdown, images:$content_media.images, links:$content_media.links, attachments:$attachments,
              edited: (if $edit_author != "" then {count: ($edit_count | tonumber), timestamp: {orig: $edit_ts_orig, iso8601: $edit_ts}, editor: $edit_author, reason: (if $edit_reason != "" then $edit_reason else null end)} else null end)}}'

        rm -f "$_cf" "$_mf"
      done \
    | jq -s '.')"

  jq -n \
    --arg    tid   "$thread_id" \
    --arg    title "$title"     \
    --argjson poll "$poll_json" \
    '{thread_id:$tid, title:$title, poll:$poll, posts: input}' <<< "$posts_json"
}
