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
common_dir=$(git rev-parse --git-common-dir 2>/dev/null) || fail "could not find the git directory"
case "$common_dir" in
  /*) ;;
  *) common_dir="$root/$common_dir" ;;
esac
lock_dir=$(cd "$common_dir" 2>/dev/null && pwd -P) || fail "could not resolve the git directory"
lock_dir="$lock_dir/tla-push.lock"

release_lock() {
  if [ -d "$lock_dir" ]; then
    owner=$(cat "$lock_dir/pid" 2>/dev/null || true)
    if [ "$owner" = "$$" ]; then
      rm -rf "$lock_dir"
    fi
  fi
}

acquire_lock() {
  waited=0
  while ! mkdir "$lock_dir" 2>/dev/null; do
    owner=$(cat "$lock_dir/pid" 2>/dev/null || true)
    if [ -z "$owner" ] || ! kill -0 "$owner" 2>/dev/null; then
      rm -rf "$lock_dir"
      continue
    fi
    if [ "$waited" = 0 ]; then
      echo "push: waiting for another push in this clone (pid $owner)" >&2
      waited=1
    fi
    sleep 1
  done
  printf '%s\n' "$$" > "$lock_dir/pid" || {
    rm -rf "$lock_dir"
    fail "could not write the push lock"
  }
}

trap 'release_lock; rm -f "$log"' EXIT HUP INT TERM
acquire_lock

remote_moved() {
  grep -Eq \
    'cannot lock ref|non-fast-forward|fetch first|failed to update ref|rejected.*(cannot lock ref|stale info)' \
    "$log"
}

check_red_main() {
  command -v gh >/dev/null 2>&1 || return 0
  url=$(git config --get remote.origin.url 2>/dev/null || true)
  slug=$(printf '%s' "$url" |
    sed -n 's#.*github\.com[:/]\([^/]*/[^/]*\)\.git$#\1#p; s#.*github\.com[:/]\([^/]*/[^/]*\)$#\1#p')
  if [ -z "$slug" ]; then
    return 0
  fi
  newest=$(gh run list -R "$slug" --workflow ci.yml --branch main --limit 1 \
    --json databaseId,status,conclusion \
    --jq '.[0] // empty | "\(.databaseId) \(.status) \(.conclusion)"' 2>/dev/null || true)
  [ -n "$newest" ] || return 0
  set -- $newest
  run_id=$1
  run_status=$2
  run_conclusion=$3
  if [ "$run_status" != completed ]; then
    return 0
  fi
  bad=""
  if [ -n "$run_id" ]; then
    bad=$(gh api "repos/$slug/actions/runs/$run_id/jobs" --paginate \
      --jq '.jobs[] | select(.conclusion != "success" and .conclusion != "skipped") | "\(.name): \(.conclusion)"' \
      2>/dev/null || true)
  fi
  conclusion=$run_conclusion
  if [ -n "$bad" ]; then
    conclusion=$(printf '%s' "$bad" | paste -sd ';' -)
  elif [ "$run_conclusion" = success ]; then
    conclusion=success
  fi
  if [ "$conclusion" != success ]; then
    if [ "${TLA_FIX_MAIN:-}" = 1 ]; then
      echo "push: main CI is red ($conclusion); pushing a repair (TLA_FIX_MAIN=1)" >&2
    else
      fail "main CI is red ($conclusion); set TLA_FIX_MAIN=1 to push a commit that repairs main"
    fi
  fi
  return 0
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
  check_red_main || fail "repair main before pushing"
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
