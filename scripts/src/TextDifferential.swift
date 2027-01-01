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
  "\"\\(a)|\\(b)\"", "popping(a)",
  "appending(a, c)", "a.reduce(0) { $0 + ($1 == c ? 1 : 2) }", "picking(a, b)",
]

/// These look at bytes, which the model has only for text in its composed form.
private let byteOperations = [
  "a.utf8.count", "(a + \"x\").utf8.count", "a.utf8.map { Int($0) }",
  "a.utf8.reduce(0) { $0 &+ Int($1) }",
  "a.count", "a == b", "a.utf8.contains(195)",
]

/// I and K are bytes of the text, J is a byte after I or the end, and D moves I inside the text. An
/// index can be inside a Character, as in the middle of CRLF.
private let indexOperations = [
  "Int(a.utf8[at(a, I)])", "String(a[at(a, I)])", "String(a[at(a, I)..<at(a, J)])",
  "String(a[..<at(a, J)])", "String(a[at(a, I)...])", "String(a[...at(a, K)])",
  "String(a[min(at(a, I), at(a, K))...max(at(a, I), at(a, K))])",
  "byte(a, a.index(after: at(a, I)))", "byte(a, a.index(before: a.endIndex))",
  "byte(a, a.index(at(a, I), offsetBy: D))", "a.distance(from: at(a, I), to: at(a, K))",
  "a.index(at(a, I), offsetBy: D, limitedBy: at(a, K)).map { byte(a, $0) } ?? -1",
  "a.index(at(a, I), offsetBy: 9, limitedBy: a.endIndex) == nil",
  "a.index(at(a, I), offsetBy: -9, limitedBy: a.startIndex) == nil",
  "at(a, I) == at(b, K)", "at(a, I) < at(b, K)", "a.endIndex == b.endIndex",
  "a.firstIndex(of: c).map { byte(a, $0) } ?? -1", "a.lastIndex(of: c).map { byte(a, $0) } ?? -1",
  "a.firstIndex(of: c).map { String(a[..<$0]) } ?? \"none\"",
  "inserting(a, c, I)", "inserting(a, b, I)", "removing(a, I)", "cutting(a, I, J)",
  "replacing(a, I, J, b)", "linesOf(a)", "byte(a, a.utf8.index(before: at(a, J)))",
  "String(a.utf8[at(a, S)..<at(a, T)]) ?? \"none\"",
  "a.firstIndex(where: { $0 == c }).map { byte(a, $0) } ?? -1",
  "a.lastIndex(where: { $0 == c }).map { String(a[$0...]) } ?? \"none\"",
]

/// X is a number of Characters of b, and its index goes to the start of a scalar of a.
private let strangeOperations = [
  "String(a[step(b, X)])", "String(a[step(b, X)...])", "String(a[..<step(b, X)])",
  "byte(a, a.index(after: step(b, X)))", "byte(a, a.index(step(b, X), offsetBy: 0))",
  "a.distance(from: step(b, X), to: a.endIndex)", "Int(a.utf8[step(b, X)])",
  "a.index(a.startIndex, offsetBy: 1, limitedBy: step(b, X)).map { byte(a, $0) } ?? -1",
  "inserting(a, c, step(b, X))", "step(b, X) == at(a, 1)", "step(b, X) < a.endIndex",
]

private let indexHelpers = """
  func at(_ text: String, _ byte: Int) -> String.Index {
    text.utf8.index(text.utf8.startIndex, offsetBy: byte)
  }
  func step(_ text: String, _ count: Int) -> String.Index {
    text.index(text.startIndex, offsetBy: count)
  }
  func byte(_ text: String, _ index: String.Index) -> Int {
    var place = text.utf8.startIndex
    var count = 0
    while place < index {
      place = text.utf8.index(after: place)
      count += 1
    }
    return count
  }
  func inserting(_ text: String, _ one: Character, _ byte: Int) -> String {
    inserting(text, one, at(text, byte))
  }
  func inserting(_ text: String, _ one: Character, _ place: String.Index) -> String {
    var made = text
    made.insert(one, at: place)
    return made
  }
  func inserting(_ text: String, _ other: String, _ byte: Int) -> String {
    var made = text
    made.insert(contentsOf: other, at: at(made, byte))
    return made
  }
  func removing(_ text: String, _ byte: Int) -> [String] {
    var made = text
    let one = made.remove(at: at(made, byte))
    return [made, String(one)]
  }
  func cutting(_ text: String, _ from: Int, _ to: Int) -> String {
    var made = text
    made.removeSubrange(at(made, from)..<at(made, to))
    return made
  }
  func replacing(_ text: String, _ from: Int, _ to: Int, _ other: String) -> String {
    var made = text
    made.replaceSubrange(at(made, from)..<at(made, to), with: other)
    return made
  }
  func linesOf(_ text: String) -> [String] {
    var lines: [String] = []
    var start = text.utf8.startIndex
    var place = start
    while place != text.utf8.endIndex {
      if text.utf8[place] == 10 {
        lines.append(String(text[start..<place]))
        start = text.utf8.index(after: place)
      }
      place = text.utf8.index(after: place)
    }
    return lines + [String(text[start...])]
  }

  """

/// These need Foundation, which other operations then would take their functions from.
private let formatOperations = [
  "String(format: \"%@|%@\", a, b)", "String(format: \"\\u{E9}%d%%\\u{20AC} %@\", a.count, b)",
  "String(format: \"%@\\u{301}%.2f\\u{1F44D}\", a, 1.5).count",
  "String(format: \"%@%@\", a, b) == a + b", "String(format: \"%5d\\u{4E2D}%x\", 42, 255)",
]

private let helpers = """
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

private func makeCases(count: Int, seed: Int, onlyIndexes: Bool) -> [TextCase] {
  var random = SeededRandom(seed: seed)
  func text(_ most: Int) -> String {
    (0..<random.integer(in: 0...most)).map { _ in random.choice(pieces) }.joined()
  }
  return (0..<count).map { id in
    // Every sixth program of ten cases reads bytes.
    let readsBytes = !onlyIndexes && id / 10 % 6 == 5
    let isFormat = !onlyIndexes && id / 10 % 6 == 4
    let isIndexed = onlyIndexes || id / 10 % 6 == 3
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
    if isIndexed {
      // Text as a parser reads it, or any text.
      if random.fraction() < 0.5 {
        left = (0..<random.integer(in: 1...7)).map { _ in random.choice(lineParts) }.joined()
      }
      left = (left.isEmpty ? "\r\n" : left).precomposedStringWithCanonicalMapping
      right = right.precomposedStringWithCanonicalMapping
      character = String(left.randomCharacter(&random))
    }
    var picked = isFormat ? formatOperations : byteOperations
    if isIndexed {
      picked = (0..<12).map { _ in placeBytes(random.choice(indexOperations), left, right, &random)
      }
    } else if !isFormat, !readsBytes {
      picked = (0..<12).map { _ in random.choice(operations) }
    }
    return TextCase(
      id: id, left: left, right: right, character: character, operations: picked)
  }
}

private let lineParts = ["a", "b", ":", " ", "\r\n", "\r\n", "\n", "\r", "\u{E9}", "\u{1F44D}"]

private func placeBytes(
  _ operation: String, _ left: String, _ right: String, _ random: inout SeededRandom
) -> String {
  let size = left.utf8.count
  let first = random.integer(in: 0...(size - 1))
  let last = random.integer(in: first...size)
  let most = operation.contains("(b, K)") ? right.utf8.count : size - 1
  let bytes = Array(left.utf8)
  func findScalar(_ byte: Int) -> Int {
    var start = byte
    while start < size, bytes[start] & 0xC0 == 0x80 { start -= 1 }
    return start
  }
  let index = left.utf8.index(left.startIndex, offsetBy: first)
  let before = left.distance(from: left.startIndex, to: index)
  let move = random.integer(in: -before...(left.count - before))
  // Swift makes text that isn't valid from any other place.
  var place = right.startIndex
  var strange: [Int] = []
  for (count, character) in right.enumerated() {
    let start = right.utf8.distance(from: right.startIndex, to: place)
    let end = start + character.utf8.count
    if end <= size, findScalar(start) == start, end == size || findScalar(end) == end {
      strange.append(count)
    }
    place = right.index(after: place)
  }
  let places = [
    "I": first, "J": max(last, 1), "K": random.integer(in: 0...most), "D": move,
    "S": findScalar(first), "T": findScalar(last),
  ]
  if !strange.isEmpty, random.fraction() < 0.4 {
    let count = random.choice(strange)
    return random.choice(strangeOperations).replacing("X", with: String(count))
  }
  return operation.replacing(#/\b[IJKDST]\b/#) { places[String($0.output)].map(String.init) ?? "" }
}

extension String {
  fileprivate func randomCharacter(_ random: inout SeededRandom) -> Character {
    random.choice(Array(self))
  }
}

/// What the operations use. An index in a program changes how all of its text is read.
private func makeStart(_ cases: [TextCase]) -> String {
  let used = cases.flatMap(\.operations).joined()
  let start = used.contains("format:") ? "import Foundation\n" : ""
  let usesIndexes = ["at(a,", "ndex", "linesOf(", "step("].contains { used.contains($0) }
  return start + helpers + (usesIndexes ? indexHelpers : "")
}

/// Swift that prints each result as a literal.
private func makeHarness(_ cases: [TextCase]) -> String {
  let bodies = cases.map { item in
    let shows = item.operations.map { "  show(\($0))" }.joined(separator: "\n")
    return "func case\(item.id)() {\n  \(item.declarations)\n  _ = (b, c)\n\(shows)\n}\n"
  }
  return makeStart(cases) + """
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
  makeStart(cases.map(\.item))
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
  "String(format:) with U+FEFF", "tla-swift can't model the bytes of a String that isn't",
  "tla-swift can't model an index that comes from other text",
]

/// Compares `count` cases of random text with Swift that is compiled for this machine.
func compareText(
  checker: [String], count: Int, seed: Int, jobs: Int, onlyIndexes: Bool, keptDirectory: URL?
) throws -> Bool {
  let files = FileManager.default
  let directory =
    keptDirectory
    ?? files.temporaryDirectory.appendingPathComponent("tla-text-\(UUID().uuidString)")
  try files.createDirectory(at: directory, withIntermediateDirectories: true)
  defer { if keptDirectory == nil { try? files.removeItem(at: directory) } }
  let cases = makeCases(count: count, seed: seed, onlyIndexes: onlyIndexes)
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
