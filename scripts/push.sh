#!/bin/sh
# Rebase on origin/main and push HEAD to main, retrying when main moved.
set -u

fail() {
  echo "push: $*" >&2
  exit 1
}

root=$(git rev-parse --show-toplevel 2>/dev/null) || fail "not inside a git repository"
cd "$root" || fail "cannot enter the repository root"
git rev-parse --verify -q HEAD >/dev/null || fail "no commits to push"

if [ -n "$(git status --porcelain)" ]; then
  fail "working tree is dirty; commit or stash changes before pushing"
fi

hooks_path=$(git config --get core.hooksPath 2>/dev/null || true)
if [ -z "$hooks_path" ]; then
  fail "git hooks are not active; run sh scripts/setup.sh first"
fi
case "$hooks_path" in
  /*) hooks_dir=$hooks_path ;;
  *) hooks_dir="$root/$hooks_path" ;;
esac
if [ ! -x "$hooks_dir/pre-push" ]; then
  fail "git hooks are not active; run sh scripts/setup.sh first"
fi

log=$(mktemp "${TMPDIR:-/tmp}/tla-swift-push.XXXXXX") || fail "could not create a temporary log"
trap 'rm -f "$log"' EXIT HUP INT TERM

remote_moved() {
  grep -Eq \
    'cannot lock ref|non-fast-forward|fetch first|failed to update ref|rejected.*(cannot lock ref|stale info)' \
    "$log"
}

attempt=1
while [ "$attempt" -le 15 ]; do
  if ! git fetch origin main >"$log" 2>&1; then
    cat "$log" >&2
    fail "could not fetch origin/main"
  fi
  if ! git rebase origin/main >"$log" 2>&1; then
    cat "$log" >&2
    if grep -Eq 'CONFLICT|could not apply' "$log"; then
      git rebase --abort >/dev/null 2>&1 || true
      fail "rebase on origin/main conflicted; resolve it and retry"
    fi
    git rebase --abort >/dev/null 2>&1 || true
    fail "could not rebase on origin/main"
  fi
  if git push origin HEAD:main >"$log" 2>&1; then
    grep 'push check' "$log" || true
    echo "push: pushed HEAD to main on attempt $attempt"
    exit 0
  fi
  if remote_moved; then
    echo "push: origin/main moved during the push; retrying ($attempt/15)" >&2
    attempt=$((attempt + 1))
    continue
  fi
  cat "$log" >&2
  fail "push failed because a check, build, or test failed; see the output above"
done

fail "gave up after 15 attempts because origin/main kept moving"
