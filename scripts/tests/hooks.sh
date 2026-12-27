#!/bin/sh
# Test the git hooks and check scripts in a throwaway clone with a local bare
# remote. Every rule has at least one failing and one passing case.
set -u

here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
source_root=$(CDPATH= cd -- "$here/../.." && pwd)

tmp=$(mktemp -d "${TMPDIR:-/tmp}/tla-hooks.XXXXXX") || exit 1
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

expect_contains() { # name text needle
  case "$2" in
    *"$3"*) ok "$1" ;;
    *) not_ok "$1" "expected to find [$3] in: $2" ;;
  esac
}

expect_missing() { # name text needle
  case "$2" in
    *"$3"*) not_ok "$1" "did not expect [$3] in: $2" ;;
    *) ok "$1" ;;
  esac
}

remote="$tmp/remote.git"
repo="$tmp/repo"
stub="$tmp/bin"
log="$tmp/stub.log"

git init -q --bare "$remote"
git clone -q "$remote" "$repo" 2>/dev/null
git -C "$repo" checkout -q -b main
cp -R "$source_root/.githooks" "$repo/.githooks"
cp -R "$source_root/scripts" "$repo/scripts"
git -C "$repo" config user.name "Ralph Bibera"
git -C "$repo" config user.email "git@ralphbibera.com"
chmod +x "$repo/.githooks/"* "$repo/scripts/"*.sh

mkdir -p "$stub"
cat > "$stub/swift" <<'STUB'
#!/bin/sh
printf 'swift %s\n' "$*" >> "$STUB_LOG"
if [ -n "${STUB_FAIL_BASELINE_BUILD:-}" ] && [ "$1" = build ]; then
  case "$PWD" in
    */main-baseline)
      echo "stub baseline build failing: $*" >&2
      exit 1
      ;;
  esac
fi
if [ "${STUB_FAIL:-}" = "$1" ]; then
  if [ "$1" = test ] && [ -n "${STUB_FAIL_TEST:-}" ] && [ -z "${TLA_BASELINE_CHECK:-}" ]; then
    printf "Test Case '%s' failed (0.001 seconds).\n" "$STUB_FAIL_TEST" >&2
  fi
  echo "stub swift failing: $*" >&2
  exit 1
fi
exit 0
STUB
cat > "$stub/npm" <<'STUB'
#!/bin/sh
printf 'npm %s cwd=%s\n' "$*" "$PWD" >> "$STUB_LOG"
if [ "${STUB_FAIL:-}" = npm ]; then
  echo "stub npm failing: $*" >&2
  exit 1
fi
exit 0
STUB
chmod +x "$stub/swift" "$stub/npm"

try_commit() { # message
  printf '%s\n' "$1" | git -C "$repo" commit -q --allow-empty -F - 2>&1
}

try_commit_file() { # message, from the working tree index
  printf '%s\n' "$1" | git -C "$repo" commit -q -F - 2>&1
}

fresh() {
  if git -C "$repo" rev-parse --verify -q HEAD >/dev/null; then
    git -C "$repo" reset -q --hard HEAD
  fi
  git -C "$repo" clean -q -fd
}

resync() {
  git -C "$repo" fetch -q origin
  git -C "$repo" reset -q --hard origin/main
  git -C "$repo" clean -q -fd
}

stage_content() { # path, printf %b content
  path=$1
  content=$2
  mkdir -p "$(dirname "$repo/$path")"
  printf '%b' "$content" > "$repo/$path"
  git -C "$repo" add -f -- "$path"
}

push_stub() { # fail command, failing test name, push args
  fail_cmd=$1
  test_name=$2
  shift 2
  : > "$log"
  PATH="$stub:$PATH" STUB_LOG="$log" STUB_FAIL="$fail_cmd" STUB_FAIL_TEST="$test_name" git -C "$repo" push "$@" 2>&1
}

expect_commit_fail() { # name message reason
  name=$1
  message=$2
  reason=$3
  out=$(try_commit "$message")
  rc=$?
  if [ "$rc" -ne 0 ] && printf '%s' "$out" | grep -qF -- "$reason"; then
    ok "$name"
  else
    not_ok "$name" "status=$rc output=$out"
  fi
}

expect_commit_pass() { # name message
  name=$1
  message=$2
  out=$(try_commit "$message")
  rc=$?
  if [ "$rc" -eq 0 ]; then
    ok "$name"
  else
    not_ok "$name" "status=$rc output=$out"
  fi
}

expect_stage_fail() { # name path content reason
  name=$1
  path=$2
  content=$3
  reason=$4
  fresh
  stage_content "$path" "$content"
  out=$(try_commit_file "chore(test): add failing case file")
  rc=$?
  fresh
  if [ "$rc" -ne 0 ] && printf '%s' "$out" | grep -qF -- "$reason"; then
    ok "$name"
  else
    not_ok "$name" "status=$rc output=$out"
  fi
}

expect_stage_pass() { # name path content
  name=$1
  path=$2
  content=$3
  fresh
  stage_content "$path" "$content"
  out=$(try_commit_file "chore(test): add passing case file")
  rc=$?
  fresh
  if [ "$rc" -eq 0 ]; then
    ok "$name"
  else
    not_ok "$name" "status=$rc output=$out"
  fi
}

sh "$repo/scripts/setup.sh" >/dev/null 2>&1
if [ "$(git -C "$repo" config core.hooksPath)" = ".githooks" ]; then
  ok "setup.sh sets core.hooksPath"
else
  not_ok "setup.sh sets core.hooksPath" "$(git -C "$repo" config core.hooksPath)"
fi

git -C "$repo" add -- .githooks scripts
fresh
stage_content ".gitignore" '.build/\n'
stage_content "notes/base.txt" 'base\n'
out=$(try_commit_file "chore(repo): add base files")
rc=$?
if [ "$rc" -eq 0 ]; then
  ok "accepts a valid initial commit"
else
  not_ok "accepts a valid initial commit" "status=$rc output=$out"
fi

out=$(push_stub "" "" origin HEAD:main)
rc=$?
if [ "$rc" -eq 0 ]; then
  ok "pushes the initial commit through the pre-push hook"
else
  not_ok "pushes the initial commit through the pre-push hook" "status=$rc output=$out"
fi
expect_contains "pre-push runs swift build --build-tests" "$(cat "$log")" "swift build --build-tests"
expect_contains "pre-push runs swift test --skip-build" "$(cat "$log")" "swift test --skip-build"
expect_contains "pre-push prints the total time" "$out" "push check passed in"
expect_missing "pre-push does not run the conformance suite" "$(cat "$log")" "conformance"

# Commit message rules.

expect_commit_fail "rejects a bare sentence subject" \
  "Add parser support" \
  'subject must be "type(scope): summary"'
expect_commit_fail "rejects an unknown type" \
  "feature(parser): add parser support" \
  'subject must be "type(scope): summary"'
expect_commit_fail "rejects an empty summary" \
  "fix(parser): " \
  'subject must be "type(scope): summary"'

long_subject="feat(parser): $(awk 'BEGIN { for (i = 0; i < 90; i++) printf "x" }')"
expect_commit_fail "rejects a subject over 100 characters" \
  "$long_subject" \
  "limit is 100"
limit_subject="feat(parser): $(awk 'BEGIN { for (i = 0; i < 86; i++) printf "x" }')"
expect_commit_pass "accepts a subject of exactly 100 characters" "$limit_subject"

expect_commit_fail "rejects a subject ending in a period" \
  "fix(parser): handle nested comments." \
  "must not end with a period"
expect_commit_fail "rejects a capitalized verb" \
  "fix(parser): Fix nested comments" \
  "lowercase verb"
expect_commit_fail "rejects a capitalized verb after a scope" \
  "docs: Update the readme" \
  "lowercase verb"

expect_commit_fail "rejects a bot co-author" \
  "fix(parser): handle nested comments

Co-authored-by: helper[bot] <helper@example.com>" \
  "naming a bot"
expect_commit_fail "rejects a generated with line" \
  "fix(parser): handle nested comments

Generated with a tool" \
  "Generated with/by"
expect_commit_fail "rejects a generated by line" \
  "fix(parser): handle nested comments

Generated by a tool" \
  "Generated with/by"

expect_commit_fail "rejects a merge commit" \
  "Merge branch 'side'" \
  "merge commits are not allowed"
expect_commit_fail "rejects a fixup commit" \
  "fixup! fix(parser): handle nested comments" \
  "fixup, squash and amend"

git -C "$repo" config tla.blockedPattern "zzblockedwordzz"
expect_commit_fail "rejects a blocked pattern in the message" \
  "fix(parser): mention ZZBlockedWordZZ here" \
  "blocked pattern"
git -C "$repo" config --unset tla.blockedPattern

expect_commit_pass "accepts feat without a scope" "feat: add top level option"
expect_commit_pass "accepts a conventional subject" "fix(parser): handle nested block comments"
expect_commit_pass "accepts an uppercase name in the summary" "docs(tlc): TLC output notes"
expect_commit_pass "accepts a human co-author" \
  "fix(parser): handle nested comments

Co-authored-by: Alice Example <alice@example.com>"

# Staged content rules.

expect_stage_fail "rejects a conflict marker" "conflict.txt" \
  '<<<<<<< HEAD\nours\n=======\ntheirs\n>>>>>>> branch\n' \
  "conflict marker"
expect_stage_fail "rejects trailing whitespace" "trailing.txt" \
  'hello \n' \
  "trailing whitespace"

gh_prefix='ghp'
gh_token="${gh_prefix}_abcdefghijklmnopqrstuvwxyz0123456789"
aws_prefix='AKIA'
aws_key="${aws_prefix}IOSFODNN7EXAMPLE"
slack_prefix='xoxb'
slack_token="${slack_prefix}-1234567890-abcdefghij"
google_prefix='AIza'
google_key="${google_prefix}abcdefghijklmnopqrstuvwxyz012345678"
dashes='-----'
key_header="${dashes}BEGIN RSA PRIVATE KEY${dashes}"

expect_stage_fail "rejects a GitHub token" "secret.txt" \
  "token = ${gh_token}\n" "GitHub token"
expect_stage_fail "rejects an AWS access key" "secret.txt" \
  "key = ${aws_key}\n" "AWS access key"
expect_stage_fail "rejects a private key header" "secret.txt" \
  "${key_header}\n" "private key header"
expect_stage_fail "rejects a Slack token" "secret.txt" \
  "token = ${slack_token}\n" "Slack token"
expect_stage_fail "rejects a Google API key" "secret.txt" \
  "key = ${google_key}\n" "Google API key"

expect_stage_fail "rejects .build output" ".build/out.txt" 'x\n' "build output"
expect_stage_fail "rejects website build output" \
  "packages/website/docs/.vitepress/dist/index.html" 'x\n' "build output"
expect_stage_fail "rejects node_modules" "node_modules/pkg/index.js" 'x\n' "build output"
expect_stage_fail "rejects a log file" "debug.log" 'x\n' "log file"
expect_stage_fail "rejects .DS_Store" ".DS_Store" 'x\n' ".DS_Store"
expect_stage_fail "rejects an .orig file" "patch.orig" 'x\n' "patch backup"
expect_stage_fail "rejects a .rej file" "patch.rej" 'x\n' "patch backup"
expect_stage_fail "rejects a TTrace file" "sample_TTrace_123" 'x\n' "trace file"
expect_stage_fail "rejects a states folder" "states/state.dump" 'x\n' "states folder"
expect_stage_fail "rejects a _Temp file" "_Temp_notes.txt" 'x\n' "temporary file"

fresh
mkdir -p "$repo/data"
awk 'BEGIN { for (i = 0; i < 70000; i++) print "0123456789abcdef" }' > "$repo/data/big.txt"
git -C "$repo" add -- data/big.txt
out=$(try_commit_file "chore(test): add big file")
rc=$?
fresh
if [ "$rc" -ne 0 ] && printf '%s' "$out" | grep -qF "limit is 1 MB"; then
  ok "rejects a new file over 1 MB"
else
  not_ok "rejects a new file over 1 MB" "status=$rc output=$out"
fi
expect_stage_pass "accepts a small new file" "data/small.txt" 'small\n'

expect_stage_fail "rejects try! in Swift" "Bad.swift" \
  'let value = try! load()\n' "try!"
expect_stage_fail "rejects as! in Swift" "Bad.swift" \
  'let text = value as! String\n' "as!"
expect_stage_fail "rejects a TODO comment in Swift" "Bad.swift" \
  '// TODO: finish this\n' "TODO or FIXME"
expect_stage_fail "rejects a FIXME comment in Swift" "Bad.swift" \
  '// FIXME: broken\n' "TODO or FIXME"
expect_stage_fail "rejects a not implemented fatalError" "Bad.swift" \
  'func run() { fatalError("not implemented") }\n' "fatalError placeholder"
expect_stage_fail "rejects a placeholder fatalError" "Bad.swift" \
  'func run() { fatalError("placeholder") }\n' "fatalError placeholder"
expect_stage_fail "rejects a macOS home path in Swift" "Bad.swift" \
  'let path = "/Users/alice/spec.tla"\n' "home folder path"
expect_stage_fail "rejects a Linux home path in Swift" "Bad.swift" \
  'let path = "/home/bob/spec.tla"\n' "home folder path"

expect_stage_pass "accepts clean Swift code" "Good.swift" \
  'func add(_ a: Int, _ b: Int) -> Int {\n  return a + b\n}\n'
expect_stage_pass "accepts a fatalError with a real message" "Good.swift" \
  'func stop() {\n  fatalError("unexpected successor count")\n}\n'

tla_text='let spec = """\n---- MODULE Demo ----\nx == 1\n=======\n// TODO: text inside TLA+\nlet a = try! foo()\nlet b = value as! String\nfatalError("not implemented")\npath = "/Users/alice/file"\ntrailing space \n"""\nfunc ok() -> Int {\n  return 1\n}\n'
expect_stage_pass "ignores rule hits inside TLA+ text in a Swift string" "Spec.swift" "$tla_text"

after_text='let spec = """\n  =======\n  """\nlet bad = try! foo()\n'
expect_stage_fail "checks Swift lines after a multiline string" "Spec.swift" \
  "$after_text" "try!"

git -C "$repo" config tla.blockedPattern "zzblockedwordzz"
expect_stage_fail "rejects a blocked pattern in staged content" "blocked.txt" \
  'contains ZZBlockedWordZZ here\n' "blocked pattern"
git -C "$repo" config --unset tla.blockedPattern

git -C "$repo" config tla.requiredEmail "someone@example.com"
fresh
stage_content "identity.txt" 'x\n'
out=$(try_commit_file "chore(test): check identity")
rc=$?
if [ "$rc" -ne 0 ] && printf '%s' "$out" | grep -qF "required is"; then
  ok "rejects a commit from the wrong email"
else
  not_ok "rejects a commit from the wrong email" "status=$rc output=$out"
fi
fresh
git -C "$repo" config tla.requiredEmail "git@ralphbibera.com"
stage_content "identity.txt" 'x\n'
out=$(try_commit_file "chore(test): check identity")
rc=$?
if [ "$rc" -eq 0 ]; then
  ok "accepts a commit from the required email"
else
  not_ok "accepts a commit from the required email" "status=$rc output=$out"
fi
git -C "$repo" config --unset tla.requiredEmail

fresh
printf 'token = %s\n' "$gh_token" > "$repo/unstaged.txt"
stage_content "clean.txt" 'clean\n'
out=$(try_commit_file "chore(test): add clean file")
rc=$?
if [ "$rc" -eq 0 ]; then
  ok "ignores unstaged files"
else
  not_ok "ignores unstaged files" "status=$rc output=$out"
fi
fresh

out=$(push_stub "" "" origin HEAD:main)
rc=$?
if [ "$rc" -eq 0 ]; then
  ok "pushes the passed cases"
else
  not_ok "pushes the passed cases" "status=$rc output=$out"
fi

# Pre-push rules and build selection.

resync
stage_content "main.swift" 'func first() -> Int { return 1 }\n'
try_commit_file "feat(swift): add a simple function" >/dev/null
out=$(push_stub "" "" origin HEAD:main)
rc=$?
if [ "$rc" -eq 0 ]; then
  ok "pushes a normal change"
else
  not_ok "pushes a normal change" "status=$rc output=$out"
fi
expect_contains "runs swift build --build-tests on push" "$(cat "$log")" "swift build --build-tests"
expect_contains "runs swift test --skip-build on push" "$(cat "$log")" "swift test --skip-build"

resync
stage_content "main.swift" 'func second() -> Int { return 2 }\n'
try_commit_file "feat(swift): add another function" >/dev/null
out=$(push_stub "test" "" origin HEAD:main)
rc=$?
if [ "$rc" -ne 0 ] && printf '%s' "$out" | grep -qF "swift test --skip-build failed"; then
  ok "refuses a push when swift test fails"
else
  not_ok "refuses a push when swift test fails" "status=$rc output=$out"
fi
expect_contains "prints the total time on failure" "$out" "push check failed in"

resync
stage_content "main.swift" 'func third() -> Int { return 3 }\n'
try_commit_file "feat(swift): add a third function" >/dev/null
out=$(push_stub "build" "" origin HEAD:main)
rc=$?
if [ "$rc" -ne 0 ] && printf '%s' "$out" | grep -qF "swift build --build-tests failed"; then
  ok "refuses a push when swift build fails"
else
  not_ok "refuses a push when swift build fails" "status=$rc output=$out"
fi
expect_missing "stops before swift test when swift build fails" "$(cat "$log")" "swift test"
resync

resync
stage_content "memo.swift" 'func memo() -> Int { return 1 }\n'
try_commit_file "feat(swift): add a memoized check case" >/dev/null
base_sha=$(git -C "$repo" rev-parse HEAD~1)
out=$(push_stub "" "" origin HEAD:main)
rc=$?
tree_sha=$(git -C "$repo" rev-parse HEAD^{tree})
if [ "$rc" -eq 0 ] && [ -f "$repo/.build/push-checked/${base_sha}_${tree_sha}" ]; then
  ok "records a successfully checked tree"
else
  not_ok "records a successfully checked tree" "status=$rc output=$out"
fi
git -C "$repo" commit -q --amend --no-edit
amended=$(git -C "$repo" rev-parse HEAD)
: > "$log"
out=$(cd "$repo" && printf 'refs/heads/main %s refs/heads/main %s\n' "$amended" "$base_sha" |
  PATH="$stub:$PATH" STUB_LOG="$log" STUB_FAIL="" STUB_FAIL_TEST="" sh scripts/check-push.sh 2>&1)
rc=$?
if [ "$rc" -eq 0 ] && printf '%s' "$out" | grep -qF "skipping build and tests" &&
  ! grep -q "swift" "$log"; then
  ok "skips the build and tests for a tree already checked against the same base"
else
  not_ok "skips the build and tests for a tree already checked against the same base" "status=$rc output=$out log=$(cat "$log")"
fi
resync
git -C "$repo" commit -q --allow-empty -m "feat(swift): reuse the same tree on a new base"
out=$(push_stub "" "" origin HEAD:main)
rc=$?
if [ "$rc" -eq 0 ] && grep -q "swift build --build-tests" "$log"; then
  ok "runs the build again when the base changed"
else
  not_ok "runs the build again when the base changed" "status=$rc output=$out log=$(cat "$log")"
fi
resync

base_sha=$(git -C "$repo" rev-parse HEAD)
mkdir -p "$repo/.build"
printf '%s\n%s\n' "$base_sha" "FakeTests.testKnown" > "$repo/.build/main-failing-tests.txt"
stage_content "known.swift" 'func k() -> Int { return 1 }\n'
try_commit_file "feat(swift): add a known failing case" >/dev/null
out=$(push_stub "test" "FakeTests.testKnown" origin HEAD:main)
rc=$?
if [ "$rc" -eq 0 ] && printf '%s' "$out" | grep -qF "already failing on main: FakeTests.testKnown"; then
  ok "accepts a test failure already failing on main"
else
  not_ok "accepts a test failure already failing on main" "status=$rc output=$out"
fi
resync

base_sha=$(git -C "$repo" rev-parse HEAD)
printf '%s\n%s\n' "$base_sha" "FakeTests.testOther" > "$repo/.build/main-failing-tests.txt"
stage_content "newfail.swift" 'func n() -> Int { return 1 }\n'
try_commit_file "feat(swift): add a new failing case" >/dev/null
out=$(push_stub "test" "FakeTests.testNew" origin HEAD:main)
rc=$?
if [ "$rc" -ne 0 ] && printf '%s' "$out" | grep -qF "new test failure: FakeTests.testNew"; then
  ok "refuses a test failure that is new against main"
else
  not_ok "refuses a test failure that is new against main" "status=$rc output=$out"
fi
resync

rm -f "$repo/.build/main-failing-tests.txt"
stage_content "baseline.swift" 'func b() -> Int { return 1 }\n'
try_commit_file "feat(swift): add a baseline compare case" >/dev/null
out=$(push_stub "test" "FakeTests.testCompute" origin HEAD:main)
rc=$?
if [ "$rc" -eq 0 ] && printf '%s' "$out" | grep -qF "already failing on main: FakeTests.testCompute"; then
  ok "computes the main baseline when the cached list is missing"
else
  not_ok "computes the main baseline when the cached list is missing" "status=$rc output=$out"
fi
resync

rm -f "$repo/.build/main-failing-tests.txt"
base_sha=$(git -C "$repo" rev-parse HEAD)
stage_content "unbuildable.swift" 'func u() -> Int { return 1 }\n'
try_commit_file "feat(swift): add an unbuildable baseline case" >/dev/null
: > "$log"
out=$(PATH="$stub:$PATH" STUB_LOG="$log" STUB_FAIL="test" STUB_FAIL_TEST="FakeTests.testBaseline" STUB_FAIL_BASELINE_BUILD="1" git -C "$repo" push origin HEAD:main 2>&1)
rc=$?
if [ "$rc" -ne 0 ] && printf '%s' "$out" | grep -qF "main does not build"; then
  ok "blocks test failures when main tests do not build"
else
  not_ok "blocks test failures when main tests do not build" "status=$rc output=$out"
fi
resync

stage_content "repairs.swift" 'func r() -> Int { return 1 }\n'
try_commit_file "fix(swift): repair an unbuildable main" >/dev/null
: > "$log"
out=$(PATH="$stub:$PATH" STUB_LOG="$log" STUB_FAIL="" STUB_FAIL_TEST="" STUB_FAIL_BASELINE_BUILD="1" git -C "$repo" push origin HEAD:main 2>&1)
rc=$?
if [ "$rc" -eq 0 ]; then
  ok "allows a push whose own build and tests pass while main tests do not build"
else
  not_ok "allows a push whose own build and tests pass while main tests do not build" "status=$rc output=$out"
fi
resync

stage_content "packages/website/docs/guide.md" '# Guide\n'
try_commit_file "docs(website): add a guide page" >/dev/null
out=$(push_stub "" "" origin HEAD:main)
rc=$?
if [ "$rc" -eq 0 ] && printf '%s' "$out" | grep -qF "node_modules is missing, skipping"; then
  ok "skips the website build when node_modules is missing"
else
  not_ok "skips the website build when node_modules is missing" "status=$rc output=$out"
fi
expect_missing "does not call npm without node_modules" "$(cat "$log")" "npm"
expect_missing "does not run swift for a website-only push" "$(cat "$log")" "swift"
resync

mkdir -p "$repo/packages/website/node_modules"
stage_content "packages/website/docs/notes.md" '# Notes\n'
try_commit_file "docs(website): add a notes page" >/dev/null
out=$(push_stub "" "" origin HEAD:main)
rc=$?
if [ "$rc" -eq 0 ] && printf '%s' "$(cat "$log")" | grep -qF "npm run build cwd=$repo/packages/website"; then
  ok "runs npm run build for a website-only push"
else
  not_ok "runs npm run build for a website-only push" "status=$rc output=$out log=$(cat "$log")"
fi
resync

mkdir -p "$repo/packages/website/node_modules"
stage_content "README.md" '# Readme\n'
try_commit_file "docs(readme): add a readme" >/dev/null
out=$(push_stub "" "" origin HEAD:main)
rc=$?
if [ "$rc" -eq 0 ] && printf '%s' "$(cat "$log")" | grep -qF "npm run build"; then
  ok "runs npm run build for a markdown-only push"
else
  not_ok "runs npm run build for a markdown-only push" "status=$rc output=$out log=$(cat "$log")"
fi
resync

stage_content "branch.txt" 'one\n'
try_commit_file "feat(repo): add a branch file" >/dev/null
out=$(push_stub "" "" origin HEAD:main)
rc=$?
if [ "$rc" -ne 0 ]; then
  not_ok "sets up the fast-forward test" "status=$rc output=$out"
fi
previous=$(git -C "$repo" rev-parse HEAD~1)
git -C "$repo" reset -q --hard "$previous"
stage_content "other.txt" 'two\n'
try_commit_file "feat(repo): add another file" >/dev/null
out=$(push_stub "" "" origin HEAD:main)
rc=$?
if [ "$rc" -ne 0 ] && printf '%s' "$out" | grep -qF "non-fast-forward"; then
  ok "refuses a non-fast-forward push"
else
  not_ok "refuses a non-fast-forward push" "status=$rc output=$out"
fi
resync

out=$(push_stub "" "" origin :main)
rc=$?
if [ "$rc" -ne 0 ] && printf '%s' "$out" | grep -qF "refusing to delete main"; then
  ok "refuses deleting main"
else
  not_ok "refuses deleting main" "status=$rc output=$out"
fi

git -C "$repo" config tla.requiredEmail "git@ralphbibera.com"
git -C "$repo" checkout -q -b side
stage_content "side.txt" 'side\n'
try_commit_file "feat(repo): add a side branch file" >/dev/null
out=$(push_stub "" "" origin side)
rc=$?
if [ "$rc" -ne 0 ] && printf '%s' "$out" | grep -qF "refusing to push branch side"; then
  ok "refuses a branch other than main when requiredEmail is set"
else
  not_ok "refuses a branch other than main when requiredEmail is set" "status=$rc output=$out"
fi
git -C "$repo" config --unset tla.requiredEmail
out=$(push_stub "" "" origin side)
rc=$?
if [ "$rc" -eq 0 ]; then
  ok "allows a side branch when requiredEmail is unset"
else
  not_ok "allows a side branch when requiredEmail is unset" "status=$rc output=$out"
fi
git -C "$repo" checkout -q main
git -C "$repo" branch -q -D side
resync

git -C "$repo" commit -q --allow-empty --no-verify -m "Bad message without a type"
try_commit "feat(repo): add a valid follow up" >/dev/null
out=$(push_stub "" "" origin HEAD:main)
rc=$?
if [ "$rc" -ne 0 ] && printf '%s' "$out" | grep -qF 'subject must be "type(scope): summary"'; then
  ok "re-runs the message check on every pushed commit"
else
  not_ok "re-runs the message check on every pushed commit" "status=$rc output=$out"
fi
resync

printf 'token = %s\n' "$gh_token" > "$repo/leak.txt"
git -C "$repo" add -- leak.txt
git -C "$repo" commit -q --no-verify -m "chore(repo): add a leak"
stage_content "clean2.txt" 'clean\n'
try_commit_file "chore(repo): add a clean file" >/dev/null
out=$(push_stub "" "" origin HEAD:main)
rc=$?
if [ "$rc" -ne 0 ] && printf '%s' "$out" | grep -qF "GitHub token"; then
  ok "re-runs the content check on every pushed commit"
else
  not_ok "re-runs the content check on every pushed commit" "status=$rc output=$out"
fi
resync

git -C "$repo" config tla.requiredEmail "git@ralphbibera.com"
GIT_AUTHOR_EMAIL="other@example.com" GIT_COMMITTER_EMAIL="other@example.com" \
  git -C "$repo" commit -q --allow-empty --no-verify -m "chore(repo): commit from another email"
try_commit "feat(repo): add a valid follow up" >/dev/null
out=$(push_stub "" "" origin HEAD:main)
rc=$?
if [ "$rc" -ne 0 ] && printf '%s' "$out" | grep -qF "git identity"; then
  ok "re-runs the email check on every pushed commit"
else
  not_ok "re-runs the email check on every pushed commit" "status=$rc output=$out"
fi
git -C "$repo" config --unset tla.requiredEmail
resync

resync
base_saved=$(git -C "$repo" rev-parse HEAD)
stage_content "packages/tla-swift/tests/PatchTests.swift" 'import XCTest\nfinal class PatchTests: XCTestCase {}\n'
try_commit_file "feat(swift): add a patch test file" >/dev/null
patch_commit=$(git -C "$repo" rev-parse HEAD)
patch_id=$(git -C "$repo" diff "$base_saved" "$patch_commit" | git -C "$repo" patch-id --stable | awk '{print $1; exit}')
mkdir -p "$repo/.build/push-checked"
printf '%s\n' "$base_saved" > "$repo/.build/push-checked/patch_${patch_id}"
git -C "$repo" reset -q --hard "$base_saved"
stage_content "unrelated.swift" 'func unrelated() -> Int { return 3 }\n'
stage_content "packages/tla-swift/tests/UnrelatedTests.swift" 'import XCTest\nfinal class UnrelatedTests: XCTestCase {}\n'
try_commit_file "feat(swift): add unrelated tests" >/dev/null
out=$(push_stub "" "" origin HEAD:main)
rc=$?
if [ "$rc" -ne 0 ]; then
  not_ok "sets up the rebased patch test" "status=$rc output=$out"
fi
git -C "$repo" cherry-pick "$patch_commit" >/dev/null 2>&1 || not_ok "cherry-picks the tested patch"
new_base=$(git -C "$repo" rev-parse HEAD~1)
out=$(push_stub "" "" origin HEAD:main)
rc=$?
if [ "$rc" -eq 0 ] && printf '%s' "$out" | grep -qF "short run" &&
  grep -qF "swift build --build-tests" "$log" &&
  grep -qF "swift test --skip-build --filter" "$log" &&
  grep -qF "PatchTests" "$log" && grep -qF "UnrelatedTests" "$log"; then
  ok "takes the short path for the same patch rebased over an unrelated commit"
else
  not_ok "takes the short path for the same patch rebased over an unrelated commit" "status=$rc output=$out log=$(cat "$log")"
fi
if [ "$(cat "$repo/.build/push-checked/patch_${patch_id}")" = "$new_base" ]; then
  ok "updates the recorded base after a short pass"
else
  not_ok "updates the recorded base after a short pass" "expected $new_base"
fi
resync

stage_content "packages/tla-swift/tests/PatchTests.swift" 'import XCTest\nfinal class PatchTests: XCTestCase { var value = 2 }\n'
try_commit_file "feat(swift): change the patch test file" >/dev/null
out=$(push_stub "" "" origin HEAD:main)
rc=$?
if [ "$rc" -eq 0 ] && printf '%s' "$out" | grep -qF "full run" &&
  grep -qxF "swift test --skip-build" "$log"; then
  ok "takes the full path for a changed patch"
else
  not_ok "takes the full path for a changed patch" "status=$rc output=$out log=$(cat "$log")"
fi
resync

base_saved=$(git -C "$repo" rev-parse HEAD)
stage_content "buildfix.swift" 'func buildfix() -> Int { return 4 }\n'
try_commit_file "feat(swift): add a build fix patch" >/dev/null
patch_commit=$(git -C "$repo" rev-parse HEAD)
patch_id=$(git -C "$repo" diff "$base_saved" "$patch_commit" | git -C "$repo" patch-id --stable | awk '{print $1; exit}')
printf '%s\n' "$base_saved" > "$repo/.build/push-checked/patch_${patch_id}"
git -C "$repo" reset -q --hard "$base_saved"
stage_content "unrelated2.swift" 'func unrelated2() -> Int { return 5 }\n'
try_commit_file "feat(swift): add a second unrelated change" >/dev/null
out=$(push_stub "" "" origin HEAD:main)
rc=$?
if [ "$rc" -ne 0 ]; then
  not_ok "sets up the broken build short path test" "status=$rc output=$out"
fi
git -C "$repo" cherry-pick "$patch_commit" >/dev/null 2>&1 || not_ok "cherry-picks the broken build patch"
: > "$log"
out=$(PATH="$stub:$PATH" STUB_LOG="$log" STUB_FAIL="build" STUB_FAIL_TEST="" git -C "$repo" push origin HEAD:main 2>&1)
rc=$?
if [ "$rc" -ne 0 ] && printf '%s' "$out" | grep -qF "swift build --build-tests failed"; then
  ok "blocks a broken build on the short path"
else
  not_ok "blocks a broken build on the short path" "status=$rc output=$out"
fi
if [ "$(cat "$repo/.build/push-checked/patch_${patch_id}")" = "$base_saved" ]; then
  ok "keeps the recorded base after a failed short run"
else
  not_ok "keeps the recorded base after a failed short run" "expected $base_saved"
fi
resync

base_saved=$(git -C "$repo" rev-parse HEAD)
stage_content "failingpatch.swift" 'func failingpatch() -> Int { return 6 }\n'
stage_content "packages/tla-swift/tests/ShortFailTests.swift" 'import XCTest\nfinal class ShortFailTests: XCTestCase {}\n'
try_commit_file "feat(swift): add a failing short test patch" >/dev/null
patch_commit=$(git -C "$repo" rev-parse HEAD)
patch_id=$(git -C "$repo" diff "$base_saved" "$patch_commit" | git -C "$repo" patch-id --stable | awk '{print $1; exit}')
printf '%s\n' "$base_saved" > "$repo/.build/push-checked/patch_${patch_id}"
git -C "$repo" reset -q --hard "$base_saved"
stage_content "unrelated3.swift" 'func unrelated3() -> Int { return 7 }\n'
try_commit_file "feat(swift): add a third unrelated change" >/dev/null
out=$(push_stub "" "" origin HEAD:main)
rc=$?
if [ "$rc" -ne 0 ]; then
  not_ok "sets up the failing short test" "status=$rc output=$out"
fi
git -C "$repo" cherry-pick "$patch_commit" >/dev/null 2>&1 || not_ok "cherry-picks the failing test patch"
: > "$log"
out=$(PATH="$stub:$PATH" STUB_LOG="$log" STUB_FAIL="test" STUB_FAIL_TEST="ShortFailTests.testBroken" git -C "$repo" push origin HEAD:main 2>&1)
rc=$?
if [ "$rc" -ne 0 ] && printf '%s' "$out" | grep -qF "swift test --skip-build failed"; then
  ok "blocks a failing changed test on the short path"
else
  not_ok "blocks a failing changed test on the short path" "status=$rc output=$out"
fi
if [ "$(cat "$repo/.build/push-checked/patch_${patch_id}")" = "$base_saved" ]; then
  ok "keeps the recorded base after a failing short test"
else
  not_ok "keeps the recorded base after a failing short test" "expected $base_saved"
fi
resync

base_saved=$(git -C "$repo" rev-parse HEAD)
stage_content "failedfull.swift" 'func failedfull() -> Int { return 8 }\n'
try_commit_file "feat(swift): add a failed full run patch" >/dev/null
patch_commit=$(git -C "$repo" rev-parse HEAD)
patch_id=$(git -C "$repo" diff "$base_saved" "$patch_commit" | git -C "$repo" patch-id --stable | awk '{print $1; exit}')
rm -f "$repo/.build/push-checked/patch_${patch_id}"
: > "$log"
out=$(PATH="$stub:$PATH" STUB_LOG="$log" STUB_FAIL="build" STUB_FAIL_TEST="" git -C "$repo" push origin HEAD:main 2>&1)
rc=$?
if [ "$rc" -ne 0 ] && [ ! -f "$repo/.build/push-checked/patch_${patch_id}" ]; then
  ok "leaves no patch record after a failed full run"
else
  not_ok "leaves no patch record after a failed full run" "status=$rc output=$out"
fi
resync

resync
rm -f "$repo/.build/main-failing-tests.txt"
wt="$tmp/main-worktree"
git -C "$repo" worktree add -q -b wt-check "$wt" HEAD
printf 'worktree\n' > "$wt/worktree-change.swift"
git -C "$wt" add worktree-change.swift
git -C "$wt" commit -q -m "feat(swift): add a worktree baseline case"
: > "$log"
out=$(cd "$wt" && PATH="$stub:$PATH" STUB_LOG="$log" STUB_FAIL="test" STUB_FAIL_TEST="FakeTests.testWorktree" git push origin HEAD:main 2>&1)
rc=$?
if [ "$rc" -eq 0 ] && printf '%s' "$out" | grep -qF "already failing on main: FakeTests.testWorktree"; then
  ok "accepts a test failure already failing on main when pushing from a linked worktree"
else
  not_ok "accepts a test failure already failing on main when pushing from a linked worktree" "status=$rc output=$out"
fi

printf '%d passed, %d failed\n' "$passed" "$failed"
if [ "$failed" -ne 0 ]; then
  exit 1
fi
exit 0
