import Foundation

/// The function that the compiler copied, and the types it copied it for.
struct SilCopy {
  let base: String
  let types: [String]
}

/// Whether the symbol ends as those of copied generic functions do, such as `Tg5` or `Tt0gq5`.
func isSilCopy(_ symbol: String) -> Bool {
  guard symbol.last?.isNumber == true, let mark = symbol.lastIndex(of: "T") else { return false }
  var suffix = symbol[symbol.index(after: mark)...].dropLast()
  if suffix.first == "t" { suffix = suffix.drop { $0 == "t" || $0 == "_" || $0.isNumber } }
  return ["g", "G"].contains(suffix.prefix(1)) && suffix.allSatisfy(\.isLetter)
}

/// Reads the names of copies such as `generic specialization <Swift.Int> of Swift.Array.count.getter`.
func readCopies(_ symbols: [String], modules: Set<String>) throws -> [String: SilCopy] {
  var found: [String: SilCopy] = [:]
  func demangle(_ part: [String], _ option: String) throws -> [Substring] {
    let result = try runSwiftTool(
      ["swift", "demangle", "--compact", option] + part.map { String($0.dropFirst()) })
    let lines = String(decoding: result.output, as: UTF8.self).split(separator: "\n")
    guard result.status == 0, lines.count == part.count else {
      throw SilError(description: "Swift can't read the names of its functions:\n\(result.errors)")
    }
    return lines
  }
  for start in stride(from: 0, to: symbols.count, by: 500) {
    let part = Array(symbols[start..<min(start + 500, symbols.count)])
    let bases = try demangle(part, "--strip-specialization")
    let names = try demangle(part, "--no-sugar")
    for (symbol, (base, name)) in zip(part, zip(bases, names)) {
      guard let types = copiedTypes(String(name), modules: modules) else { continue }
      found[symbol] = SilCopy(base: "@\(base)", types: types)
    }
  }
  return found
}

private func copiedTypes(_ name: String, modules: Set<String>) -> [String]? {
  guard let mark = name.range(of: "specialization <") else { return nil }
  var depth = 1
  var end = mark.upperBound
  while end < name.endIndex {
    if name[end] == "<" { depth += 1 }
    if name[end] == ">", name[name.index(before: end)] != "-" { depth -= 1 }
    if depth == 0 { break }
    end = name.index(after: end)
  }
  return silSplit(String(name[mark.upperBound..<end])).filter { $0 != "serialized" }
    .map { withoutModules($0, modules) }
}

/// `Swift.Array<Main.Item>` as `Array<Item>`.
private func withoutModules(_ type: String, _ modules: Set<String>) -> String {
  var output = ""
  var word = ""
  var isStart = true
  for character in type {
    if character.isLetter || character.isNumber || character == "_" {
      word.append(character)
      continue
    }
    let isModule = character == "." && isStart && modules.contains(word)
    if !isModule {
      output += word
      output.append(character)
      isStart = character != "."
    }
    word = ""
  }
  return output + word
}
