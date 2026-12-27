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

mkdir -p "$hooks"
cat > "$hooks/pre-push" <<'HOOK'
#!/bin/sh
printf 'call\n' >> "$PUSH_CALLS"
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
chmod +x "$stub/swift"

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
  wc -l < "$calls" | tr -d ' '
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

printf '%d passed, %d failed\n' "$passed" "$failed"
if [ "$failed" -ne 0 ]; then
  exit 1
fi
exit 0
