#!/bin/sh
set -u

root=$(git rev-parse --show-toplevel 2>/dev/null) || {
  echo "regression: not inside a git repository" >&2
  exit 1
}
cd "$root" || exit 1

fixtures=${TLA_FIXTURES:-}
if [ -z "$fixtures" ]; then
  fixtures=$(git config --get tla.fixtures 2>/dev/null || true)
fi
if [ -z "$fixtures" ] || [ ! -d "$fixtures" ]; then
  if [ "${TLA_NO_FIXTURES:-}" = 1 ]; then
    echo "regression: TLA_NO_FIXTURES=1, skipping fixture sample" >&2
    exit 0
  fi
  echo "regression: TLA+ fixtures are missing; run: git config tla.fixtures <tla-ts>/packages/conformance/test/tlc" >&2
  exit 1
fi

runner=.build/debug/conformance
checker=.build/debug/tla
if [ ! -x "$runner" ] || [ ! -x "$checker" ]; then
  echo "regression: missing debug binaries; build first" >&2
  exit 1
fi

jobs=${TLA_JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)}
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
