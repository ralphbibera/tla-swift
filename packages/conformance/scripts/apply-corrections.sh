#!/usr/bin/env bash
# Usage: apply-corrections.sh FIXTURES, the packages/conformance/test folder of a tla-ts checkout
set -euo pipefail

fixtures=$1
cd "$(dirname "${BASH_SOURCE[0]}")/../corrections"

while IFS= read -r correction; do
  fixture="$fixtures/${correction%.yaml}.tla"
  if grep -q '^correct:$' "$fixture"; then
    echo "$fixture already has a correction" >&2
    exit 1
  fi
  awk -v correction="$correction" '
    !done && /^---\*\)$/ {
      while ((getline line < correction) > 0) print line
      done = 1
    }
    { print }
  ' "$fixture" > "$fixture.corrected"
  mv "$fixture.corrected" "$fixture"
  echo "Corrected ${correction%.yaml}"
done < <(find . -name '*.yaml' | sed 's#^\./##' | sort)
