#!/bin/sh
set -u

root=$(git rev-parse --show-toplevel 2>/dev/null) || {
  echo "regression: not inside a git repository; skipping"
  exit 0
}
cd "$root" || exit 1

fixtures=${TLA_FIXTURES:-}
if [ -z "$fixtures" ]; then
  fixtures=$(git config --get tla.fixtures 2>/dev/null || true)
fi
if [ -z "$fixtures" ] || [ ! -d "$fixtures" ]; then
  echo "regression: set git config tla.fixtures to the tla-ts TLC fixtures directory; skipping"
  exit 0
fi

runner=.build/debug/conformance
checker=.build/debug/tla
if [ ! -x "$runner" ] || [ ! -x "$checker" ]; then
  echo "regression: missing debug binaries; build first" >&2
  exit 1
fi

jobs=$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)
sample=${REGRESSION_SAMPLE:-scripts/regression-sample.txt}
log=$(mktemp "${TMPDIR:-/tmp}/tla-swift-regression.XXXXXX") || exit 1
trap 'rm -f "$log"' EXIT HUP INT TERM

"$runner" --tla "$checker" --jobs "$jobs" --list "$sample" "$fixtures" \
  > "$log" 2>&1
status=$?
if [ "$status" -eq 0 ]; then
  count=$(wc -l < "$sample" | tr -d ' ')
  echo "regression: $count fixtures passed"
  exit 0
fi
if [ "$status" -gt 1 ]; then
  cat "$log" >&2
  exit 1
fi
grep '^FAIL ' "$log" || cat "$log" >&2
exit 1
