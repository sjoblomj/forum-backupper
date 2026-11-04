#!/usr/bin/env bash
set -eu

ROOT_DIR=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
cd "$ROOT_DIR"

. ./lib/markup.sh

# Run normalize_underline_to_bold_italic on $1, capture stdout and stderr.
# Sets globals out and err for the caller to inspect.
run_norm() {
  local input="$1" label="${2:-test-case}"
  local errfile
  errfile="$(mktemp)"
  out="$(printf '%s' "$input" | MARKUP_CONTEXT="$label" normalize_underline_to_bold_italic 2>"$errfile")"
  err="$(cat "$errfile")"
  rm -f "$errfile"
}

assert_eq() {
  local label="$1" expected="$2" actual="$3"
  if [ "$actual" != "$expected" ]; then
    echo "FAIL [$label]"
    echo "  expected: $expected"
    echo "  actual  : $actual"
    exit 1
  fi
  echo "test-case: $label"
}

assert_no_alert() {
  local label="$1"
  if [ -n "$err" ]; then
    echo "FAIL [$label] expected no alert, got:"
    printf '%s\n' "$err" | sed 's/^/  /'
    exit 1
  fi
}

assert_alert_contains() {
  local label="$1" needle="$2"
  if ! printf '%s' "$err" | grep -F -- "$needle" >/dev/null; then
    echo "FAIL [$label] expected alert containing: $needle"
    echo "  actual alerts: $err"
    exit 1
  fi
}

# ── Rule 1: full-wrap permutations drop the <u> ────────────────────
run_norm '<u><b>text</b></u>'             ; assert_eq 'rule 1: <u><b>x</b></u>'             '<b>text</b>'        "$out" ; assert_no_alert 'rule 1a no alert'
run_norm '<u><i>text</i></u>'             ; assert_eq 'rule 1: <u><i>x</i></u>'             '<i>text</i>'        "$out"
run_norm '<u><b><i>text</i></b></u>'      ; assert_eq 'rule 1: <u><b><i>x</i></b></u>'      '<b><i>text</i></b>' "$out"
run_norm '<b><u>text</u></b>'             ; assert_eq 'rule 1: <b><u>x</u></b>'             '<b>text</b>'        "$out"
run_norm '<i><u>text</u></i>'             ; assert_eq 'rule 1: <i><u>x</u></i>'             '<i>text</i>'        "$out"
run_norm '<i><b><u>text</u></b></i>'      ; assert_eq 'rule 1: <i><b><u>x</u></b></i>'      '<i><b>text</b></i>' "$out"
run_norm '<u> <b>text</b> </u>'           ; assert_eq 'rule 1: whitespace inside <u>'       ' <b>text</b> '      "$out"
# Rebalance fixes cross-closed tags before rule 1 fires.
run_norm '<u><b>text</u></b>'             ; assert_eq 'rule 1: cross-closed <u><b>x</u></b>' '<b>text</b>'       "$out"
run_norm '<b><u>text</b></u>'             ; assert_eq 'rule 1: cross-closed <b><u>x</b></u>' '<b>text</b>'       "$out"

# ── Rule 2 / 3: plain <u> inside <i> / <b> ─────────────────────────
run_norm '<i>text <u>more</u> rest</i>'   ; assert_eq 'rule 2: <i>.. <u>x</u> ..</i>'        '<i>text <b>more</b> rest</i>' "$out"
run_norm '<b>text <u>more</u> rest</b>'   ; assert_eq 'rule 3: <b>.. <u>x</u> ..</b>'        '<b>text <i>more</i> rest</b>' "$out"

# ── Rule 4 / 5: double-wrapped inner emphasis reduces via rule 1 ──
run_norm '<i>text <b><u>more</u></b> rest</i>' ; assert_eq 'rule 4: <i>.. <b><u>x</u></b> ..</i>' '<i>text <b>more</b> rest</i>' "$out"
run_norm '<b>text <i><u>more</u></i> rest</b>' ; assert_eq 'rule 5: <b>.. <i><u>x</u></i> ..</b>' '<b>text <i>more</i> rest</b>' "$out"
run_norm '<i>text <u><b>more</b></u> rest</i>' ; assert_eq 'rule 4: <i>.. <u><b>x</b></u> ..</i>' '<i>text <b>more</b> rest</i>' "$out"
run_norm '<b>text <u><i>more</i></u> rest</b>' ; assert_eq 'rule 5: <b>.. <u><i>x</i></u> ..</b>' '<b>text <i>more</i> rest</b>' "$out"

# ── Rule 6 / 7 / 8: bare <u> (with optional single child kind) ─────
run_norm '<u>text</u>'                     ; assert_eq 'rule 6: bare <u>x</u>'                '<i>text</i>'                  "$out"
run_norm '<u>text <b>more</b> rest</u>'    ; assert_eq 'rule 7: <u>.. <b>x</b> ..</u>'         '<i>text <b>more</b> rest</i>' "$out"
run_norm '<u>text <i>more</i> rest</u>'    ; assert_eq 'rule 8: <u>.. <i>x</i> ..</u>'         '<i>text <b>more</b> rest</i>' "$out"

# ── Rule 9: empty <u> is stripped ─────────────────────────────────
run_norm '<u></u>'                         ; assert_eq 'rule 9: empty <u></u>'                ''   "$out" ; assert_no_alert 'rule 9 no alert'
run_norm '<u>   </u>'                      ; assert_eq 'rule 9: whitespace-only <u>'           ''   "$out"

# ── Rule 10: mixed <b>+<i> children → alert, left unchanged ───────
run_norm '<u>x <b>a</b> y <i>b</i> z</u>' 'r10mix'
assert_eq 'rule 10: mixed b+i children unchanged' '<u>x <b>a</b> y <i>b</i> z</u>' "$out"
assert_alert_contains 'rule 10 alert' 'both <b> and <i> as direct children'

# Pre-existing same-tag nesting in source survives unchanged and alerts.
run_norm '<b>outer <b>inner</b> outer</b>' 'r10pre'
assert_eq 'rule 10: pre-existing nested <b>' '<b>outer <b>inner</b> outer</b>' "$out"
assert_alert_contains 'rule 10 nested-b alert' 'directly nested <b> in result'

# ── Cross-boundary cases ──────────────────────────────────────────
# rule 1 still applies even across <br/> (only removes tags) and alerts.
run_norm '<u><b>line1<br/>line2<br/></b></u>' 'xb_r1'
assert_eq 'cross-boundary rule 1 still drops <u>' '<b>line1<br/>line2<br/></b>' "$out"
assert_alert_contains 'cross-boundary alert (rule 1)' '<u> crosses <br>/<p> boundary'

# without rule 1, cross-boundary <u> is left unchanged + alerted.
run_norm '<u>line1<br/>line2</u>' 'xb_plain'
assert_eq 'cross-boundary plain <u> unchanged' '<u>line1<br/>line2</u>' "$out"
assert_alert_contains 'cross-boundary alert (plain)' '<u> crosses <br>/<p> boundary'

run_norm '<u>a</p><p>b</u>' 'xb_p'
assert_eq 'cross-boundary <p> unchanged' '<u>a</p><p>b</u>' "$out"
assert_alert_contains 'cross-boundary alert (<p>)' '<u> crosses <br>/<p> boundary'

# ── Unclosed <u> ──────────────────────────────────────────────────
run_norm '<u>foo bar baz' 'unclosed'
assert_eq 'unclosed <u> unchanged' '<u>foo bar baz' "$out"
assert_alert_contains 'unclosed alert' 'unclosed <u>'

# ── Nested <u> inside <u> ─────────────────────────────────────────
run_norm '<u>foo <u>bar</u> baz</u>' 'nested_u'
assert_eq 'nested <u> unchanged' '<u>foo <u>bar</u> baz</u>' "$out"
assert_alert_contains 'nested-u alert' 'nested <u> inside <u>'

# ── Mixed content outside an underline is left untouched ──────────
run_norm 'plain <b>bold</b> text'          ; assert_eq 'no <u>: identity'  'plain <b>bold</b> text' "$out" ; assert_no_alert 'no <u>: no alert'

# ── MARKUP_CONTEXT prefixes alerts when set ───────────────────────
run_norm '<u>line1<br/>line2</u>' 'post 42'
assert_alert_contains 'context prefix' 'post 42: WARNING:'

# ── tidy_emphasis_tags ────────────────────────────────────────────
tidy() { printf '%s' "$1" | tidy_emphasis_tags; }
assert_eq 'tidy: cross-closed tags'     '<u><b>x</b></u>'     "$(tidy '<u><b>x</u></b>')"
assert_eq 'tidy: stray closing tag'     'a b'                 "$(tidy 'a</b> b')"
assert_eq 'tidy: nested same tag'       '<b>[Q]</b> x'        "$(tidy '<b>[<b>Q</b>]</b> x')"
assert_eq 'tidy: same tag further up'   '<b>a<i>bc</i></b>'   "$(tidy '<b>a<i>b<b>c</b></i></b>')"
assert_eq 'tidy: leading break'         '<br /><u><b>x</b></u>' "$(tidy '<u><b><br />x</b></u>')"
assert_eq 'tidy: trailing break'        '<b>x</b><br /> y'    "$(tidy '<b>x<br /></b> y')"
assert_eq 'tidy: break-only tag'        '<br />'              "$(tidy '<u><b><br /></b></u>')"
assert_eq 'tidy: inner break stays'     '<b>x<br />y</b>'     "$(tidy '<b>x<br />y</b>')"
assert_eq 'tidy: edge space stays'      '<b> x </b>'          "$(tidy '<b> x </b>')"
assert_eq 'tidy: multibyte text intact' '<b>räksmörgås</b>'   "$(tidy '<b><b>räksmörgås</b></b>')"

# ── split_underline_at_line_breaks ────────────────────────────────
split() { printf '%s' "$1" | split_underline_at_line_breaks; }
assert_eq 'split: plain'             '<u>a</u><br /><u>b</u>'                 "$(split '<u>a<br />b</u>')"
assert_eq 'split: reopens inner tag' '<u><b>a</b></u><br /><u><b>b</b></u>'   "$(split '<u><b>a<br />b</b></u>')"
assert_eq 'split: keeps outer tag'   '<b><u>a</u><br /><u>b</u></b>'          "$(split '<b><u>a<br />b</u></b>')"
assert_eq 'split: drops empty line'  '<u>a</u><br /><br /><u>b</u>'           "$(split '<u>a<br /><br />b</u>')"
assert_eq 'split: break outside <u>' '<b>a<br />b</b><br /><u>c</u>'          "$(split '<b>a<br />b</b><br /><u>c</u>')"

run_norm "$(split '<u>a<br />b</u>')" 'split_then_norm'
assert_eq 'split then normalize' '<i>a</i><br /><i>b</i>' "$out"
assert_no_alert 'split then normalize: no alert'

# ── unescape_html_tag_quotes ──────────────────────────────────────
. ./lib/common.sh
unescape() { printf '%s' "$1" | unescape_html_tag_quotes; }
assert_eq 'unescape: all levels' '<img src="x" alt="y">'  "$(unescape '<img src=\\"x\\\" alt=\"y\">')"
assert_eq 'unescape: stray'      '<a href="x" t="y">z</a>' "$(unescape '<a href="x\" t="y">z</a>')"
assert_eq 'unescape: single'     "<span style='c'>"       "$(unescape "<span style=\\'c\\'>")"
assert_eq 'unescape: text stays' '<b>say \"hi\"</b>'      "$(unescape '<b>say \"hi\"</b>')"

# ── strip_link_image_attrs ────────────────────────────────────────
strip_attrs() { printf '%s' "$1" | strip_link_image_attrs; }
assert_eq 'attrs: <a> keeps href'    '<a href="u">t</a>'  "$(strip_attrs '<a style="x:y" target="_blank" href="u" class="c">t</a>')"
assert_eq 'attrs: <a> keeps title'   '<a href="u" title="T">t</a>' "$(strip_attrs '<a href="u" title="T" rel="r">t</a>')"
assert_eq 'attrs: <img> keeps alt'   '<img src="u" alt="A" title="T" />' "$(strip_attrs '<img src="u" alt="A" title="T" style="x:y" onclick="f(1)" id="i">')"
assert_eq 'attrs: single quotes'     "<a href='u'>t</a>"  "$(strip_attrs "<a style='x' href='u'>t</a>")"
assert_eq 'attrs: > inside value'    '<a href="u">t</a>'  "$(strip_attrs '<a onclick="a>b" href="u">t</a>')"
assert_eq 'attrs: href with = and &' '<a href="u?a=1&amp;b=2">t</a>' "$(strip_attrs '<a style="s" href="u?a=1&amp;b=2">t</a>')"
assert_eq 'attrs: no href left'      '<a>t</a>'           "$(strip_attrs '<a target="_blank">t</a>')"
assert_eq 'attrs: other tags stay'   '<abbr class="c">t</abbr><div id="d"></div>' "$(strip_attrs '<abbr class="c">t</abbr><div id="d"></div>')"

echo "markup_test: ok"
