#!/bin/sh
# Validate every commit in a revision range with the same checks as the hooks.
# Usage: scripts/check-commits.sh <base>..<head> | <rev>
set -u

script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)

base=
head=
if [ "$#" -ge 2 ]; then
  base=$1
  head=$2
elif [ "$#" -eq 1 ]; then
  case "$1" in
    *..*)
      base=${1%%..*}
      head=${1#*..}
      ;;
    *) head=$1 ;;
  esac
else
  head=HEAD
fi

if [ -n "$base" ]; then
  case "$base" in
    *[!0]*) ;;
    *) base= ;;
  esac
fi

if [ -n "$base" ]; then
  commits=$(git rev-list --reverse "$base..$head") || exit 2
else
  commits=$(git rev-list --reverse "$head") || exit 2
fi

status=0
output=
msg_file=$(mktemp "${TMPDIR:-/tmp}/check-commits.XXXXXX") || exit 2
trap 'rm -f "$msg_file"' EXIT INT TERM

for commit in $commits; do
  git log -1 --format=%B "$commit" > "$msg_file"
  if output=$(sh "$script_dir/check-commit-message.sh" "$msg_file" 2>&1); then
    :
  else
    printf '%s\n' "$output" | sed "s|^|commit $commit: |" >&2
    status=1
  fi
  if output=$(sh "$script_dir/check-staged.sh" --commit "$commit" 2>&1); then
    :
  else
    printf '%s\n' "$output" | sed "s|^|commit $commit: |" >&2
    status=1
  fi
done

exit "$status"
