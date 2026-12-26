#!/bin/sh
# Check staged changes against the repository rules.
# With --commit <rev>, check the changes and identity of one commit instead.
set -u

script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
. "$script_dir/lib.sh"

mode=cached
rev=
if [ "${1:-}" = "--commit" ]; then
  if [ -z "${2:-}" ]; then
    echo "check: --commit needs a revision" >&2
    exit 2
  fi
  mode=commit
  rev=$2
fi

tmp_dir=$(mktemp -d "${TMPDIR:-/tmp}/check-staged.XXXXXX") || exit 2
trap 'rm -rf "$tmp_dir"' EXIT INT TERM

status=0
say() {
  echo "$1" >&2
  status=1
}

patterns="$tmp_dir/patterns"
git config --get-all tla.blockedPattern 2>/dev/null | awk 'NF' > "$patterns" || true

check_path() {
  path=$1 state=$2
  base=${path##*/}
  case "$path" in
    .build/* | */.build/*)
      say "$path: build output must not be committed"; return ;;
    node_modules/* | */node_modules/*)
      say "$path: build output must not be committed"; return ;;
    dist/* | */dist/*)
      say "$path: build output must not be committed"; return ;;
    DerivedData/* | */DerivedData/* | .swiftpm/* | */.swiftpm/*)
      say "$path: build output must not be committed"; return ;;
    *.o | *.class | *.swiftmodule)
      say "$path: build output must not be committed"; return ;;
  esac
  case "$base" in
    *.log)
      say "$path: log file must not be committed"; return ;;
    .DS_Store)
      say "$path: .DS_Store must not be committed"; return ;;
    *.orig | *.rej)
      say "$path: patch backup must not be committed"; return ;;
    *_TTrace_*)
      say "$path: trace file must not be committed"; return ;;
    _Temp*)
      say "$path: temporary file must not be committed"; return ;;
  esac
  case "$path" in
    states/* | */states/*)
      say "$path: states folder must not be committed"; return ;;
  esac
  if [ "$state" = A ]; then
    if [ "$mode" = cached ]; then
      blob=":$path"
    else
      blob="$rev:$path"
    fi
    size=$(git cat-file -s "$blob" 2>/dev/null || echo 0)
    if [ "$size" -gt 1048576 ]; then
      say "$path: new file is $size bytes, limit is 1 MB"
    fi
  fi
}

check_added_lines() {
  path=$1
  diff_file="$tmp_dir/diff"
  added="$tmp_dir/added"
  skips="$tmp_dir/skips"
  findings="$tmp_dir/findings"
  : > "$skips"
  : > "$findings"

  if [ "$mode" = cached ]; then
    git diff --cached --no-renames --no-color --no-ext-diff --no-textconv --unified=0 -- "$path" > "$diff_file"
  else
    git diff-tree -p --root --no-commit-id --no-renames --no-color --no-ext-diff --no-textconv --unified=0 "$rev" -- "$path" > "$diff_file"
  fi
  if [ ! -s "$diff_file" ]; then
    return 0
  fi

  awk '
    /^@@ / {
      start = $2
      sub(/^\+/, "", start)
      sub(/,.*/, "", start)
      line = start + 0
      in_hunk = 1
      next
    }
    in_hunk && substr($0, 1, 1) == "+" {
      printf "%d\t%s\n", line, substr($0, 2)
      line++
    }
  ' "$diff_file" > "$added"
  if [ ! -s "$added" ]; then
    return 0
  fi

  case "$path" in
    *.swift)
      if [ "$mode" = cached ]; then
        git show ":$path" > "$tmp_dir/file" 2>/dev/null
      else
        git show "$rev:$path" > "$tmp_dir/file" 2>/dev/null
      fi
      awk '
        BEGIN { inside = 0 }
        {
          tokens = gsub(/"""/, "&")
          if (inside) {
            if (tokens % 2 == 1) {
              inside = 0
            } else {
              print FNR
            }
          } else if (tokens % 2 == 1) {
            inside = 1
          }
        }
      ' "$tmp_dir/file" > "$skips"
      ;;
  esac

  awk -v path="$path" -v patfile="$patterns" -v skipfile="$skips" '
    function flag(ln, reason) {
      printf "%s:%d: %s\n", path, ln, reason
      bad = 1
    }
    function has_prefixed_secret(line, prefix, minlen,    pos, rest) {
      pos = index(line, prefix)
      if (pos == 0) return 0
      rest = substr(line, pos + length(prefix))
      if (match(rest, /^[A-Za-z0-9_]+/) && RLENGTH >= minlen) return 1
      return 0
    }
    BEGIN { is_swift = (path ~ /\.swift$/) }
    FILENAME == patfile {
      if (NF) {
        count++
        pattern[count] = tolower($0)
      }
      next
    }
    FILENAME == skipfile {
      skip[$1] = 1
      next
    }
    {
      tab = index($0, "\t")
      ln = substr($0, 1, tab - 1) + 0
      line = substr($0, tab + 1)
      in_string = (ln in skip)
      if (!in_string) {
        if (line ~ /^(<<<<<<<|=======|>>>>>>>)/) flag(ln, "conflict marker")
        if (line ~ /[ \t]+$/) flag(ln, "trailing whitespace")
      }
      if (has_prefixed_secret(line, "ghp_", 20) || has_prefixed_secret(line, "gho_", 20) || has_prefixed_secret(line, "ghu_", 20) || has_prefixed_secret(line, "ghs_", 20) || has_prefixed_secret(line, "ghr_", 20) || has_prefixed_secret(line, "github_pat_", 20)) flag(ln, "GitHub token")
      if (match(line, /(AKIA|ASIA)[0-9A-Z]+/) && RLENGTH >= 20) flag(ln, "AWS access key")
      if (line ~ /-----BEGIN [A-Z ]+PRIVATE KEY-----/) flag(ln, "private key header")
      if (match(line, /xox[abprs]-[A-Za-z0-9-]+/) && RLENGTH >= 15) flag(ln, "Slack token")
      if (has_prefixed_secret(line, "AIza", 30)) flag(ln, "Google API key")
      lowered = tolower(line)
      for (i = 1; i <= count; i++) {
        if (index(lowered, pattern[i]) > 0) {
          flag(ln, "matches blocked pattern \"" pattern[i] "\"")
          break
        }
      }
      if (is_swift && !in_string) {
        if (line ~ /(^|[^A-Za-z0-9_])try!/) flag(ln, "try!")
        if (line ~ /(^|[^A-Za-z0-9_])as!/) flag(ln, "as!")
        if (line ~ /\/\/.*(TODO|FIXME)/) flag(ln, "TODO or FIXME comment")
        if (line ~ /fatalError\(/ && line ~ /(not implemented|[Uu]nimplemented|placeholder|not supported yet|TODO|FIXME)/) flag(ln, "fatalError placeholder")
        if (line ~ /\/(Users|home)\/[A-Za-z0-9._-]/) flag(ln, "home folder path")
      }
    }
  ' "$patterns" "$skips" "$added" > "$findings"

  if [ -s "$findings" ]; then
    cat "$findings" >&2
    status=1
  fi
}

check_email_value() {
  label=$1
  value=$2
  required=$3
  value_lower=$(printf '%s' "$value" | tr '[:upper:]' '[:lower:]')
  if [ "$value_lower" != "$required" ]; then
    say "git identity: $label email is <$value>, required is <$required>"
  fi
}

check_identity() {
  required=$(git config --get tla.requiredEmail 2>/dev/null || true)
  if [ -z "$required" ]; then
    return 0
  fi
  required=$(printf '%s' "$required" | tr '[:upper:]' '[:lower:]')
  if [ "$mode" = cached ]; then
    author=$(git var GIT_AUTHOR_IDENT 2>/dev/null || true)
    committer=$(git var GIT_COMMITTER_IDENT 2>/dev/null || true)
    check_email_value author "$(ident_email "$author")" "$required"
    check_email_value committer "$(ident_email "$committer")" "$required"
  else
    author=$(git log -1 --format=%ae "$rev")
    committer=$(git log -1 --format=%ce "$rev")
    check_email_value author "$author" "$required"
    check_email_value committer "$committer" "$required"
  fi
}

list="$tmp_dir/files"
if [ "$mode" = cached ]; then
  git diff --cached --name-status --no-renames > "$list" || exit 2
else
  git diff-tree --root --no-commit-id --name-status --no-renames -r "$rev" > "$list" || exit 2
fi

while IFS= read -r entry; do
  if [ -z "$entry" ]; then
    continue
  fi
  state=$(printf '%s' "$entry" | cut -f1)
  path=$(printf '%s' "$entry" | cut -f2-)
  if [ "$state" = D ]; then
    continue
  fi
  check_path "$path" "$state"
  check_added_lines "$path"
done < "$list"

check_identity

exit "$status"
