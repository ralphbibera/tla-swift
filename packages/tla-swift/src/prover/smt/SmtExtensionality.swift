import Foundation

enum SmtPolarity: String {
  case positive = "Positive"
  case negative = "Negative"
  case neither = "Neither"
}

private let UNRESOLVED_TRIGGER = "?trigger"

private let SET_HEADS: Set<String> = [
  UNION, SUBSET, CUP, CAP, SET_MINUS, INT_RANGE, FUN_SET, SEQ,
]

private func units(_ text: String) -> [UInt16] { Array(text.utf16) }

private func sliceUnits(_ units: [UInt16], _ start: Int, _ end: Int) -> String {
  if start >= end { return "" }
  return String(decoding: units[start..<min(end, units.count)], as: UTF16.self)
}

private func hasPrefixUnits(_ units: [UInt16], _ prefix: String, at start: Int) -> Bool {
  let target = Array(prefix.utf16)
  if start < 0 || start + target.count > units.count { return false }
  return Array(units[start..<(start + target.count)]) == target
}

private func indexOfUnits(_ units: [UInt16], _ needle: String, from start: Int) -> Int {
  let target = Array(needle.utf16)
  if target.isEmpty { return start }
  if start < 0 || start >= units.count { return -1 }
  var i = start
  while i + target.count <= units.count {
    if Array(units[i..<(i + target.count)]) == target { return i }
    i += 1
  }
  return -1
}

private func isAllDigits(_ units: [UInt16], _ start: Int, _ end: Int) -> Bool {
  if start >= end { return false }
  for i in start..<end {
    let c = units[i]
    if c < 48 || c > 57 { return false }
  }
  return true
}

private func isSetTerm(_ text: String) -> Bool {
  let u = units(text)
  let len = u.count
  if len < 13 { return false }
  let start = u.first == 40 ? 1 : 0
  if start >= len || u[start] != 115 || !hasPrefixUnits(u, TLA_PREFIX, at: start) {
    return false
  }
  let prefixLen = TLA_PREFIX.utf16.count
  var end = start + prefixLen
  while end < len {
    let c = u[end]
    if c <= 32 || c == 40 || c == 41 { break }
    end += 1
  }
  let head = start == 0 && end == len ? text : sliceUnits(u, start, end)
  if SET_HEADS.contains(head) { return true }
  let headUnits = units(head)
  let tailStart = prefixLen
  guard tailStart < headUnits.count else { return false }
  let ch = headUnits[tailStart]
  if ch == 83 {
    if hasPrefixUnits(headUnits, "SetEnum__", at: tailStart) {
      return isAllDigits(headUnits, tailStart + 9, headUnits.count)
    }
    if hasPrefixUnits(headUnits, "SetSt__flatnd__", at: tailStart) {
      return isAllDigits(headUnits, tailStart + 15, headUnits.count)
    }
    if hasPrefixUnits(headUnits, "SetOf__", at: tailStart) {
      let fIdx = indexOfUnits(headUnits, "__flatnd__", from: tailStart + 7)
      return fIdx != -1
        && isAllDigits(headUnits, tailStart + 7, fIdx)
        && isAllDigits(headUnits, fIdx + 10, headUnits.count)
    }
    return false
  }
  if ch == 80 {
    return hasPrefixUnits(headUnits, "Product__", at: tailStart)
      && isAllDigits(headUnits, tailStart + 9, headUnits.count)
  }
  if ch == 82 { return hasPrefixUnits(headUnits, "RecordSet", at: tailStart) }
  if ch == 33 { return hasPrefixUnits(headUnits, "!RecordSet", at: tailStart) }
  return false
}

func resolveTriggers(_ text: String, _ isTriggered: Bool) -> String {
  let u = units(text)
  let start = indexOfUnits(u, "(\(UNRESOLVED_TRIGGER) ", from: 0)
  if start == -1 { return text }
  let triggeredStart = start + UNRESOLVED_TRIGGER.utf16.count + 2
  let triggeredEnd = getClosing(text, triggeredStart) + 1
  let keptEnd = getClosing(text, triggeredEnd + 1) + 1
  let chosen = isTriggered
    ? sliceUnits(u, triggeredStart, triggeredEnd)
    : sliceUnits(u, triggeredEnd + 1, keptEnd)
  return sliceUnits(u, 0, start) + chosen
    + resolveTriggers(sliceUnits(u, keptEnd + 1, u.count), isTriggered)
}

func getEquality(
  _ left: String, _ right: String, _ polarity: SmtPolarity?, _ isNegated: Bool,
  _ setTrigger: String? = nil
) -> String {
  let kept = isNegated ? "(distinct \(left) \(right))" : "(= \(left) \(right))"
  if polarity == nil && setTrigger == nil && !isSetTerm(left) && !isSetTerm(right) {
    return kept
  }
  if polarity == nil && setTrigger == nil { return kept }
  let triggered = "(\(setTrigger ?? TRIG_EQ) \(left) \(right))"
  let text = isNegated ? "(not \(triggered))" : triggered
  let unresolvedPolarity: SmtPolarity = isNegated ? .positive : .negative
  return polarity == unresolvedPolarity ? "(\(UNRESOLVED_TRIGGER) \(text) \(kept))" : text
}
