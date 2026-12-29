/// tla-ts src/prover/smt/extensionality.ts

enum Polarity { case positive, negative, neither }

private let unresolvedTrigger = "?trigger"

private let setHeads: Set<String> = [
  union, subset, cup, cap, setMinus, intRange, funSet, seq,
]

private let tlaPrefixBytes = Array(tlaPrefix.utf8)

private func hasPart(_ units: [UInt8], _ part: String, _ start: Int) -> Bool {
  if start >= units.count { return false }
  return units[start...].starts(with: Array(part.utf8))
}

private func isAllDigits(_ s: [UInt8], _ start: Int, _ end: Int) -> Bool {
  if start >= end { return false }
  var i = start
  while i < end {
    let c = s[i]
    if c < 48 || c > 57 { return false }
    i += 1
  }
  return true
}

private func isSetTerm(_ text: String) -> Bool {
  let len = text.utf16.count
  if len < 13 { return false }
  let units = Array(text.utf8)
  let start = units[0] == 40 ? 1 : 0
  if units[start] != 115 || !units[start...].starts(with: tlaPrefixBytes) { return false }
  var end = start + tlaPrefixBytes.count
  while end < units.count {
    let c = units[end]
    if c <= 32 || c == 40 || c == 41 { break }
    end += 1
  }
  let head = Array(units[start..<end])
  if setHeads.contains(String(decoding: head, as: UTF8.self)) { return true }
  let tailStart = tlaPrefixBytes.count
  let ch = tailStart < head.count ? head[tailStart] : 0
  if ch == 83 {
    // SetEnum__\d+, SetSt__flatnd__\d+, SetOf__\d+__flatnd__\d+
    if hasPart(head, "SetEnum__", tailStart) {
      return isAllDigits(head, tailStart + 9, head.count)
    }
    if hasPart(head, "SetSt__flatnd__", tailStart) {
      return isAllDigits(head, tailStart + 15, head.count)
    }
    if hasPart(head, "SetOf__", tailStart) {
      var fIdx = -1
      var index = tailStart + 7
      while index < head.count {
        if hasPart(head, "__flatnd__", index) {
          fIdx = index
          break
        }
        index += 1
      }
      return fIdx != -1
        && isAllDigits(head, tailStart + 7, fIdx)
        && isAllDigits(head, fIdx + 10, head.count)
    }
    return false
  }
  if ch == 80 {
    // Product__\d+
    return hasPart(head, "Product__", tailStart) && isAllDigits(head, tailStart + 9, head.count)
  }
  if ch == 82 { return hasPart(head, "RecordSet", tailStart) }
  if ch == 33 { return hasPart(head, "!RecordSet", tailStart) }
  return false
}

private func getSlice(_ units: [UInt16], _ start: Int, _ end: Int) -> String {
  let from = min(max(start, 0), units.count)
  let to = min(max(end, 0), units.count)
  if from >= to { return "" }
  return String(decoding: units[from..<to], as: UTF16.self)
}

func resolveTriggers(_ text: String, _ isTriggered: Bool) -> String {
  let units = Array(text.utf16)
  let marker = Array("(\(unresolvedTrigger) ".utf16)
  var start = -1
  var index = 0
  while index + marker.count <= units.count {
    if units[index...].starts(with: marker) {
      start = index
      break
    }
    index += 1
  }
  if start == -1 { return text }
  let triggeredStart = start + unresolvedTrigger.utf16.count + 2
  let triggeredEnd = getClosing(text, triggeredStart) + 1
  let keptEnd = getClosing(text, triggeredEnd + 1) + 1
  let chosen =
    isTriggered
    ? getSlice(units, triggeredStart, triggeredEnd)
    : getSlice(units, triggeredEnd + 1, keptEnd)
  return getSlice(units, 0, start) + chosen
    + resolveTriggers(getSlice(units, keptEnd + 1, units.count), isTriggered)
}

func smtGetEquality(
  _ left: String, _ right: String, _ polarity: Polarity?, _ isNegated: Bool,
  _ setTrigger: String? = nil
) -> String {
  let kept = isNegated ? "(distinct \(left) \(right))" : "(= \(left) \(right))"
  if polarity == nil || (setTrigger == nil && !isSetTerm(left) && !isSetTerm(right)) {
    return kept
  }
  let triggered = "(\(setTrigger ?? trigEq) \(left) \(right))"
  let text = isNegated ? "(not \(triggered))" : triggered
  if polarity == (isNegated ? .positive : .negative) {
    return "(\(unresolvedTrigger) \(text) \(kept))"
  }
  return text
}
