#!/bin/sh
# Check and build everything a push would put on main.
# Reads ref updates from stdin as git gives them to the pre-push hook.
set -u

script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
zero=0000000000000000000000000000000000000000
start=$(date +%s)

root=$(git rev-parse --show-toplevel 2>/dev/null) || {
  echo "push check: not inside a git repository" >&2
  exit 2
}
cd "$root" || exit 2

tmp_dir=$(mktemp -d "${TMPDIR:-/tmp}/check-push.XXXXXX") || exit 2
trap 'rm -rf "$tmp_dir"' EXIT INT TERM

status=0
need_swift=0
need_website=0
need_proof=0
base_sha=
main_sha=
main_tree=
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
  if [ "$remote_ref" = refs/heads/main ]; then
    base_sha=$remote_sha
    main_sha=$local_sha
    main_tree=$(git rev-parse "${local_sha}^{tree}")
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
  proof_needed=0
  while IFS= read -r changed_path; do
    if [ -z "$changed_path" ]; then
      continue
    fi
    case "$changed_path" in
      packages/website/* | *.md) ;;
      *) swift_needed=1 ;;
    esac
    case "$changed_path" in
      packages/tla-swift/src/prover/* | packages/tla-swift/src/proof/* | \
        packages/tla-swift/src/obligations/*)
        proof_needed=1
        ;;
    esac
  done <<EOF
$changed
EOF
  if [ "$swift_needed" = 1 ]; then
    need_swift=1
  else
    need_website=1
  fi
  if [ "$proof_needed" = 1 ]; then
    need_proof=1
  fi
done

cache_dir="$root/.build/push-checked"
checked_file=
skip_build=0
if [ -n "$main_tree" ] && [ -n "$base_sha" ] && [ "$base_sha" != "$zero" ]; then
  checked_file="$cache_dir/${base_sha}_${main_tree}"
  if [ -f "$checked_file" ]; then
    skip_build=1
    echo "push check: tree ${main_tree} was already checked against ${base_sha}, skipping build and tests"
  fi
fi

run_tests() {
  test_log="$tmp_dir/tests.log"
  if ! swift test --skip-build --parallel --num-workers 4 > "$test_log" 2>&1; then
    cat "$test_log" >&2
    echo "push check: swift test --skip-build --parallel failed" >&2
    return 1
  fi
  if ! grep -Eq '\[[0-9]+/[0-9]+\] Testing |Test Case |Executed [0-9]+ tests' "$test_log"; then
    cat "$test_log" >&2
    echo "push check: swift test ran no tests" >&2
    return 1
  fi
  return 0
}

run_proof_recordings() {
  fixtures=${TLA_FIXTURES:-}
  if [ -z "$fixtures" ]; then
    fixtures=$(git config --get tla.fixtures 2>/dev/null || true)
  fi
  if [ -z "$fixtures" ] || [ ! -d "$fixtures" ]; then
    if [ "${TLA_NO_FIXTURES:-}" = 1 ]; then
      echo "push check: TLA_NO_FIXTURES=1, skipping proof recordings" >&2
      return 0
    fi
    echo "push check: proof recordings need the TLA+ fixtures; run: git config tla.fixtures <tla-ts>/packages/conformance/test/tlc" >&2
    return 1
  fi
  reference=$(dirname "$fixtures")/tlapm
  if [ ! -d "$reference" ]; then
    echo "push check: proof recordings reference not found at $reference; skipping"
    return 0
  fi
  runner=.build/debug/conformance
  checker=.build/debug/tla
  if [ ! -x "$runner" ] || [ ! -x "$checker" ]; then
    echo "push check: missing debug binaries for proof recordings; build first" >&2
    return 1
  fi
  jobs=${TLA_JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)}
  for folder in errors obligations; do
    if [ ! -d "$reference/$folder" ]; then
      echo "push check: missing proof recordings folder $reference/$folder" >&2
      return 1
    fi
    if ! "$runner" --tla "$checker" --jobs "$jobs" --timeout 20 "$reference/$folder"; then
      echo "push check: proof recordings $folder failed" >&2
      return 1
    fi
  done
  return 0
}

if [ "$status" -eq 0 ] && [ "$need_swift" = 1 ] && [ "$skip_build" = 0 ]; then
  echo "push check: full run: swift build --build-tests, all tests, regression sample, differential and docs"
  if ! swift build --build-tests; then
    echo "push check: swift build --build-tests failed" >&2
    status=1
  elif ! run_tests; then
    status=1
  elif ! sh scripts/regression.sh; then
    echo "push check: regression check failed" >&2
    status=1
  elif ! python3 scripts/swift-differential.py; then
    echo "push check: swift differential failed" >&2
    status=1
  elif ! python3 scripts/swift-async-differential.py 50; then
    echo "push check: swift async differential failed" >&2
    status=1
  elif ! sh scripts/check-docs.sh; then
    echo "push check: documentation examples failed" >&2
    status=1
  elif [ "$need_proof" = 1 ] && ! run_proof_recordings; then
    status=1
  fi
fi

if [ "$status" -eq 0 ] && [ "$need_website" = 1 ] && [ "$skip_build" = 0 ]; then
  if [ ! -d packages/website/node_modules ]; then
    echo "push check: packages/website/node_modules is missing, skipping npm run build"
  elif ! (cd packages/website && npm run build); then
    echo "push check: npm run build failed" >&2
    status=1
  fi
fi

if [ "$status" -eq 0 ] && [ "$skip_build" = 0 ] && [ "$need_swift" = 1 ] &&
  [ -n "$checked_file" ]
then
  mkdir -p "$cache_dir" &&
    : > "$checked_file" ||
    echo "push check: could not record the checked tree" >&2
fi

elapsed=$(( $(date +%s) - start ))
if [ "$status" -eq 0 ]; then
  echo "push check passed in ${elapsed}s"
else
  echo "push check failed in ${elapsed}s" >&2
fi
exit "$status"
