#!/usr/bin/env bash
# Tests lib/pandoc_breaks.lua, through the pandoc CLI and through
# lib/pandoc_worker.lua (which must give the same output), and the line-break
# handling of close_blockquote_before_reply.
set -eu

ROOT_DIR=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
cd "$ROOT_DIR"

. ./lib/common.sh
. ./lib/markup.sh

assert_eq() {
  local label="$1" expected="$2" actual="$3"
  if [ "$actual" != "$expected" ]; then
    echo "FAIL [$label]"
    echo "  expected: $(printf '%q' "$expected")"
    echo "  actual  : $(printf '%q' "$actual")"
    exit 1
  fi
  echo "test-case: $label"
}

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

coproc WORKER { TMPDIR="$TMP_DIR" pandoc lua ./lib/pandoc_worker.lua 2>/dev/null; }

via_worker() {
  local status
  printf '%s' "$1" > "$TMP_DIR/in"
  printf 'html\tgfm-raw_html\t%s\t%s\n' "$TMP_DIR/in" "$TMP_DIR/out" >&"${WORKER[1]}"
  IFS= read -r status <&"${WORKER[0]}"
  [ "$status" = "OK" ] || { echo "FAIL worker answered $status"; exit 1; }
  cat "$TMP_DIR/out"
}

# Checks the CLI and the worker against $2, for html $3.
check() {
  local label="$1" expected="$2" html="$3"
  assert_eq "$label (cli)" "$expected" "$(printf '%s' "$html" | pandoc_cli html gfm-raw_html)"
  assert_eq "$label (worker)" "$expected" "$(via_worker "$html")"
}

nl=$'\n'

check 'leading and trailing breaks dropped' 'jxfjjffj' $'\n<br>jxfjjffj<br>\n<br>'
check 'single break kept'                   "a\\${nl}b" 'a<br>b'
check 'double break is a paragraph break'   "a${nl}${nl}b" 'a<br><br>b'
check 'triple break is a paragraph break'   "a${nl}${nl}b\\${nl}c" $'a<br>  <br>\n<br>b<br>c'
check 'empty paragraph dropped'             "x${nl}${nl}y" '<p>x<br></p><p><br></p><p>y</p>'
check 'break out of end of bold'            "**bold**\\${nl}after" '<b>bold<br></b>after'
check 'break out of start of italic'        "before\\${nl}*it*" 'before<i><br>it</i>'
check 'breaks out of nested emphasis'       "***x***\\${nl}y" '<i><b><br> x <br></b></i>y'
check 'break out of underline'              "*u*${nl}${nl}z" '<u>u<br><br></u>z'
check 'emphasis of only a break dropped'    "a\\${nl}b" 'a<b><br></b>b'
check 'emphasis split at paragraph break'  "*a*${nl}${nl}*b\\${nl}c*" '<i>a<br><br>b<br>c</i>'
check 'nested emphasis split'               "***a***${nl}${nl}***b***" '<i><b>a<br><br>b</b></i>'
check 'emphasis split in a blockquote'      "> **a**${nl}>${nl}> **b**" '<blockquote><b>a<br><br>b<br></b></blockquote>'
check 'hoisted break joins a following one' "**x**${nl}${nl}y" '<b>x<br></b><br>y'
check 'list item split into paragraphs'     "- c${nl}${nl}  d${nl}${nl}- e" '<ul><li>c<br><br>d</li><li>e</li></ul>'
check 'blockquote split and trimmed'        "> q${nl}>${nl}> r" '<blockquote>q<br><br>r<br></blockquote>'
check 'table cell trimmed, not split'       "|     |${nl}|-----|${nl}| h   |${nl}| x   |" '<table><tr><td>h</td></tr><tr><td><br>x<br><br></td></tr></table>'
check 'heading trimmed'                     '## T' '<h2>T<br></h2>'
check 'literal backslash untouched'         "a\\\\${nl}${nl}b" 'a\<br><br>b'

blockquote() { printf '%s' "$1" | close_blockquote_before_reply; }
assert_eq 'quote: break dropped before reply' "> a${nl}${nl}reply" "$(blockquote "> a\\${nl}reply")"
assert_eq 'quote: break dropped before quote' "plain${nl}> q"       "$(blockquote "plain\\${nl}> q")"
assert_eq 'quote: escaped backslash kept'     "> a\\\\${nl}${nl}r"  "$(blockquote "> a\\\\${nl}r")"
assert_eq 'quote: break inside quote kept'    "> a\\${nl}> b"       "$(blockquote "> a\\${nl}> b")"

echo "pandoc_breaks_test: ok"
