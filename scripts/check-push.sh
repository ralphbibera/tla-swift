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

tmp_dir=$(mktemp -d "${TMPDIR:-/tmp}/check-push.XXXXXX") || exit 2
trap 'rm -rf "$tmp_dir"' EXIT INT TERM

status=0
need_swift=0
need_website=0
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

baseline_file="$root/.build/main-failing-tests.txt"
baseline_worktree="$root/.build/main-baseline"

without_git_env() {
  env -u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE -u GIT_PREFIX -u GIT_COMMON_DIR "$@"
}

build_main_baseline() { # base sha, candidate failures file, output list
  compare_base=$1
  compare_candidates=$2
  compare_out=$3
  if [ ! -e "$baseline_worktree/.git" ]; then
    mkdir -p "$root/.build"
    rm -rf "$baseline_worktree"
    git worktree prune 2>/dev/null || true
    if ! without_git_env git worktree add -q --detach "$baseline_worktree" "$compare_base" \
      > "$tmp_dir/worktree.log" 2>&1; then
      echo "push check: could not check out main to compare test failures" >&2
      cat "$tmp_dir/worktree.log" >&2
      return 1
    fi
  elif ! (
    : > "$tmp_dir/worktree.log"
    without_git_env git -C "$baseline_worktree" checkout -q --detach "$compare_base" \
      >> "$tmp_dir/worktree.log" 2>&1 &&
    without_git_env git -C "$baseline_worktree" reset -q --hard \
      >> "$tmp_dir/worktree.log" 2>&1 &&
    without_git_env git -C "$baseline_worktree" clean -q -fd \
      >> "$tmp_dir/worktree.log" 2>&1
  ); then
    echo "push check: could not check out main to compare test failures" >&2
    cat "$tmp_dir/worktree.log" >&2
    return 1
  fi
  if ! (cd "$baseline_worktree" && without_git_env swift build --build-tests) \
    > "$tmp_dir/baseline-build.log" 2>&1; then
    echo "push check: main does not build, so test failures cannot be compared" >&2
    return 1
  fi
  : > "$compare_out"
  while IFS= read -r compare_test; do
    if [ -z "$compare_test" ]; then
      continue
    fi
    if ! (
      cd "$baseline_worktree" &&
      without_git_env env TLA_BASELINE_CHECK=1 swift test --skip-build --filter "$compare_test"
    ) >/dev/null 2>&1; then
      echo "$compare_test" >> "$compare_out"
    fi
  done < "$compare_candidates"
  sort -u "$compare_out" -o "$compare_out"
  {
    printf '%s\n' "$compare_base"
    cat "$compare_out"
  } > "$baseline_file"
  return 0
}

accept_known_main_failures() { # test log file
  failures="$tmp_dir/failures"
  sed -n "s/^Test Case '\([^']*\)' failed.*/\1/p" "$1" | sort -u > "$failures"
  if [ ! -s "$failures" ]; then
    return 1
  fi
  if [ -z "$base_sha" ] || [ "$base_sha" = "$zero" ]; then
    return 1
  fi
  cached="$tmp_dir/baseline"
  : > "$cached"
  if [ -f "$baseline_file" ] && [ "$(head -n 1 "$baseline_file")" = "$base_sha" ]; then
    tail -n +2 "$baseline_file" | awk 'NF' > "$cached"
  elif ! build_main_baseline "$base_sha" "$failures" "$cached"; then
    return 1
  fi
  new_failure=0
  while IFS= read -r failing_test; do
    if [ -z "$failing_test" ]; then
      continue
    fi
    if grep -Fqx -- "$failing_test" "$cached"; then
      echo "push check: already failing on main: $failing_test"
    else
      echo "push check: new test failure: $failing_test" >&2
      new_failure=1
    fi
  done < "$failures"
  if [ "$new_failure" -ne 0 ]; then
    return 1
  fi
  return 0
}

cache_dir="$root/.build/push-checked"
checked_file=
skip_build=0
if [ -n "$main_tree" ]; then
  checked_file="$cache_dir/${base_sha}_${main_tree}"
  if [ -f "$checked_file" ]; then
    skip_build=1
    echo "push check: tree ${main_tree} was already checked against ${base_sha}, skipping build and tests"
  fi
fi
cache_eligible=1

patch_id=
recorded_base=
short_run=0
changed_tests="$tmp_dir/changed_tests"
: > "$changed_tests"
if [ "$status" -eq 0 ] && [ "$need_swift" = 1 ] && [ "$skip_build" = 0 ] &&
  [ -n "$base_sha" ] && [ "$base_sha" != "$zero" ]
then
  patch_id=$(git diff "$base_sha" "$main_sha" | git patch-id --stable | awk '{print $1; exit}')
  if [ -n "$patch_id" ] && [ -f "$cache_dir/patch_${patch_id}" ]; then
    recorded_base=$(head -n 1 "$cache_dir/patch_${patch_id}")
    if [ -n "$recorded_base" ] &&
      git merge-base --is-ancestor "$recorded_base" "$base_sha" 2>/dev/null
    then
      short_run=1
    fi
  fi
fi

if [ "$short_run" = 1 ]; then
  {
    git diff --name-only "$base_sha" "$main_sha" --
    git diff --name-only "$recorded_base" "$base_sha" --
  } | awk '
    /^packages\/tla-swift\/(src\/contracts\/|modules\/)/ ||
      /^packages\/tla-swift\/src\/Resolve\.swift$/ {
      if (!("SwiftExampleParityTests" in seen)) {
        seen["SwiftExampleParityTests"] = 1
        print "SwiftExampleParityTests"
      }
    }
    /^packages\/tla-swift\/tests\/.*\.swift$/ {
      name = $0
      sub(/.*\//, "", name)
      sub(/\.swift$/, "", name)
      if (!(name in seen)) { seen[name] = 1; print name }
    }
  ' | sort -u > "$changed_tests"
fi

if [ "$status" -eq 0 ] && [ "$need_swift" = 1 ] && [ "$skip_build" = 0 ]; then
  if [ "$short_run" = 1 ]; then
    if [ -s "$changed_tests" ]; then
      test_filter=$(paste -s -d '|' "$changed_tests")
      echo "push check: short run against recorded base $(printf '%s' "$recorded_base" | cut -c1-7): swift build --build-tests and swift test --filter $test_filter"
    else
      echo "push check: short run against recorded base $(printf '%s' "$recorded_base" | cut -c1-7): swift build --build-tests only"
    fi
  else
    echo "push check: full run: swift build --build-tests and all tests"
  fi
  if ! swift build --build-tests; then
    echo "push check: swift build --build-tests failed" >&2
    status=1
  elif [ "$short_run" = 1 ]; then
    if [ -s "$changed_tests" ]; then
      if ! swift test --skip-build --filter "$test_filter"; then
        echo "push check: swift test --skip-build failed" >&2
        status=1
      fi
    fi
  else
    test_log="$tmp_dir/tests.log"
    if swift test --skip-build > "$test_log" 2>&1; then
      :
    else
      cat "$test_log" >&2
      if accept_known_main_failures "$test_log"; then
        echo "push check: test failures only in tests already failing on main"
      else
        echo "push check: swift test --skip-build failed" >&2
        status=1
      fi
    fi
  fi
fi

if [ "$status" -eq 0 ] && [ "$need_website" = 1 ] && [ "$skip_build" = 0 ]; then
  if [ ! -d packages/website/node_modules ]; then
    echo "push check: packages/website/node_modules is missing, skipping npm run build"
    cache_eligible=0
  elif ! (cd packages/website && npm run build); then
    echo "push check: npm run build failed" >&2
    status=1
  fi
fi

if [ "$status" -eq 0 ] && [ "$skip_build" = 0 ] && [ "$cache_eligible" = 1 ]; then
  if [ -n "$checked_file" ]; then
    mkdir -p "$cache_dir" &&
      : > "$checked_file" ||
      echo "push check: could not record the checked tree" >&2
  fi
  if [ "$need_swift" = 1 ] && [ -n "$patch_id" ] && [ -n "$base_sha" ] &&
    [ "$base_sha" != "$zero" ]
  then
    mkdir -p "$cache_dir" &&
      printf '%s\n' "$base_sha" > "$cache_dir/patch_${patch_id}" ||
      echo "push check: could not record the checked patch" >&2
  fi
fi

elapsed=$(( $(date +%s) - start ))
if [ "$status" -eq 0 ]; then
  echo "push check passed in ${elapsed}s"
else
  echo "push check failed in ${elapsed}s" >&2
fi
exit "$status"
