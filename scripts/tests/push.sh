#!/bin/sh
# Test scripts/push.sh against a local bare remote with a stub pre-push hook.
set -u

here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
source_root=$(CDPATH= cd -- "$here/../.." && pwd)

tmp=$(mktemp -d "${TMPDIR:-/tmp}/tla-push.XXXXXX") || exit 1
cleanup() {
  rm -rf "$tmp"
}
trap cleanup EXIT INT TERM

passed=0
failed=0
ok() {
  passed=$((passed + 1))
  printf 'ok - %s\n' "$1"
}
not_ok() {
  failed=$((failed + 1))
  printf 'not ok - %s\n' "$1" >&2
  if [ -n "${2:-}" ]; then
    printf '  %s\n' "$2" >&2
  fi
}

remote="$tmp/remote.git"
repo="$tmp/repo"
other="$tmp/other"
hooks="$tmp/hooks"
calls="$tmp/calls.log"
counter="$tmp/counter"

git init -q --bare "$remote"
git clone -q "$remote" "$repo" 2>/dev/null
git -C "$repo" checkout -q -b main
git -C "$repo" config user.name "Ralph Bibera"
git -C "$repo" config user.email "git@ralphbibera.com"
printf 'base\n' > "$repo/file.txt"
mkdir -p "$repo/scripts"
printf 'exit 0\n' > "$repo/scripts/regression.sh"
git -C "$repo" add file.txt scripts/regression.sh
git -C "$repo" commit -q -m "chore: initial"
git -C "$repo" push -q origin main
git -C "$remote" symbolic-ref HEAD refs/heads/main
git clone -q "$remote" "$other" 2>/dev/null
git -C "$other" config user.name "Ralph Bibera"
git -C "$other" config user.email "git@ralphbibera.com"
git -C "$repo" remote set-url origin https://github.com/ralphbibera/tla-swift.git
git -C "$repo" config url."$remote".insteadOf https://github.com/ralphbibera/tla-swift.git
git -C "$other" remote set-url origin https://github.com/ralphbibera/tla-swift.git
git -C "$other" config url."$remote".insteadOf https://github.com/ralphbibera/tla-swift.git

mkdir -p "$hooks"
cat > "$hooks/pre-push" <<'HOOK'
#!/bin/sh
printf 'call\n' >> "$PUSH_CALLS"
if [ -n "${PUSH_SLEEP:-}" ]; then
  sleep "$PUSH_SLEEP"
fi
if [ -n "${PUSH_FAIL:-}" ]; then
  printf '%s\n' "$PUSH_FAIL" >&2
  exit 1
fi
if [ -n "${PUSH_RACE_ONCE:-}" ] && [ ! -f "$PUSH_RACE_ONCE" ]; then
  : > "$PUSH_RACE_ONCE"
  printf 'race\n' > "$PUSH_OTHER/race.txt"
  git -C "$PUSH_OTHER" add race.txt
  git -C "$PUSH_OTHER" commit -q -m "chore: race"
  git -C "$PUSH_OTHER" push -q --no-verify origin main
fi
if [ -n "${PUSH_RACE_ALWAYS:-}" ]; then
  n=$(cat "$PUSH_COUNTER" 2>/dev/null || echo 0)
  n=$((n + 1))
  printf '%s\n' "$n" > "$PUSH_COUNTER"
  printf 'race %s\n' "$n" > "$PUSH_OTHER/race$n.txt"
  git -C "$PUSH_OTHER" add "race$n.txt"
  git -C "$PUSH_OTHER" commit -q -m "chore: race $n"
  git -C "$PUSH_OTHER" push -q --no-verify origin main
fi
exit 0
HOOK
chmod +x "$hooks/pre-push"
git -C "$repo" config core.hooksPath "$hooks"
: > "$calls"

stub="$tmp/bin"
mkdir -p "$stub"
cat > "$stub/swift" <<'STUB'
#!/bin/sh
exit 0
STUB
cat > "$stub/gh" <<'STUB'
#!/bin/sh
printf 'gh %s\n' "$*" >> "$PUSH_CALLS"
expr=
prev=
for arg in "$@"; do
  if [ "$prev" = "--jq" ]; then
    expr=$arg
  fi
  prev=$arg
done
if [ "$1" = api ]; then
  if [ -n "${GH_JOBS_JSON:-}" ]; then
    printf '%s\n' "$GH_JOBS_JSON" | jq -r "$expr"
  elif [ "${GH_CONCLUSION:-}" = failure ]; then
    printf '%s\n' 'check: failure'
  fi
  exit 0
fi
if [ -n "${GH_RUNS_JSON:-}" ]; then
  printf '%s\n' "$GH_RUNS_JSON" | jq -r "$expr"
  exit 0
fi
printf '1 completed %s\n' "${GH_CONCLUSION:-success}"
STUB
chmod +x "$stub/swift" "$stub/gh"

run_push() {
  (cd "$repo" && env PATH="$stub:$PATH" PUSH_CALLS="$calls" PUSH_OTHER="$other" "$@" sh "$source_root/scripts/push.sh") 2>&1
}

resync() {
  git -C "$repo" rebase --abort >/dev/null 2>&1 || true
  git -C "$repo" fetch -q origin
  git -C "$repo" reset -q --hard origin/main
  git -C "$repo" clean -q -fd
  git -C "$other" fetch -q origin
  git -C "$other" reset -q --hard origin/main
  git -C "$other" clean -q -fd
  : > "$calls"
  rm -f "$counter"
}

call_count() {
  grep -c '^call$' "$calls" | tr -d ' '
}

printf 'dirty\n' > "$repo/dirty.txt"
out=$(run_push)
rc=$?
if [ "$rc" -ne 0 ] && printf '%s' "$out" | grep -q 'dirty' && [ "$(call_count)" = 0 ]; then
  ok "refuses a dirty working tree before pushing"
else
  not_ok "refuses a dirty working tree before pushing" "status=$rc calls=$(call_count) output=$out"
fi
rm -f "$repo/dirty.txt"

git -C "$repo" config --unset core.hooksPath
out=$(run_push)
rc=$?
if [ "$rc" -ne 0 ] && printf '%s' "$out" | grep -q 'hooks are not active' && [ "$(call_count)" = 0 ]; then
  ok "refuses to push when the git hooks are not active"
else
  not_ok "refuses to push when the git hooks are not active" "status=$rc calls=$(call_count) output=$out"
fi
git -C "$repo" config core.hooksPath "$hooks"

resync
printf 'local\n' > "$repo/local.txt"
git -C "$repo" add local.txt
git -C "$repo" commit -q -m "chore: local change"
before=$(git -C "$remote" rev-parse main)
out=$(run_push PUSH_FAIL="push check: swift build --build-tests failed")
rc=$?
after=$(git -C "$remote" rev-parse main)
if [ "$rc" -ne 0 ] && printf '%s' "$out" | grep -q 'check, build, or test failed' &&
  [ "$before" = "$after" ] && [ "$(call_count)" = 1 ]; then
  ok "stops after one attempt when the pre-push check fails"
else
  not_ok "stops after one attempt when the pre-push check fails" "status=$rc calls=$(call_count) output=$out"
fi

resync
printf 'remote\n' > "$other/conflict.txt"
git -C "$other" add conflict.txt
git -C "$other" commit -q -m "chore: remote side"
git -C "$other" push -q origin main
printf 'local\n' > "$repo/conflict.txt"
git -C "$repo" add conflict.txt
git -C "$repo" commit -q -m "chore: local side"
before=$(git -C "$remote" rev-parse main)
out=$(run_push)
rc=$?
after=$(git -C "$remote" rev-parse main)
if [ "$rc" -ne 0 ] && printf '%s' "$out" | grep -q 'conflict' &&
  [ ! -d "$repo/.git/rebase-merge" ] && [ ! -d "$repo/.git/rebase-apply" ] &&
  [ "$before" = "$after" ]; then
  ok "stops after aborting on a rebase conflict"
else
  not_ok "stops after aborting on a rebase conflict" "status=$rc output=$out"
fi

resync
printf 'local\n' > "$repo/race-local.txt"
git -C "$repo" add race-local.txt
git -C "$repo" commit -q -m "chore: local race"
marker="$tmp/race-once"
rm -f "$marker"
out=$(run_push PUSH_RACE_ONCE="$marker")
rc=$?
files=$(git -C "$remote" ls-tree -r --name-only main)
if [ "$rc" -eq 0 ] && printf '%s' "$out" | grep -q 'retrying' &&
  printf '%s' "$files" | grep -q 'race-local.txt' && printf '%s' "$files" | grep -q 'race.txt' &&
  [ "$(call_count)" -ge 2 ]; then
  ok "fetches, rebases, and retries when origin/main moved"
else
  not_ok "fetches, rebases, and retries when origin/main moved" "status=$rc calls=$(call_count) output=$out"
fi

resync
printf 'local\n' > "$repo/always-local.txt"
git -C "$repo" add always-local.txt
git -C "$repo" commit -q -m "chore: local always"
out=$(run_push PUSH_RACE_ALWAYS=1 PUSH_COUNTER="$counter")
rc=$?
files=$(git -C "$remote" ls-tree -r --name-only main)
if [ "$rc" -ne 0 ] && printf '%s' "$out" | grep -q '15 attempts' &&
  [ "$(call_count)" = 15 ] && ! printf '%s' "$files" | grep -q 'always-local.txt'; then
  ok "gives up after 15 attempts while origin/main keeps moving"
else
  not_ok "gives up after 15 attempts while origin/main keeps moving" "status=$rc calls=$(call_count) output=$out"
fi

if grep -Eq -- '--force|--no-verify' "$source_root/scripts/push.sh"; then
  not_ok "push.sh neither forces nor bypasses hooks"
else
  ok "push.sh neither forces nor bypasses hooks"
fi

resync
printf 'local\n' > "$repo/red-main.txt"
git -C "$repo" add red-main.txt
git -C "$repo" commit -q -m "chore: red main commit"
before=$(git -C "$remote" rev-parse main)
out=$(run_push GH_CONCLUSION=failure)
rc=$?
after=$(git -C "$remote" rev-parse main)
if [ "$rc" -ne 0 ] && printf '%s' "$out" | grep -q 'main CI is red' &&
  [ "$before" = "$after" ]; then
  ok "refuses a push while main CI is red"
else
  not_ok "refuses a push while main CI is red" "status=$rc output=$out"
fi
out=$(run_push GH_CONCLUSION=failure TLA_FIX_MAIN=1)
rc=$?
if [ "$rc" -eq 0 ]; then
  ok "allows a main repair when TLA_FIX_MAIN is set"
else
  not_ok "allows a main repair when TLA_FIX_MAIN is set" "status=$rc output=$out"
fi

resync
printf 'local\n' > "$repo/cancelled-runs.txt"
git -C "$repo" add cancelled-runs.txt
git -C "$repo" commit -q -m "chore: cancelled run commit"
before=$(git -C "$remote" rev-parse main)
out=$(run_push GH_RUNS_JSON='[{"databaseId":7,"status":"completed","conclusion":"cancelled"},{"databaseId":6,"status":"completed","conclusion":"success"}]' GH_JOBS_JSON='{"jobs":[{"name":"Documentation examples","conclusion":"cancelled"}]}')
rc=$?
after=$(git -C "$remote" rev-parse main)
if [ "$rc" -ne 0 ] && printf '%s' "$out" | grep -q 'main CI is red' &&
  [ "$before" = "$after" ]; then
  ok "treats a cancelled job as a red main"
else
  not_ok "treats a cancelled job as a red main" "status=$rc output=$out"
fi
out=$(run_push GH_RUNS_JSON='[{"databaseId":8,"status":"completed","conclusion":"success"},{"databaseId":7,"status":"completed","conclusion":"failure"}]' GH_JOBS_JSON='{"jobs":[{"name":"Linux Swift 6.0","conclusion":"success"}]}')
rc=$?
after=$(git -C "$remote" rev-parse main)
if [ "$rc" -eq 0 ] && [ "$before" != "$after" ]; then
  ok "uses the newest completed run when main is green"
else
  not_ok "uses the newest completed run when main is green" "status=$rc output=$out"
fi
resync
printf 'local\n' > "$repo/superseded-runs.txt"
git -C "$repo" add superseded-runs.txt
git -C "$repo" commit -q -m "chore: superseded run commit"
out=$(run_push GH_RUNS_JSON='[{"databaseId":9,"status":"in_progress","conclusion":null},{"databaseId":8,"status":"completed","conclusion":"failure"}]')
rc=$?
after=$(git -C "$remote" rev-parse main)
if [ "$rc" -eq 0 ] && [ -n "$after" ]; then
  ok "ignores an older red run replaced by a newer run"
else
  not_ok "ignores an older red run replaced by a newer run" "status=$rc output=$out"
fi

resync
printf 'local\n' > "$repo/lock-dead.txt"
git -C "$repo" add lock-dead.txt
git -C "$repo" commit -q -m "chore: dead lock commit"
mkdir -p "$repo/.git/tla-push.lock"
printf '999999\n' > "$repo/.git/tla-push.lock/pid"
out=$(run_push)
rc=$?
if [ "$rc" -eq 0 ] && [ ! -d "$repo/.git/tla-push.lock" ]; then
  ok "takes over a lock whose process is dead"
else
  not_ok "takes over a lock whose process is dead" "status=$rc output=$out"
fi

resync
printf 'local\n' > "$repo/lock-live.txt"
git -C "$repo" add lock-live.txt
git -C "$repo" commit -q -m "chore: live lock commit"
mkdir -p "$repo/.git/tla-push.lock"
sleep 30 &
holder=$!
printf '%s\n' "$holder" > "$repo/.git/tla-push.lock/pid"
( run_push > "$tmp/lock-wait.out" 2>&1; echo $? > "$tmp/lock-wait.rc" ) &
waiter=$!
sleep 1
rm -rf "$repo/.git/tla-push.lock"
kill "$holder" 2>/dev/null || true
wait "$waiter" 2>/dev/null || true
rc=$(cat "$tmp/lock-wait.rc")
out=$(cat "$tmp/lock-wait.out")
if [ "$rc" -eq 0 ] && printf '%s' "$out" | grep -q 'waiting for another push in this clone'; then
  ok "waits for a live lock and pushes after it clears"
else
  not_ok "waits for a live lock and pushes after it clears" "status=$rc output=$out"
fi

resync
printf 'local\n' > "$repo/two-pushes.txt"
git -C "$repo" add two-pushes.txt
git -C "$repo" commit -q -m "chore: two pushes commit"
( run_push PUSH_SLEEP=1 > "$tmp/push-a.out" 2>&1; echo $? > "$tmp/push-a.rc" ) &
first=$!
sleep 0.2
( run_push > "$tmp/push-b.out" 2>&1; echo $? > "$tmp/push-b.rc" ) &
second=$!
wait "$first" 2>/dev/null || true
wait "$second" 2>/dev/null || true
rc_a=$(cat "$tmp/push-a.rc")
rc_b=$(cat "$tmp/push-b.rc")
out_a=$(cat "$tmp/push-a.out")
out_b=$(cat "$tmp/push-b.out")
if [ "$rc_a" -eq 0 ] && [ "$rc_b" -eq 0 ] &&
  (printf '%s' "$out_a$out_b" | grep -q 'waiting for another push in this clone'); then
  ok "serializes two pushes at once"
else
  not_ok "serializes two pushes at once" "a=$rc_a b=$rc_b a=$out_a b=$out_b"
fi

resync
worktree="$tmp/worktree"
git -C "$repo" worktree add -q -b worktree-push "$worktree" origin/main
printf 'worktree\n' > "$worktree/worktree.txt"
git -C "$worktree" add worktree.txt
git -C "$worktree" commit -q -m "chore: worktree push"
mkdir -p "$repo/.git/tla-push.lock"
sleep 30 &
holder=$!
printf '%s\n' "$holder" > "$repo/.git/tla-push.lock/pid"
( cd "$worktree" && env PATH="$stub:$PATH" PUSH_CALLS="$calls" PUSH_OTHER="$other" sh "$source_root/scripts/push.sh" > "$tmp/worktree-push.out" 2>&1; echo $? > "$tmp/worktree-push.rc" ) &
waiter=$!
sleep 1
rm -rf "$repo/.git/tla-push.lock"
kill "$holder" 2>/dev/null || true
wait "$waiter" 2>/dev/null || true
rc=$(cat "$tmp/worktree-push.rc")
out=$(cat "$tmp/worktree-push.out")
files=$(git -C "$remote" ls-tree -r --name-only main)
if [ "$rc" -eq 0 ] && printf '%s' "$out" | grep -q 'waiting for another push in this clone' &&
  printf '%s' "$files" | grep -q 'worktree.txt'; then
  ok "shares the push lock between worktrees"
else
  not_ok "shares the push lock between worktrees" "status=$rc output=$out"
fi
git -C "$repo" worktree remove --force "$worktree" >/dev/null 2>&1 || true
git -C "$repo" branch -D worktree-push >/dev/null 2>&1 || true

printf '%d passed, %d failed\n' "$passed" "$failed"
if [ "$failed" -ne 0 ]; then
  exit 1
fi
exit 0
