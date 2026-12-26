#!/bin/sh
# Enable the repository git hooks for this clone.
set -eu

root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$root"
git config core.hooksPath .githooks
chmod +x .githooks/commit-msg .githooks/pre-commit .githooks/pre-push 2>/dev/null || true
echo "git hooks enabled: core.hooksPath=$(git config core.hooksPath)"
