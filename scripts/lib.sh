# Shared helpers for the repository check scripts. POSIX sh.

# Print one "line<TAB>pattern" record for each line of a file that contains a
# tla.blockedPattern, matched case-insensitively as a literal string.
blocked_pattern_hits() {
  target=$1
  git config --get-all tla.blockedPattern 2>/dev/null | awk '
    FILENAME == "-" {
      if (NF) {
        count++
        pattern[count] = tolower($0)
      }
      next
    }
    {
      text = tolower($0)
      for (i = 1; i <= count; i++) {
        if (index(text, pattern[i]) > 0) {
          printf "%d\t%s\n", FNR, pattern[i]
          break
        }
      }
    }
  ' - "$target"
}

# Print the address between angle brackets in a git identity string.
ident_email() {
  printf '%s' "$1" | sed -n 's/.*<\([^>]*\)>.*/\1/p'
}
