import Foundation

struct SmtSite {
  var depth: Int
  var isOmitted: Bool
}

struct SmtFlattened {
  var symbol: String
  var kind: String
  var visit: String
  var getLines: (Set<String>) -> [String]
}

struct SmtOmittedFact {
  var omitted: String
}

enum SmtEntry {
  case string(String)
  case flattened(SmtFlattened)
  case omitted(SmtOmittedFact)
}

func getDepth(_ variable: String) -> Int {
  let units = Array(variable.utf16)
  let hash = units.lastIndex(of: 35)
  let start = (hash ?? -1) + 1
  let suffix = String(decoding: units[start...], as: UTF16.self)
  return Int(suffix) ?? 0
}

let UNPRIMABLE = "?unprimable"

private func utf16Slice(_ text: String, _ start: Int, _ end: Int) -> String {
  let units = Array(text.utf16)
  if start >= end { return "" }
  return String(decoding: units[start..<min(end, units.count)], as: UTF16.self)
}

private func findUtf16(_ needle: String, in units: [UInt16], from start: Int) -> Int {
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
  let prefix = "(\(UNPRIMABLE) "
  let start = findUtf16(prefix, in: units, from: 0)
  if start == -1 { return text }
  let end = getClosing(text, start)
  let innerStart = start + prefix.utf16.count
  return utf16Slice(text, 0, start)
    + removeUnprimable(utf16Slice(text, innerStart, end))
    + removeUnprimable(utf16Slice(text, end + 1, units.count))
}

private let flatKeyRegex = try! NSRegularExpression(pattern: "[^\\s()]+#(\\d+)")

private func getFlatKey(_ text: String, _ depth: Int) -> String? {
  if text.contains("(forall ") || text.contains("(exists ") || text.contains("(ite ")
    || text.contains("(let ")
  {
    return nil
  }
  let ns = text as NSString
  let matches = flatKeyRegex.matches(in: text, range: NSRange(location: 0, length: ns.length))
  if matches.isEmpty { return text }
  var out = ""
  var last = 0
  for match in matches {
    out += ns.substring(with: NSRange(location: last, length: match.range.location - last))
    let found = ns.substring(with: match.range(at: 1))
    let value = Int(found) ?? 0
    out += value < depth ? "#" : "#\(value - depth)"
    last = match.range.location + match.range.length
  }
  out += ns.substring(from: last)
  return out
}

final class SmtFlattener {
  private(set) var flattened: [String: SmtFlattened] = [:]
  private var flatKeys: [String: SmtFlattened] = [:]
  private var blueprintCount = 0
  private var introduced: [SmtFlattened] = []

  func flatten(
    _ kind: String,
    _ visit: String,
    _ site: SmtSite,
    _ getAxioms: @escaping (String, Set<String>) -> [SmtAxiom],
    _ sorts: [String],
    _ explicitName: String? = nil
  ) -> String {
    let name = explicitName ?? "TLA__\(kind)"
    if site.isOmitted {
      let symbol = formatName("\(name)_omitted_\(flattened.count)")
      flattened[symbol] = SmtFlattened(
        symbol: symbol, kind: kind, visit: removeUnprimable(visit), getLines: { _ in [] })
      return symbol
    }
    let key = getFlatKey("\(name) \(visit)", site.depth)
    blueprintCount += 1
    if let key, let known = flatKeys[key] { return known.symbol }
    let raw = "\(name)_flatnd_\(blueprintCount)"
    let symbol = formatName(raw)
    let flat = SmtFlattened(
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
    flattened[symbol] = flat
    introduced.append(flat)
    return symbol
  }

  func takeIntroduced() -> [SmtFlattened] {
    let result = introduced
    introduced.removeAll()
    return result
  }
}

func createFlattener() -> SmtFlattener {
  SmtFlattener()
}
