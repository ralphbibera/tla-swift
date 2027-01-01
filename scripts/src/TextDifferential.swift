import Foundation

/// Parts that join into other Characters, equal each other in another spelling, or look alike.
private let pieces = [
  "a", "b", "e", "A", "Z", "k", "1", " ", ",", "-", "\u{E9}", "e\u{301}", "\u{301}", "\u{308}",
  "\u{323}", "\u{30A}", "\u{C5}", "A\u{30A}", "\u{212B}", "\u{1E69}", "s\u{323}\u{307}",
  "s\u{307}\u{323}", "\u{DF}", "\u{130}", "\u{131}", "\u{3A3}", "\u{3C2}", "\u{FB01}", "\u{1C4}",
  "\u{200D}", "\u{200C}", "\u{FE0F}", "\u{20E3}", "\u{1F468}", "\u{1F469}", "\u{1F467}",
  "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}", "\u{1F44D}", "\u{1F3FD}", "\u{1F3FB}", "\u{2764}",
  "\u{1F525}", "\u{1F3F4}", "\u{E0067}", "\u{E007F}", "\u{1F1E9}", "\u{1F1EA}", "\u{1F1EB}",
  "\u{1F1F7}", "\r", "\n", "\r\n", "\t", "\u{1100}", "\u{1161}", "\u{11A8}", "\u{AC00}",
  "\u{AC01}", "\u{D55C}", "\u{915}", "\u{94D}", "\u{937}", "\u{93F}", "\u{600}", "\u{5D0}",
  "\u{5B8}", "\u{645}", "\u{651}", "\u{4E2D}", "\u{6587}", "\u{3042}", "\u{3099}", "\u{304C}",
  "\u{3000}", "\u{A0}", "\u{2028}", "\u{85}", "\u{663}", "\u{FF11}", "\u{BD}", "\u{2160}",
  "\u{1D7D8}", "\u{10348}", "\u{200B}", "\u{FEFF}", "\u{AD}", "\u{0}", "\u{1B}", "\\", "\"", "$0",
  "\u{E000}", "\u{1F600}", "\u{2605}",
  "\u{BA4}", "\u{BAE}\u{BBF}", "\u{BB4}\u{BCD}", "\u{1781}\u{17D2}", "\u{1798}\u{17C2}",
  "\u{1000}\u{1039}",
  "\u{E01}\u{E33}", "\u{926}\u{940}", "\u{928}\u{94D}",
  "\u{902}", "\u{995}\u{9CD}", "\u{9B7}", "\u{A98F}\u{A9C0}", "\u{B95}",
]

/// Each yields a value that Swift can compare with a literal.
private let operations = [
  "a.count", "(a + b).count", "a == b", "a < b", "b < a", "a <= b", "a.isEmpty", "a.hasPrefix(b)",
  "a.hasSuffix(b)", "(a + b).hasPrefix(a)", "(a + b).hasSuffix(b)", "a.contains(b)",
  "(a + b).contains(b)", "(a + b) == (b + a)", "a.contains(c)", "Array(a).count",
  "String(a.reversed())", "a.first.map { String($0) } ?? \"none\"",
  "a.last.map { String($0) } ?? \"none\"", "String(a.dropFirst(1))", "String(a.dropLast(1))",
  "String(a.prefix(2))", "String(a.suffix(2))", "a.split(separator: c).map { String($0) }",
  "a.split(separator: c, maxSplits: 1, omittingEmptySubsequences: false).map { String($0) }",
  "[a, b, a].joined(separator: b).count", "[a, b].joined()", "a.lowercased()", "a.uppercased()",
  "a.lowercased() == b.lowercased()", "Set([a, b, a + b]).count", "Set(a).count",
  "[a: 1][b] ?? 0", "a.first?.isLetter ?? false", "a.first?.isNumber ?? false",
  "a.first?.isWhitespace ?? false", "a.first?.isNewline ?? false",
  "a.first?.isUppercase ?? false", "a.first?.isLowercase ?? false",
  "a.first?.isPunctuation ?? false", "a.first?.isSymbol ?? false", "a.first?.isASCII ?? false",
  "a.first?.wholeNumberValue ?? -1", "a.first.map { Int($0.asciiValue ?? 0) } ?? -1",
  "a.filter { $0 != c }", "a.map { String($0) }", "[a, b].sorted()", "max(a, b)", "min(a, b)",
  "Int(a) ?? -1", "Double(a) == nil", "Int(a, radix: 16) ?? -1",
  "String(repeating: a, count: 2).count",
  "\"\\(a)|\\(b)\"", "a.index(a.startIndex, offsetBy: 1, limitedBy: a.endIndex) == nil",
  "a.firstIndex(of: c).map { a.distance(from: a.startIndex, to: $0) } ?? -1",
  "a.firstIndex(of: c).map { String(a[..<$0]) } ?? \"none\"", "inserting(a, c)", "popping(a)",
  "appending(a, c)", "a.reduce(0) { $0 + ($1 == c ? 1 : 2) }", "picking(a, b)",
]

/// These look at bytes, which the model has only for text in its composed form.
private let byteOperations = [
  "a.utf8.count", "(a + \"x\").utf8.count", "a.utf8.map { Int($0) }",
  "a.utf8.reduce(0) { $0 &+ Int($1) }",
  "a.count", "a == b", "a.utf8.contains(195)",
]

/// These need Foundation, which other operations then would take their functions from.
private let formatOperations = [
  "String(format: \"%@|%@\", a, b)", "String(format: \"\\u{E9}%d%%\\u{20AC} %@\", a.count, b)",
  "String(format: \"%@\\u{301}%.2f\\u{1F44D}\", a, 1.5).count",
  "String(format: \"%@%@\", a, b) == a + b", "String(format: \"%5d\\u{4E2D}%x\", 42, 255)",
]

private let helpers = """
  func inserting(_ text: String, _ one: Character) -> String {
    var made = text
    made.insert(one, at: made.startIndex)
    made.insert(one, at: made.endIndex)
    return made
  }
  func popping(_ text: String) -> [String] {
    var made = text
    let last = made.popLast()
    let first = made.isEmpty ? nil : made.removeFirst()
    return [made, last.map { String($0) } ?? "none", first.map { String($0) } ?? "none"]
  }
  func appending(_ text: String, _ one: Character) -> Int {
    var made = text
    made.append(one)
    made += "\\u{301}"
    return made.count
  }
  func picking(_ text: String, _ other: String) -> Int {
    switch text {
    case "\\u{E9}": return 1
    case "A\\u{30A}": return 2
    case other: return 3
    default: return 4
    }
  }

  """

private struct TextCase {
  let id: Int
  let left: String
  let right: String
  let character: String
  let operations: [String]

  var declarations: String {
    // The compiler takes fewer texts for one Character than the library does.
    let one =
      character.unicodeScalars.count == 1
      ? "c: Character = \(quote(character))" : "c = \(quote(character)).first!"
    return "let a = \(quote(left)), b = \(quote(right)); let \(one)"
  }
}

private func quote(_ text: String) -> String {
  "\""
    + text.unicodeScalars.map { scalar in
      scalar.isASCII && scalar.value >= 0x20 && !"\"\\".unicodeScalars.contains(scalar)
        ? String(scalar) : "\\u{\(String(scalar.value, radix: 16))}"
    }.joined() + "\""
}

private func makeCases(count: Int, seed: Int) -> [TextCase] {
  var random = SeededRandom(seed: seed)
  func text(_ most: Int) -> String {
    (0..<random.integer(in: 0...most)).map { _ in random.choice(pieces) }.joined()
  }
  return (0..<count).map { id in
    // Every sixth program of ten cases reads bytes.
    let readsBytes = id / 10 % 6 == 5
    let isFormat = id / 10 % 6 == 4
    var left = text(5)
    var right = random.fraction() < 0.3 ? String(left.reversed()) : text(3)
    if random.fraction() < 0.2 { right = left.decomposedStringWithCanonicalMapping }
    if random.fraction() < 0.2, !left.isEmpty { right = String(left.suffix(1)) }
    var character = String((left + "a").randomCharacter(&random))
    if readsBytes {
      left = left.precomposedStringWithCanonicalMapping
      right = right.precomposedStringWithCanonicalMapping
      character = character.precomposedStringWithCanonicalMapping
    }
    return TextCase(
      id: id, left: left, right: right, character: character,
      operations: readsBytes
        ? byteOperations
        : isFormat ? formatOperations : (0..<12).map { _ in random.choice(operations) })
  }
}

extension String {
  fileprivate func randomCharacter(_ random: inout SeededRandom) -> Character {
    random.choice(Array(self))
  }
}

private func imports(_ cases: [TextCase]) -> String {
  cases.contains { $0.operations.contains { $0.contains("format:") } } ? "import Foundation\n" : ""
}

/// Swift that prints each result as a literal.
private func makeHarness(_ cases: [TextCase]) -> String {
  let bodies = cases.map { item in
    let shows = item.operations.map { "  show(\($0))" }.joined(separator: "\n")
    return "func case\(item.id)() {\n  \(item.declarations)\n  _ = (b, c)\n\(shows)\n}\n"
  }
  return imports(cases) + helpers + """
    func quote(_ text: String) -> String {
      "\\"" + text.unicodeScalars.map { "\\\\u{" + String($0.value, radix: 16) + "}" }.joined() + "\\""
    }
    func show(_ value: Int) { print(value) }
    func show(_ value: Bool) { print(value) }
    func show(_ value: String) { print(quote(value)) }
    func show(_ value: [String]) { print("[" + value.map(quote).joined(separator: ", ") + "]") }
    func show(_ value: [Int]) { print(value) }

    """ + bodies.joined(separator: "\n") + cases.map { "case\($0.id)()\n" }.joined()
}

/// A rule for each case, which holds when the model gives the same results.
private func makeRules(_ cases: [(item: TextCase, results: [String])]) -> String {
  imports(cases.map(\.item)) + helpers
    + cases.map { item, results in
      let checks = zip(item.operations, results).map { operation, result in
        let type = result.hasPrefix("[") ? (result.contains("\"") ? "[String]" : "[Int]") : ""
        let literal =
          type.isEmpty ? result : "(\(result) as \(result == "[]" ? emptyType(operation) : type))"
        return "  guard (\(operation)) == \(literal) else { return false }"
      }
      return """
        /// @always
        func holds\(item.id)(_ on: Bool) -> Bool {
          \(item.declarations)
          if b == a, a.contains(c), on { _ = 0 }
        \(checks.joined(separator: "\n"))
          return true
        }

        """
    }.joined()
}

private func emptyType(_ operation: String) -> String {
  operation.contains("utf8") ? "[Int]" : "[String]"
}

/// Text that versions of Swift divide differently.
private let refusals = [
  "tla-swift can't count the Characters", "tla-swift can't model the String",
  "String(format:) with U+FEFF",
]

/// Compares `count` cases of random text with Swift that is compiled for this machine.
func compareText(
  checker: [String], count: Int, seed: Int, jobs: Int, keptDirectory: URL?
) throws -> Bool {
  let files = FileManager.default
  let directory =
    keptDirectory
    ?? files.temporaryDirectory.appendingPathComponent("tla-text-\(UUID().uuidString)")
  try files.createDirectory(at: directory, withIntermediateDirectories: true)
  defer { if keptDirectory == nil { try? files.removeItem(at: directory) } }
  let cases = makeCases(count: count, seed: seed)
  let batches = stride(from: 0, to: count, by: 10).map { Array(cases[$0..<min($0 + 10, count)]) }
  let reports = try runInParallel(batches, jobs: jobs) { batch -> [String] in
    let folder = directory.appendingPathComponent("\(batch[0].id)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let harness = folder.appendingPathComponent("main.swift")
    try writeText(makeHarness(batch), to: harness)
    let program = folder.appendingPathComponent("harness").path
    let built = try runCommand(["swiftc", "-o", program, harness.path])
    guard built.exitCode == 0 else { throw ScriptError("swiftc failed:\n\(built.errorOutput)") }
    let ran = try runCommand([program])
    try writeText(ran.output, to: folder.appendingPathComponent("results"))
    var results = lines(of: ran.output).filter { !$0.isEmpty }[...]
    guard ran.exitCode == 0, results.count == batch.reduce(0, { $0 + $1.operations.count }) else {
      throw ScriptError("the compiled program stopped:\n\(ran.errorOutput)")
    }
    let expected = batch.map { item -> (item: TextCase, results: [String]) in
      defer { results = results.dropFirst(item.operations.count) }
      return (item, Array(results.prefix(item.operations.count)))
    }
    return try check(expected, checker, in: folder)
  }
  let found = reports.flatMap { $0 }
  let differences = found.filter { text in !refusals.contains(where: text.contains) }
  for text in differences.prefix(10) { print(text) }
  print(
    "compared \(count) cases of random text; refused \(found.count - differences.count); differences \(differences.count)"
  )
  return differences.isEmpty
}

/// Checks the cases together. Where one differs, finds its first operation that does.
private func check(
  _ cases: [(item: TextCase, results: [String])], _ checker: [String], in folder: URL
) throws -> [String] {
  let rules = folder.appendingPathComponent("Rules.swift")
  let failing = try Pattern(#"[Ii]nvariant holds(\d+)\b"#)
  func run(_ cases: [(item: TextCase, results: [String])]) throws -> (id: Int?, output: String)? {
    try writeText(makeRules(cases), to: rules)
    let result = try runCommand(checker + [rules.path], timeout: 300)
    if result.exitCode == 0 { return nil }
    return (failing.firstMatch(in: result.allOutput)?[1].flatMap(Int.init), result.allOutput)
  }
  var rest = cases
  var found: [String] = []
  while !rest.isEmpty, let failure = try run(rest) {
    guard let (item, results) = rest.first(where: { $0.item.id == failure.id }) else {
      return found + ["DIFFERENCE in cases from \(cases[0].item.id)\n\(failure.output.suffix(900))"]
    }
    rest.removeAll { $0.item.id == item.id }
    let split = zip(item.operations, results).enumerated().map { index, pair in
      let one = TextCase(
        id: index, left: item.left, right: item.right, character: item.character,
        operations: [pair.0])
      return (item: one, results: [pair.1])
    }
    let first = try run(split)
    let index = first?.id ?? 0
    let reason = lines(of: first?.output ?? "").filter {
      $0.contains("rror") || $0.hasPrefix("\"") || refusals.contains(where: $0.contains)
    }
    found.append(
      "DIFFERENCE \(item.id): \(item.operations[index]) is \(results[index])\n  \(item.declarations)\n  \(reason.prefix(3).joined(separator: " "))"
    )
  }
  return found
}
