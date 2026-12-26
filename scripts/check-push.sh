#!/bin/sh
# Check and build everything a push would put on main.
# Reads ref updates from stdin as git gives them to a pre-push hook.
set -u

script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
zero=0000000000000000000000000000000000000000
start=$(date +%s)

root=$(git rev-parse --show-toplevel 2>/dev/null) || {
  echo "push check: not inside a git repository" >&2
  exit 2
}
cd "$root" || exit 2

status=0
need_swift=0
need_website=0
required=$(git config --get tla.requiredEmail 2>/dev/null || true)

while read -r local_ref local_sha remote_ref remote_sha; do
  if [ -z "${local_ref:-}" ]; then
    continue
  fi
  case "$remote_ref" in
    refs/heads/*) ;;
    *) continue ;;
  esac
  if [ "$remote_ref" = refs/heads/main ] && [ "$local_sha" = "$zero" ]; then
    echo "push check: refusing to delete main" >&2
    status=1
    continue
  fi
  if [ -n "$required" ] && [ "$remote_ref" != refs/heads/main ]; then
    echo "push check: tla.requiredEmail is set, refusing to push branch ${remote_ref#refs/heads/}; push to main only" >&2
    status=1
    continue
  fi
  if [ "$local_sha" = "$zero" ]; then
    continue
  fi
  if [ "$remote_sha" != "$zero" ]; then
    if ! git cat-file -e "${remote_sha}^{commit}" 2>/dev/null; then
      echo "push check: remote tip $remote_sha for $remote_ref is not in this clone; fetch first" >&2
      status=1
      continue
    fi
    if ! git merge-base --is-ancestor "$remote_sha" "$local_sha" 2>/dev/null; then
      echo "push check: refusing non-fast-forward push to $remote_ref" >&2
      status=1
      continue
    fi
    range="$remote_sha..$local_sha"
    changed=$(git diff --name-only "$remote_sha" "$local_sha" --)
  else
    range="$local_sha"
    changed=$(git diff-tree --root --no-commit-id --name-only -r "$local_sha" --)
  fi
  if ! sh "$script_dir/check-commits.sh" "$range"; then
    status=1
    continue
  fi
  if [ -z "$changed" ]; then
    need_swift=1
    continue
  fi
  swift_needed=0
  while IFS= read -r changed_path; do
    if [ -z "$changed_path" ]; then
      continue
    fi
    case "$changed_path" in
      packages/website/* | *.md) ;;
      *) swift_needed=1 ;;
    esac
  done <<EOF
$changed
EOF
  if [ "$swift_needed" = 1 ]; then
    need_swift=1
  else
    need_website=1
  fi
done

if [ "$status" -eq 0 ] && [ "$need_swift" = 1 ]; then
  if ! swift build --build-tests; then
    echo "push check: swift build --build-tests failed" >&2
    status=1
  elif ! swift test --skip-build; then
    echo "push check: swift test --skip-build failed" >&2
    status=1
  fi
fi

if [ "$status" -eq 0 ] && [ "$need_website" = 1 ]; then
  if [ ! -d packages/website/node_modules ]; then
    echo "push check: packages/website/node_modules is missing, skipping npm run build"
  elif ! (cd packages/website && npm run build); then
    echo "push check: npm run build failed" >&2
    status=1
  fi
fi

elapsed=$(( $(date +%s) - start ))
if [ "$status" -eq 0 ]; then
  echo "push check passed in ${elapsed}s"
else
  echo "push check failed in ${elapsed}s" >&2
fi
exit "$status"
