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

private func demangle(_ symbols: [String], _ options: [String] = []) throws -> [Substring] {
  // `swift demangle` first looks for this tool, which takes much longer than to run it.
  let tool = silCompiler?.deletingLastPathComponent().appendingPathComponent("swift-demangle")
  let command = tool.flatMap {
    FileManager.default.isExecutableFile(atPath: $0.path) ? [$0.path] : nil
  }
  let result = try runSwiftTool(
    (command ?? ["swift", "demangle"]) + ["--compact"] + options
      + symbols.map { String($0.dropFirst()) })
  let lines = String(decoding: result.output, as: UTF8.self).split(separator: "\n")
  guard result.status == 0, lines.count == symbols.count else {
    throw SilError(description: "Swift can't read the names of its functions:\n\(result.errors)")
  }
  return lines
}

extension SilModule {
  /// The name that the description of a library function goes by, for the function itself or a copy.
  func libraryName(_ symbol: String) -> String {
    libraryNames[symbol] ?? canonicalSymbol(copies[symbol]?.base ?? symbol)
  }

  /// Reads the signatures of the functions whose symbols are not the same everywhere: those of
  /// Foundation, and those that throw what a closure throws.
  mutating func readLibraryNames() throws {
    let own = order.filter { functions[$0]?.isLibrary == true }
    var uses: [String: [String]] = [:]
    for symbol in Set(own + externalNames.keys + copies.keys) where symbol.hasPrefix("@$s") {
      let base = canonicalSymbol(copies[symbol]?.base ?? symbol)
      if base.contains("Foundation") || base.contains("K") {
        uses[base, default: []].append(symbol)
      }
    }
    let bases = uses.keys.sorted()
    for start in stride(from: 0, to: bases.count, by: 500) {
      let part = Array(bases[start..<min(start + 500, bases.count)])
      for (base, text) in zip(part, try demangle(part)) {
        let name = portableSignature(String(text))
        guard
          name.contains("Foundation") || silClosureLoop(name) != nil || silPureCalls[name] != nil
        else { continue }
        for symbol in uses[base] ?? [] { libraryNames[symbol] = name }
      }
    }
  }
}

/// A demangled signature without what differs between compilers and systems. Newer libraries name
/// the type of the error that a closure throws, and Linux has most of Foundation in a module of its
/// own.
func portableSignature(_ signature: String) -> String {
  var text = signature
  for (old, new) in [
    ("FoundationEssentials", "Foundation"), ("__owned ", ""), ("__shared ", ""),
    ("(extension in Swift):", ""), ("Swift.", ""),
    ("(extension in Foundation):String.CompareOptions", "__C.NSStringCompareOptions"),
  ] {
    text = text.replacingOccurrences(of: old, with: new)
  }
  guard let mark = text.range(of: ": Error") else { return text }
  let error = String(
    text[..<mark.lowerBound].reversed().prefix { $0.isLetter || $0.isNumber }.reversed())
  let parameter = error.prefix(1)
  for (old, new) in [
    ("throws(\(error))", "throws"), (", \(error): Error", ""), ("\(error): Error, ", ""),
    ("\(error): Error", ""), (", \(parameter) where ", " where "), ("<\(parameter) where >", ""),
    (" where >", ">"),
  ] {
    text = text.replacingOccurrences(of: old, with: new)
  }
  return text
}

/// Reads the names of copies such as `generic specialization <Swift.Int> of Swift.Array.count.getter`.
func readCopies(_ symbols: [String], modules: Set<String>) throws -> [String: SilCopy] {
  var found: [String: SilCopy] = [:]
  for start in stride(from: 0, to: symbols.count, by: 500) {
    let part = Array(symbols[start..<min(start + 500, symbols.count)])
    let bases = try demangle(part, ["--strip-specialization"])
    let names = try demangle(part, ["--no-sugar"])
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
