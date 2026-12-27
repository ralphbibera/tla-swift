import Foundation
struct PragmaSetting {
  let hint: String
  let value: PragmaValue
  let location: Locus
}

enum PragmaValue {
  case `default`
  case string(String)
  case float(Double)
}

struct OldMethod {
  var name: String
  var tactic: String?
  var timeout: Double?
}

let OLD_METHODS: [String: String] = [
  "smt": "smt", "cvc3": "cvc3", "yices": "yices", "z3": "z3", "cooper": "cooper",
  "presburger": "cooper", "fail": "fail", "smt2lib": "smt", "smt2z3": "z3", "smt3": "smt",
  "z33": "z3", "cvc33": "cvc33", "yices3": "yices3", "verit": "verit", "zipper": "zipper",
  "spass": "spass", "tptp": "tptp", "ls4": "ls4", "expandenabled": "expandenabled",
  "expandcdot": "expandcdot", "autouse": "autouse", "lambdify": "lambdify",
  "enabledaxioms": "enabledaxioms", "levelcomparison": "levelcomparison", "trivial": "trivial",
]

typealias PragmaSettings = [PragmaSetting]

struct SourceASTToken {
  var text: String
  var location: Locus?
}

final class Pragmas {
  let file: String
  var oldNames: [String: String] = OLD_METHODS
  var settings: [ObjectIdentifier: [[PragmaSetting]]] = [:]
  var methods: [ObjectIdentifier: OldMethod] = [:]
  var suppressions: [ObjectIdentifier: SourceASTToken] = [:]

  init(file: String) { self.file = file }
}

func createPragmas(_ file: String) -> Pragmas {
  Pragmas(file: file)
}

private struct PragmaCursor {
  let units: [Character]
  var index: Int

  var atEnd: Bool { index >= units.count }

  mutating func skipWhitespace() {
    while index < units.count, units[index].isWhitespace { index += 1 }
  }

  func starts(with text: String) -> Bool {
    let target = Array(text)
    guard index + target.count <= units.count else { return false }
    for offset in 0..<target.count where units[index + offset] != target[offset] {
      return false
    }
    return true
  }

  mutating func take(_ count: Int) {
    index += count
  }

  mutating func identifier() -> String? {
    guard index < units.count else { return nil }
    let first = units[index]
    guard first == "_" || first.isLetter else { return nil }
    var result = ""
    while index < units.count {
      let character = units[index]
      guard character == "_" || character.isLetter || character.isNumber else { break }
      result.append(character)
      index += 1
    }
    return result
  }
}

private func getPragmaLocation(_ source: String, _ offset: Int, _ length: Int, _ file: String)
  -> Locus
{
  var line = 1
  var column = 1
  for character in source.prefix(offset) {
    if character == "\n" {
      line += 1
      column = 1
    } else {
      column += 1
    }
  }
  return Locus(
    file: file, startLine: line, startColumn: column, endLine: line,
    endColumn: column + length)
}

private func parsePragmaValue(_ cursor: inout PragmaCursor, _ source: String) -> PragmaValue? {
  cursor.skipWhitespace()
  guard !cursor.atEnd else { return nil }
  if cursor.units[cursor.index] == "@" {
    cursor.index += 1
    return .default
  }
  if cursor.units[cursor.index] == "\"" {
    cursor.index += 1
    var value = ""
    while cursor.index < cursor.units.count {
      let character = cursor.units[cursor.index]
      cursor.index += 1
      if character == "\"" { return .string(value) }
      if character == "\\", cursor.index < cursor.units.count {
        value.append(cursor.units[cursor.index])
        cursor.index += 1
      } else {
        value.append(character)
      }
    }
    return nil
  }
  let start = cursor.index
  while cursor.index < cursor.units.count {
    let character = cursor.units[cursor.index]
    if character == ";" || character == ")" || character.isWhitespace { break }
    cursor.index += 1
  }
  guard start < cursor.index else { return nil }
  let text = String(cursor.units[start..<cursor.index])
  if let value = Double(text) { return .float(value) }
  return nil
}

private func parsePragmaGroups(_ content: String, _ source: String, _ baseOffset: Int, _ file: String)
  -> [[PragmaSetting]]?
{
  var cursor = PragmaCursor(units: Array(content), index: 0)
  var groups: [[PragmaSetting]] = []
  while true {
    cursor.skipWhitespace()
    if cursor.atEnd { break }
    guard cursor.starts(with: "by") || cursor.starts(with: "set") else { return nil }
    cursor.take(2)
    cursor.skipWhitespace()
    guard cursor.starts(with: "(") else { return nil }
    cursor.take(1)
    var settings: [PragmaSetting] = []
    while true {
      cursor.skipWhitespace()
      if cursor.starts(with: ")") {
        cursor.take(1)
        break
      }
      let hintOffset = cursor.index
      guard let hint = cursor.identifier() else { return nil }
      cursor.skipWhitespace()
      guard cursor.starts(with: ":") else { return nil }
      cursor.take(1)
      guard let value = parsePragmaValue(&cursor, source) else { return nil }
      settings.append(
        PragmaSetting(
          hint: hint, value: value,
          location: getPragmaLocation(source, baseOffset + hintOffset, hint.count, file)))
      cursor.skipWhitespace()
      if cursor.starts(with: ";") {
        cursor.take(1)
        continue
      }
      guard cursor.starts(with: ")") else { return nil }
      cursor.take(1)
      break
    }
    groups.append(settings)
  }
  return groups
}

private func sourceOffset(_ source: String, line: Int, column: Int) -> Int? {
  guard line >= 1, column >= 1 else { return nil }
  var currentLine = 1
  var index = 0
  let units = Array(source)
  while currentLine < line {
    guard index < units.count else { return nil }
    if units[index] == "\n" { currentLine += 1 }
    index += 1
  }
  let offset = index + column - 1
  return offset <= units.count ? offset : nil
}

private func attachDefinitionPragmas(
  _ module: SyntaxModule, _ source: String, _ pragmas: Pragmas
) {
  for unit in module.units {
    if unit.kind == .definition, let definition = unit.definition {
      let end = definition.bodyRange?.end ?? definition.location.range?.end
      if let end, let base = sourceOffset(source, line: end.line, column: end.column) {
        let units = Array(source)
        var offset = base
        let start = max(0, base - 1)
        for candidate in [base + 1, base, start] {
          var index = candidate
          while index < units.count, units[index].isWhitespace { index += 1 }
          guard index + 3 <= units.count, units[index] == "(",
            units[index + 1] == "*", units[index + 2] == "{"
          else { continue }
          var scan = index + 3
          var found: Int?
          while scan + 2 < units.count {
            if units[scan] == "}", units[scan + 1] == "*", units[scan + 2] == ")" {
              found = scan
              break
            }
            scan += 1
          }
          guard let close = found else { continue }
          let contentStart = index + 3
          let content = String(units[contentStart..<close])
          if let groups = parsePragmaGroups(
            content, source, contentStart, pragmas.file)
          {
            pragmas.settings[ObjectIdentifier(definition)] = groups
          }
          offset = close + 3
          break
        }
        _ = offset
      }
    }
    if unit.kind == .module, let inner = unit.module {
      attachDefinitionPragmas(inner, source, pragmas)
    }
  }
}

func attachObligationPragmas(_ module: SyntaxModule, _ source: String, _ pragmas: Pragmas) {
  attachDefinitionPragmas(module, source, pragmas)
}
