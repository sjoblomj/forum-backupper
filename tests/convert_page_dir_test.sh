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

fail() { printf 'FAIL: %s\n' "$1" >&2; exit 1; }

# Stands in for the adapter, with the pandoc_convert at the middle of a pipeline
# inside a command substitution, as in the real converters.
thread_to_json() {
  local markdown
  printf 'post 1: WARNING: from the stub\n' >&2
  markdown="$(printf 'text' | pandoc_convert html gfm | cat)"
  jq -n --arg m "$markdown" '{posts: [{content: {markdown: $m}}]}'
}

# A stand-in for the pandoc CLI.
mkdir "$tmp_dir/bin"
PATH="$tmp_dir/bin:$PATH"
fake_pandoc() {
  printf '#!/bin/sh\n%s\n' "$1" > "$tmp_dir/bin/pandoc"
  chmod +x "$tmp_dir/bin/pandoc"
}

new_page_dir() {
  local dir="$tmp_dir/$1/7 - thread/1"
  mkdir -p "$dir"
  printf '<html></html>\n' > "$dir/page.html"
  printf '{"sentinel": true}\n' > "$dir/page.json"
  printf '{"warnings": {"unknown": ["old warning"]}}\n' > "$dir/.metadata"
  printf '%s' "$dir"
}

assert_untouched() {
  [ "$(cat "$1/page.json")" = '{"sentinel": true}' ] || fail "$2: page.json was changed"
  [ "$(jq -r '.warnings.unknown[0]' "$1/.metadata")" = "old warning" ] || fail "$2: warnings were changed"
  [ -z "$(find "$1" -name 'page.json.tmp.*')" ] || fail "$2: temp file left behind"
}

worklist_init

# A successful conversion replaces page.json and the warnings.
fake_pandoc 'cat'
dir="$(new_page_dir ok)"
convert_page_dir "$dir" >/dev/null 2>&1
[ "$(jq -r '.posts[0].content.markdown' "$dir/page.json")" = "text" ] || fail "ok: wrong page.json"
[ -z "$(find "$dir" -name 'page.json.tmp.*')" ] || fail "ok: temp file left behind"
jq -r '.warnings | tostring' "$dir/.metadata" | grep -q 'from the stub' || fail "ok: warnings not saved"
[ "$(tr -cd '\0' < "$WORKLIST_FILE" | wc -c)" -eq 1 ] || fail "ok: page not queued"

# A failing pandoc CLI leaves everything alone, though the pipeline hides it.
: > "$WORKLIST_FILE"
fake_pandoc 'cat >/dev/null; exit 92'
dir="$(new_page_dir cli-fail)"
rc=0; ( convert_page_dir "$dir" ) >/dev/null 2>&1 || rc=$?
[ "$rc" -ne 0 ] || fail "cli-fail: reported success"
assert_untouched "$dir" "cli-fail"
[ ! -s "$WORKLIST_FILE" ] || fail "cli-fail: page was queued"

# So does a pool directory that has disappeared, without any wait for a worker.
fake_pandoc 'cat'
dir="$(new_page_dir pool-gone)"
rc=0
( PANDOC_POOL_DIR="$tmp_dir/no-such-pool" PANDOC_SLOT=0 timeout 20 bash -c '
    set -eu
    . ./lib/common.sh; . ./lib/sync_meta.sh; . ./lib/worklist.sh; . ./lib/process.sh
    WORKLIST_FILE="$(mktemp)"
    thread_to_json() {
      local markdown
      markdown="$(printf "text" | pandoc_convert html gfm | cat)"
      jq -n --arg m "$markdown" "{posts: [{content: {markdown: \$m}}]}"
    }
    convert_page_dir "$1"
  ' _ "$dir" ) >/dev/null 2>"$tmp_dir/err" || rc=$?
[ "$rc" -eq 1 ] || fail "pool-gone: expected exit 1, got $rc"
assert_untouched "$dir" "pool-gone"
grep -q 'pool directory is gone' "$tmp_dir/err" || fail "pool-gone: no clear message"
if grep -q 'No such file' "$tmp_dir/err"; then fail "pool-gone: raw shell errors"; fi

# A failed thread_to_json is also caught when the caller tests the status, which
# turns errexit off (the sync path, via worklist_for_each_page_dir).
thread_to_json() { printf '{"partial'; return 3; }
dir="$(new_page_dir stub-fail)"
convert_page_dir "$dir" >/dev/null 2>&1 && fail "stub-fail: reported success"
assert_untouched "$dir" "stub-fail"

# Stopping the run stops the jobs, including the pipelines inside them. Started
# from Python to get SIGINT back: bash ignores it in its background jobs.
cat > "$tmp_dir/run.sh" <<'SCRIPT'
#!/usr/bin/env bash
set -eu
. ./lib/common.sh
export FORUM_JOBS=2
pandoc_pool_start
trap 'pandoc_pool_stop' EXIT
printf '%s\n' "$PANDOC_POOL_DIR" > "$1/pool"
job() {
  : | { while :; do sleep 0.1; date +%s%N > "$OUT/alive"; done; } | cat
}
export OUT="$1"
list="$(mktemp -p "$PANDOC_POOL_DIR")"
printf 'a\0b\0' > "$list"
parallel_for_each job "$list" stop
SCRIPT
for sig in INT TERM; do
  out="$tmp_dir/stop-$sig"
  mkdir "$out"
  python3 -I -c '
import signal, subprocess, sys, time
sig, script, out = getattr(signal, "SIG" + sys.argv[1]), sys.argv[2], sys.argv[3]
proc = subprocess.Popen(["bash", script, out],
                        preexec_fn=lambda: signal.signal(signal.SIGINT, signal.SIG_DFL))
time.sleep(1.5)
proc.send_signal(sig)
proc.wait(timeout=20)
' "$sig" "$tmp_dir/run.sh" "$out" || fail "stop-$sig: run did not exit"
  [ -s "$out/alive" ] || fail "stop-$sig: jobs never ran"
  [ ! -e "$(cat "$out/pool")" ] || fail "stop-$sig: pool directory left behind"
  before="$(cat "$out/alive")"
  sleep 0.5
  [ "$(cat "$out/alive")" = "$before" ] || fail "stop-$sig: a job is still running"
done

printf 'convert_page_dir tests passed\n'
