#!/usr/bin/env bash
set -eu

ROOT_DIR=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
cd "$ROOT_DIR"

. ./lib/common.sh
. ./lib/sync_meta.sh
. ./lib/worklist.sh
. ./lib/process.sh

tmp_dir="$(mktemp -d)"
trap 'rm -rf "$tmp_dir"; worklist_cleanup' EXIT HUP INT TERM

# Stands in for the adapter hook convert_topic_dir dispatches to. STUB_MODE
# picks which of the outcomes a real topic_to_json can produce to simulate.
STUB_MODE="ok"
topic_to_json() {
  case "$STUB_MODE" in
    ok)
      printf 'post 7: WARNING: unclosed <u>; left unchanged\n' >&2
      printf 'post 7: WARNING: directly nested <b> in result\n' >&2
      printf 'post 9: WARNING: <u> crosses <br>/<p> boundary\n' >&2
      printf '{"thread_id": "1", "posts": [{"post": {"id": "7"}}]}\n'
    ;;
    quiet)
      printf '{"thread_id": "1", "posts": [{"post": {"id": "7"}}]}\n'
    ;;
    empty)
      printf '{"thread_id": "1", "posts": []}\n'
    ;;
    fail)
      printf '{"thread_id": "1", "posts": [{"po'
      return 1
    ;;
    together)
      # Succeeds only if the peer topic is being converted at the same time.
      case "$1" in
        *broken*) return 1 ;;
        *-a) peer="${1%-a}-b" ;;
        *)   peer="${1%-b}-a" ;;
      esac
      : > "$1/started"
      for _ in {1..100}; do
        if [ -e "$peer/started" ]; then
          printf '{"thread_id": "1", "posts": [{"post": {"id": "7"}}]}\n'
          return 0
        fi
        sleep 0.05
      done
      return 1
    ;;
  esac
}

# A topic dir holding a sentinel page.json, so "left what was already
# there alone" can be told apart from "never wrote anything".
make_topic_dir() {
  dir="$tmp_dir/$1"
  mkdir -p "$dir"
  printf 'SENTINEL\n' > "$dir/page.json"
  printf '%s' "$dir"
}

queued_dirs() {
  [ -s "$WORKLIST_FILE" ] || return 0
  tr '\0' '\n' < "$WORKLIST_FILE"
}

worklist_init

printf 'test-case: converted topic stores warnings keyed by post id\n'
STUB_MODE="ok"
: > "$WORKLIST_FILE"
dir="$(make_topic_dir topic-ok)"
convert_topic_dir "$dir" "topic 1" > "$tmp_dir/out.txt" 2> "$tmp_dir/err.txt"

[ "$(jq -r '.thread_id' "$dir/page.json")" = "1" ]
[ "$(jq -r '.warnings["7"] | length' "$dir/.metadata")" = "2" ]
[ "$(jq -r '.warnings["7"][0]' "$dir/.metadata")" = "WARNING: unclosed <u>; left unchanged" ]
[ "$(jq -r '.warnings["7"][1]' "$dir/.metadata")" = "WARNING: directly nested <b> in result" ]
[ "$(jq -r '.warnings["9"][0]' "$dir/.metadata")" = "WARNING: <u> crosses <br>/<p> boundary" ]

# The warnings are still echoed through to stderr as the conversion runs.
grep -Fq 'Converting topic 1' "$tmp_dir/out.txt"
grep -Fq 'post 7: WARNING: unclosed <u>; left unchanged' "$tmp_dir/err.txt"

[ "$(queued_dirs)" = "$dir" ]

printf 'test-case: topic without warnings gets no warnings key\n'
STUB_MODE="quiet"
: > "$WORKLIST_FILE"
dir="$(make_topic_dir topic-quiet)"
convert_topic_dir "$dir" "topic 2" > /dev/null 2>&1

[ "$(jq -r '.thread_id' "$dir/page.json")" = "1" ]
[ "$(jq -r 'has("warnings")' "$dir/.metadata")" = "false" ]
[ "$(queued_dirs)" = "$dir" ]

printf 'test-case: failing topic_to_json leaves the existing page.json\n'
STUB_MODE="fail"
: > "$WORKLIST_FILE"
dir="$(make_topic_dir topic-fail)"
rc=0
convert_topic_dir "$dir" "topic 3" > /dev/null 2>&1 || rc=$?

[ "$rc" -eq 1 ]
[ "$(cat "$dir/page.json")" = "SENTINEL" ]
[ -z "$(find "$dir" -name 'page.json.tmp.*')" ]
[ -z "$(queued_dirs)" ]

printf 'test-case: topic with no parseable posts is skipped\n'
STUB_MODE="empty"
: > "$WORKLIST_FILE"
dir="$(make_topic_dir topic-empty)"
rc=0
convert_topic_dir "$dir" "topic 4" > "$tmp_dir/out.txt" 2>&1 || rc=$?

[ "$rc" -eq 1 ]
[ "$(cat "$dir/page.json")" = "SENTINEL" ]
[ -z "$(find "$dir" -name 'page.json.tmp.*')" ]
[ -z "$(queued_dirs)" ]
grep -Fq 'skipping topic: no parseable posts' "$tmp_dir/out.txt"

printf 'test-case: trailing slash on the topic dir is stripped\n'
STUB_MODE="quiet"
: > "$WORKLIST_FILE"
dir="$(make_topic_dir topic-slash)"
convert_topic_dir "$dir/" "topic 5" > /dev/null 2>&1

[ -f "$dir/page.json" ]
[ -f "$dir/.metadata" ]
[ "$(queued_dirs)" = "$dir" ]

printf 'test-case: topics run in parallel and a failed one does not stop the rest\n'
STUB_MODE="together"
export FORUM_JOBS=2
OUTPUT_DIR="$tmp_dir"
: > "$WORKLIST_FILE"
dir_a="$(make_topic_dir par-a)"
dir_b="$(make_topic_dir par-b)"
dir_broken="$(make_topic_dir par-broken)"
dir_last="$(make_topic_dir par-last-a)"
mkdir "$tmp_dir/par-last-b"
: > "$tmp_dir/par-last-b/started"
convert_topic_dirs < <(printf '%s\0' "$dir_a" "$dir_b" "$dir_broken" "$dir_last") > "$tmp_dir/out.txt" 2>&1
jq -e '.posts | length == 1' "$dir_a/page.json" > /dev/null
jq -e '.posts | length == 1' "$dir_b/page.json" > /dev/null
jq -e '.posts | length == 1' "$dir_last/page.json" > /dev/null
grep -Fxq SENTINEL "$dir_broken/page.json"
grep -Fxq 'Converting par-a' "$tmp_dir/out.txt"
[ "$(queued_dirs | wc -l)" -eq 3 ]

echo "convert_topic_dir_test: ok"
