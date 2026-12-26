#!/bin/sh
# Check a commit message file against the repository rules.
# Usage: scripts/check-commit-message.sh <message-file>
set -u

script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
. "$script_dir/lib.sh"

msg_file=${1:-}
if [ -z "$msg_file" ] || [ ! -f "$msg_file" ]; then
  echo "commit message: expected a message file argument" >&2
  exit 2
fi

cleaned=$(mktemp "${TMPDIR:-/tmp}/check-commit.XXXXXX") || exit 2
trap 'rm -f "$cleaned"' EXIT INT TERM

awk '
  $0 == "# ------------------------ >8 ------------------------" { exit }
  /^#/ { next }
  { print }
' "$msg_file" > "$cleaned"

status=0
report() {
  echo "commit message: $1" >&2
  status=1
}

subject=$(awk 'NF { print; exit }' "$cleaned")
if [ -z "$subject" ]; then
  report "message is empty"
  exit 1
fi

case "$subject" in
  Merge | Merge\ *) report "merge commits are not allowed on main" ;;
esac
case "$subject" in
  fixup!* | squash!* | amend!*) report "fixup, squash and amend commits are not allowed on main" ;;
esac

if printf '%s\n' "$subject" | grep -Eq '^(feat|fix|perf|refactor|test|docs|build|ci|chore)(\([A-Za-z0-9._/-]+\))?: .+'; then
  summary=${subject#*: }
  first_word=${summary%% *}
  verbs='Add Allow Apply Avoid Build Bump Cache Change Check Clarify Clean Compare Convert Copy Create Delete Detect Disable Document Drop Emit Enable Ensure Expand Expose Extract Fail Fix Guard Handle Hide Ignore Implement Improve Include Increase Introduce Keep Limit Load Log Make Mark Match Mention Merge Move Normalize Omit Optimize Parse Pass Port Preserve Prevent Print Reduce Refactor Reject Release Remove Rename Replace Report Resolve Restore Return Revert Rewrite Run Set Simplify Skip Sort Speed Split Start Stop Store Support Switch Test Throw Tighten Track Trim Unify Update Upgrade Use Validate Wrap Write'
  case " $verbs " in
    *" $first_word "*)
      report "subject summary must start with a lowercase verb, not \"$first_word\"" ;;
  esac
else
  report "subject must be \"type(scope): summary\" with type feat, fix, perf, refactor, test, docs, build, ci or chore"
fi

length=$(printf '%s' "$subject" | wc -m | tr -d '[:space:]')
if [ "$length" -gt 100 ]; then
  report "subject is $length characters, limit is 100"
fi

case "$subject" in
  *.) report "subject must not end with a period" ;;
esac

if grep -Eqi '^[[:space:]]*co-authored-by:.*\[bot\]' "$cleaned"; then
  report "message has a Co-authored-by line naming a bot"
fi

if grep -Eqi '(^|[^[:alpha:]])generated (with|by)([^[:alpha:]]|$)' "$cleaned"; then
  report "message has a Generated with/by line"
fi

hits=$(blocked_pattern_hits "$cleaned")
if [ -n "$hits" ]; then
  hit=$(printf '%s\n' "$hits" | head -n 1)
  line=$(printf '%s' "$hit" | cut -f1)
  pattern=$(printf '%s' "$hit" | cut -f2-)
  report "line $line matches blocked pattern \"$pattern\""
fi

exit "$status"
