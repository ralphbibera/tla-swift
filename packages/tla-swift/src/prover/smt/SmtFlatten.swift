/// tla-ts src/prover/smt/flatten.ts

struct Site {
  var depth: Int
  var isOmitted: Bool
}

struct Flattened {
  var symbol: String
  var kind: String
  var visit: String
  var getLines: (Set<String>) -> [String]
}

struct OmittedFact {
  var omitted: String
}

enum Entry {
  case string(String)
  case flattened(Flattened)
  case omitted(OmittedFact)
}

func getDepth(_ variable: String) -> Int {
  let units = Array(variable.utf16)
  let hash = units.lastIndex(of: 35)
  let start = (hash ?? -1) + 1
  let suffix = String(decoding: units[start...], as: UTF16.self)
  return Int(suffix) ?? 0
}

let unprimable = "?unprimable"

private func utf16Slice(_ text: String, _ start: Int, _ end: Int) -> String {
  let units = Array(text.utf16)
  if start >= end { return "" }
  return String(decoding: units[start..<min(end, units.count)], as: UTF16.self)
}

private func findUtf16(_ needle: String, _ units: [UInt16], _ start: Int) -> Int {
  let target = Array(needle.utf16)
  if target.isEmpty { return start <= units.count ? start : -1 }
  if start >= units.count { return -1 }
  var index = max(0, start)
  while index + target.count <= units.count {
    if Array(units[index..<(index + target.count)]) == target { return index }
    index += 1
  }
  return -1
}

func removeUnprimable(_ text: String) -> String {
  let units = Array(text.utf16)
  let prefix = "(\(unprimable) "
  let start = findUtf16(prefix, units, 0)
  if start == -1 { return text }
  let end = getClosing(text, start)
  let innerStart = start + prefix.utf16.count
  return utf16Slice(text, 0, start)
    + removeUnprimable(utf16Slice(text, innerStart, end))
    + removeUnprimable(utf16Slice(text, end + 1, units.count))
}

private func isVariableSeparator(_ unit: UInt16) -> Bool {
  switch unit {
  case 9...13, 32, 40, 41, 0xa0, 0x1680, 0x2000...0x200a, 0x2028, 0x2029, 0x202f, 0x205f, 0x3000,
    0xfeff:
    return true
  default:
    return false
  }
}

func getVariableMatches(_ units: [UInt16]) -> [(start: Int, digits: Int, end: Int)] {
  var matches: [(start: Int, digits: Int, end: Int)] = []
  var i = 0
  while i < units.count {
    if isVariableSeparator(units[i]) {
      i += 1
      continue
    }
    let start = i
    while i < units.count && !isVariableSeparator(units[i]) { i += 1 }
    let stop = i
    var j = stop - 2
    while j > start {
      if units[j] == 35 && units[j + 1] >= 48 && units[j + 1] <= 57 {
        var end = j + 2
        while end < stop && units[end] >= 48 && units[end] <= 57 { end += 1 }
        matches.append((start, j + 1, end))
        break
      }
      j -= 1
    }
  }
  return matches
}

private func getFlatKey(_ text: String, _ depth: Int) -> String? {
  let units = Array(text.utf16)
  if ["(forall ", "(exists ", "(ite ", "(let "].contains(where: { findUtf16($0, units, 0) != -1 }) {
    return nil
  }
  var out = ""
  var last = 0
  for match in getVariableMatches(units) {
    out += String(decoding: units[last..<match.start], as: UTF16.self)
    let found = String(decoding: units[match.digits..<match.end], as: UTF16.self)
    let value = Int(found) ?? Int.max
    out += value < depth ? "#" : "#\(value - depth)"
    last = match.end
  }
  return out + String(decoding: units[last...], as: UTF16.self)
}

final class Flattener {
  let flattened = OrderedMap<String, Flattened>()
  private var flatKeys: [String: Flattened] = [:]
  private var blueprintCount = 0
  private var introduced: [Flattened] = []

  func flatten(
    _ kind: String,
    _ visit: String,
    _ site: Site,
    _ getAxioms: @escaping (String, Set<String>) -> [Axiom],
    _ sorts: [String],
    _ explicitName: String? = nil
  ) -> String {
    let name = explicitName ?? "TLA__\(kind)"
    if site.isOmitted {
      let symbol = formatName("\(name)_omitted_\(flattened.size)")
      flattened.set(
        symbol,
        Flattened(
          symbol: symbol, kind: kind, visit: removeUnprimable(visit), getLines: { _ in [] }))
      return symbol
    }
    let key = getFlatKey("\(name) \(visit)", site.depth)
    // tlapm's Flatten.new_bp_id counts every application, even one that reuses a symbol.
    blueprintCount += 1
    if let key, let known = flatKeys[key] { return known.symbol }
    let raw = "\(name)_flatnd_\(blueprintCount)"
    let symbol = formatName(raw)
    let flat = Flattened(
      symbol: symbol,
      kind: kind,
      visit: removeUnprimable(visit),
      getLines: { axioms in
        let declaration = "(declare-fun \(symbol) (\(sorts.joined(separator: " "))) Idv)"
        let assertions = getAxioms(symbol, axioms).map { entry in
          "(assert (! \(removeUnprimable(entry.formula ?? "")) :named |\(entry.label) \(raw)|))"
        }
        return [declaration] + assertions
      })
    if let key { flatKeys[key] = flat }
    flattened.set(symbol, flat)
    introduced.append(flat)
    return symbol
  }

  func takeIntroduced() -> [Flattened] {
    let result = introduced
    introduced.removeAll()
    return result
  }
}

func createFlattener() -> Flattener {
  Flattener()
}
