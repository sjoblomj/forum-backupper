#!/usr/bin/env bash
set -eu

ROOT_DIR=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
cd "$ROOT_DIR"

. ./validators/html_to_markdown.sh

assert_passes() {
  local html_file="$1"
  local markdown_file="$2"
  validate_html_to_markdown_files "$html_file" "$markdown_file" "test-case"
}

assert_fails() {
  local html_file="$1"
  local markdown_file="$2"
  if validate_html_to_markdown_files "$html_file" "$markdown_file" "test-case"; then
    echo "Expected validation to fail" >&2
    exit 1
  fi
}

assert_fails_with_output() {
  local html_file="$1"
  local markdown_file="$2"
  shift 2
  local output=""
  if output="$(validate_html_to_markdown_files "$html_file" "$markdown_file" "test-case" 2>&1)"; then
    echo "Expected validation to fail" >&2
    exit 1
  fi
  for expected in "$@"; do
    printf '%s' "$output" | grep -F -- "$expected" >/dev/null || {
      echo "Expected failure output to contain: $expected" >&2
      echo "Actual output: $output" >&2
      exit 1
    }
  done
}

tmp_dir="$(mktemp -d)"
trap 'rm -rf "$tmp_dir"' EXIT HUP INT TERM

cat > "$tmp_dir/source.html" <<'EOF'
<p>Hello <strong>world</strong> &amp; universe.</p><p>[ESC]</p>
EOF

cat > "$tmp_dir/valid.md" <<'EOF'
Hello **world** & universe.

\[ESC\]
EOF
assert_passes "$tmp_dir/source.html" "$tmp_dir/valid.md"

: > "$tmp_dir/empty.md"
assert_fails "$tmp_dir/source.html" "$tmp_dir/empty.md"

cat > "$tmp_dir/html.md" <<'EOF'
Hello <div>world</div>
EOF
assert_fails "$tmp_dir/source.html" "$tmp_dir/html.md"

cat > "$tmp_dir/missing.md" <<'EOF'
Hello world.
EOF
assert_fails "$tmp_dir/source.html" "$tmp_dir/missing.md"

cat > "$tmp_dir/source-with-urls.html" <<'EOF'
<p><a href="https://example.com/page?x=1&amp;y=2">Example</a></p><p><img src="https://example.com/image.png" alt="Example image" /></p>
EOF

cat > "$tmp_dir/urls-valid.md" <<'EOF'
[Example](https://example.com/page?x=1&y=2)

![Example image](https://example.com/image.png)
EOF
assert_passes "$tmp_dir/source-with-urls.html" "$tmp_dir/urls-valid.md"

cat > "$tmp_dir/missing-link-url.md" <<'EOF'
[Example](https://example.com/other)

![Example image](https://example.com/image.png)
EOF
assert_fails "$tmp_dir/source-with-urls.html" "$tmp_dir/missing-link-url.md"

cat > "$tmp_dir/missing-image-url.md" <<'EOF'
[Example](https://example.com/page?x=1&y=2)

![Example image](https://example.com/other-image.png)
EOF
assert_fails "$tmp_dir/source-with-urls.html" "$tmp_dir/missing-image-url.md"

cat > "$tmp_dir/missing-both-urls.md" <<'EOF'
[Example](https://example.com/other)

![Example image](https://example.com/other-image.png)
EOF
assert_fails_with_output \
  "$tmp_dir/source-with-urls.html" \
  "$tmp_dir/missing-both-urls.md" \
  "markdown is missing image URLs: 'https://example.com/image.png'" \
  "markdown is missing link URLs: 'https://example.com/page?x=1&y=2'"

cat > "$tmp_dir/source-with-space-urls.html" <<'EOF'
<p><a href="http://example.com/?map=classic/Plains of snow.pud">Plains of snow</a></p><p><img src="http://example.com/img dir/pic 1.png" alt="pic" /></p>
EOF

cat > "$tmp_dir/space-urls-encoded.md" <<'EOF'
[Plains of snow](http://example.com/?map=classic/Plains%20of%20snow.pud)

![pic](http://example.com/img%20dir/pic%201.png)
EOF
assert_passes "$tmp_dir/source-with-space-urls.html" "$tmp_dir/space-urls-encoded.md"

cat > "$tmp_dir/source-with-brace-urls.html" <<'EOF'
<p><a href="http://example.com/p?player2={dbc}moonrocks">http://example.com/p?player2={dbc}moonrocks</a></p>
EOF

cat > "$tmp_dir/brace-urls-encoded.md" <<'EOF'
[http://example.com/p?player2=%7Bdbc%7Dmoonrocks](http://example.com/p?player2=%7Bdbc%7Dmoonrocks)
EOF
assert_passes "$tmp_dir/source-with-brace-urls.html" "$tmp_dir/brace-urls-encoded.md"

cat > "$tmp_dir/source-with-setext.html" <<'EOF'
<blockquote>Warcraft 2 Combat Edition<br />-------------------------<br />update in version 4.6</blockquote>
EOF

cat > "$tmp_dir/setext-absorbed.md" <<'EOF'
> ## Warcraft 2 Combat Edition
>
> update in version 4.6
EOF
assert_passes "$tmp_dir/source-with-setext.html" "$tmp_dir/setext-absorbed.md"

write_page_json() {
  local orig="$1"
  local markdown="$2"
  jq -n --arg orig "$orig" --arg markdown "$markdown" \
    '{posts: [{post: {id: "7"}, content: {orig: $orig, markdown: $markdown}}]}' \
    > "$tmp_dir/page.json"
}

get_metadata_path() { printf '%s/.metadata' "$1"; }

# Without an override, empty posts and pages with no posts fail.
write_page_json "" ""
if validate_page_json_file "$tmp_dir/page.json" 2>/dev/null; then
  echo "Expected an empty post to fail without an override" >&2
  exit 1
fi
echo '{"posts": []}' > "$tmp_dir/page.json"
if validate_page_json_file "$tmp_dir/page.json" 2>/dev/null; then
  echo "Expected a page with no posts to fail without an override" >&2
  exit 1
fi

validator_post_may_be_empty() { [ "$1" = "7" ]; }
validator_page_may_have_no_posts() { [ "$1" = "$tmp_dir/page.json" ]; }

# With an override, both pass.
write_page_json "" ""
validate_page_json_file "$tmp_dir/page.json"
echo '{"posts": []}' > "$tmp_dir/page.json"
validate_page_json_file "$tmp_dir/page.json"

# The empty-post override must not hide content lost by the converter.
write_page_json "<p>Lost text</p>" ""
if validate_page_json_file "$tmp_dir/page.json" 2>/dev/null; then
  echo "Expected a post with HTML but no markdown to fail despite the override" >&2
  exit 1
fi

echo "html_to_markdown_validator_test: ok"