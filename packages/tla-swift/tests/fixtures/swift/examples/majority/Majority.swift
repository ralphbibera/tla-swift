enum Value {
  case a, b, c
}

var seq: [Value] = []
var i: Int = 0
var cand: Value
var cnt: Int = 0

/// @fair
func next() {
  if i >= seq.count { return }
  let value = seq[i]
  i += 1
  if cnt == 0 {
    cand = value
    cnt = 1
  } else if cand == value {
    cnt += 1
  } else {
    cnt -= 1
  }
}

private func occurrencesBefore(_ value: Value, _ end: Int) -> Int {
  return seq[0..<end].filter { $0 == value }.count
}

/// @always
func typeOK() -> Bool {
  return i >= 0 && i <= seq.count && cnt >= 0
}

/// @always
func correct() -> Bool {
  return i < seq.count || ([.a, .b, .c].allSatisfy { value in
    2 * occurrencesBefore(value, seq.count) <= seq.count || value == cand
  })
}

/// @always
func inv() -> Bool {
  return cnt <= occurrencesBefore(cand, i)
    && 2 * (occurrencesBefore(cand, i) - cnt) <= i - cnt
    && [.a, .b, .c].allSatisfy { value in
      value == cand || 2 * occurrencesBefore(value, i) <= i - cnt
    }
}
