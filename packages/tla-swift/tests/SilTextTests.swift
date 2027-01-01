import Foundation
import XCTest

@testable import TLA

final class SilTextTests: XCTestCase {
  private func compile(_ source: String, trace: String? = nil) throws -> SilModel {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).swift")
    try Data(source.utf8).write(to: file)
    defer { do { try FileManager.default.removeItem(at: file) } catch { XCTFail("\(error)") } }
    return try compileSil(
      [file.path], calls: nil, trace: trace.map { try parseObservedTrace($0, "trace") })
  }

  private func options(_ model: SilModel) -> CheckOptions {
    var options = CheckOptions(source: .text(model.module), config: .text(model.config))
    options.allowsWideIntegers = true
    options.programView = model.view
    options.loadModule = { model.modules[$0] }
    return options
  }

  private func check(_ source: String) throws -> CheckResult {
    try checkSilSearch(options(compile(source)), check: parallelCheck, bounded: { _ in })
  }

  /// Checks a rule about text that no state changes.
  private func assertHolds(_ rule: String, _ text: String, line: UInt = #line) throws {
    let result = try check("/// @always\nfunc holds(_ n: Bool) -> Bool { \(rule) }")
    XCTAssertEqual(
      result.status, .success, "\(text) \(result.failure?.message ?? "")", line: line)
    let wrong = try check("/// @always\nfunc holds(_ n: Bool) -> Bool { !(\(rule)) }")
    XCTAssertEqual(wrong.status, .invariantViolation, text, line: line)
  }

  private func failure(_ rule: String) throws -> String {
    try check("/// @always\nfunc holds(_ n: Bool) -> Bool { \(rule) }").failure?.message ?? "none"
  }

  func testEqualTextIsOneValue() throws {
    try assertHolds(#""\u{E9}" == "e\u{301}""#, "two spellings")
    try assertHolds(##"Set(["\u{E9}", "e\u{301}", "e"]).count == 2"##, "in a set")
    try assertHolds(#"["e\u{301}": 1]["\u{E9}"] == 1"#, "as a key")
    try assertHolds(#""s\u{323}\u{307}" == "s\u{307}\u{323}""#, "marks in another order")
    try assertHolds(#""a" < "\u{E9}" && "z" < "\u{E9}" && "\u{E9}" < "\u{4E2D}""#, "order")
  }

  func testCharacters() throws {
    try assertHolds(#""e\u{301}".count == 1 && "\r\n".count == 1"#, "an accent and a line end")
    try assertHolds(#""👩‍👩‍👧".count == 1 && "🇩🇪🇫🇷".count == 2 && "👍🏽".count == 1"#, "emoji")
    try assertHolds(#"("e" + "\u{301}").count == 1 && ("\r" + "\n").count == 1"#, "a seam")
    try assertHolds(#"!"e\u{301}x".hasPrefix("e") && "ae\u{301}".hasSuffix("\u{E9}")"#, "ends")
    try assertHolds(##""é,ü".split(separator: ",").map { String($0) } == ["é", "ü"]"##, "split")
    try assertHolds(#"String("éa".reversed()) == "aé" && "aé".last == "é""#, "reversed")
    try assertHolds(#""ÉCOLE".lowercased() == "école" && "ß".uppercased() == "SS""#, "case")
    try assertHolds(#"Character("é").isLetter && Int("\u{663}") == nil"#, "properties")
  }

  func testViewsDiffer() throws {
    try assertHolds(#""é👍".utf8.count == 6 && "é👍".count == 2"#, "bytes")
    try assertHolds(#"Array("é".utf8) == [195, 169]"#, "the bytes")
    XCTAssertTrue(
      try failure(#""e\u{301}".utf8.count == 3"#).contains("can't model the bytes of a String"))
  }

  func testByteIndexes() throws {
    let start = """
      func at(_ text: String, _ byte: Int) -> String.Index {
        text.utf8.index(text.utf8.startIndex, offsetBy: byte)
      }
      /// @always
      func holds(_ n: Bool) -> Bool {
        let s = "a\\r\\nb", e = "xé👍y"

      """
    for rule in [
      // Each Character starts at a byte, and an index compares by it.
      "s.index(s.startIndex, offsetBy: 2) == at(s, 3) && s.endIndex == at(s, 4)",
      "\"é\".endIndex != \"a\".endIndex && e.firstIndex(of: \"y\") == at(e, 7)",
      "s.utf8[at(s, 2)] == 10 && e.utf8[at(e, 1)] == 195",
      // Inside a Character, moving goes from its start, and reading starts at the index.
      "s.index(after: at(s, 2)) == at(s, 3) && s.index(before: at(s, 2)) == at(s, 0)",
      "s[at(s, 2)] == \"\\n\" && s[at(s, 1)] == \"\\r\\n\" && e[at(e, 2)] == \"é\"",
      "String(s[..<at(s, 2)]) == \"a\\r\" && String(s[at(s, 2)...]) == \"\\nb\"",
      "String(e[at(e, 2)..<at(e, 5)]) == \"é\"",
      "s.distance(from: at(s, 2), to: s.endIndex) == 2",
      "s.index(at(s, 0), offsetBy: 2, limitedBy: at(s, 2)) == nil",
      "s.index(at(s, 2), offsetBy: -1, limitedBy: at(s, 1)) == nil",
      "s.index(at(s, 3), offsetBy: -1, limitedBy: at(s, 2)) == nil",
    ] {
      let result = try check(start + "  return \(rule)\n}")
      XCTAssertEqual(result.status, .success, "\(rule) \(result.failure?.message ?? "")")
    }
    for (rule, reason) in [
      ("String(e.utf8[at(e, 2)..<at(e, 3)]) == nil", "inside a character"),
      ("s[at(s, 4)] == \"b\"", "String index is out of bounds"),
      ("\"e\\u{301}\".endIndex == at(s, 3)", "isn't in Unicode's composed form"),
    ] {
      let said = try check(start + "  return \(rule)\n}").failure?.message ?? "none"
      XCTAssertTrue(said.contains(reason), "\(rule): \(said)")
    }
  }

  /// Swift goes to the start of a Character only with an index that no String has made.
  func testIndexOfOtherText() throws {
    let start = """
      private func step(_ text: String, _ count: Int) -> String.Index {
        text.index(text.startIndex, offsetBy: count)
      }
      /// @always
      func holds(_ n: Bool) -> Bool {
        let a = "abc", b = "xéy", c = "x\\r\\ny", d = "ab\\nc"

      """
    for rule in [
      "d[step(a, 2)] == \"\\n\" && a[a.utf8.index(after: a.utf8.startIndex)] == \"b\"",
      "b[a.utf8.index(after: a.utf8.startIndex)] == \"é\"",
      "String(c[step(a, 2)...]) == \"\\ny\" && String(b[..<step(a, 1)]) == \"x\"",
      "c[\"ab\".endIndex] == \"\\n\" && b.utf8[step(a, 2)] == 169",
      "b.firstIndex(where: { $0 == \"y\" }) == step(b, 2)",
      "String(b[b.lastIndex(where: { $0 == \"é\" })!...]) == \"éy\"",
    ] {
      let result = try check(start + "  return \(rule)\n}")
      XCTAssertEqual(result.status, .success, "\(rule) \(result.failure?.message ?? "")")
    }
    let list = try check(
      start + "  return [step(a, 1)] == [a.utf8.index(after: a.utf8.startIndex)]\n}")
    XCTAssertEqual(
      list.failure?.message.contains("can't model a collection that compares a String.Index"), true)
    for rule in [
      "b[step(a, 1)] == \"é\"", "b[step(a, 2)] == \"é\"", "c[step(a, 1)] == \"\\r\\n\"",
      "String(b[step(a, 2)...]) == \"éy\"", "b.index(after: step(a, 2)) == step(b, 2)",
      "c.distance(from: step(a, 2), to: c.endIndex) == 2", "a[step(b, 1)] == \"b\"",
    ] {
      let result = try check(start + "  return \(rule)\n}")
      let said = result.failure?.message ?? "none"
      XCTAssertTrue(said.contains("can't model an index that comes from other text"), said)
      XCTAssertEqual(result.failure?.exitCode, ExitStatus.assertViolation)
    }
  }

  /// A refusal says why, and isn't an error of TLC or Java.
  func testRefusalsAreNamed() throws {
    for (rule, reason) in [
      (#"Character("€").isCurrencySymbol"#, "Character.isCurrencySymbol"),
      (#"Character("∑").isMathSymbol"#, "Character.isMathSymbol"),
      (#""\u{212A}" == "K""#, "was:\n\"tla-swift can't model U+212A in a String"),
      (#"("e" + "\u{301}").utf8.count == 3"#, "isn't in Unicode's composed form"),
      (#"("\u{915}\u{94D}" + "\u{B95}").count == 1"#, "can't count the Characters"),
      (#"("\u{212}" + "\u{1C8A}").count == 1"#, "can't model U+1C8A"),
    ] {
      let failure = try check("/// @always\nfunc holds(_ n: Bool) -> Bool { \(rule) }").failure
      let said = failure?.message ?? "none"
      XCTAssertTrue(said.contains(reason) && said.contains("tla-swift can't"), said)
      XCTAssertFalse(said.contains("Java") || said.contains("unexpected"), said)
      XCTAssertEqual(failure?.exitCode, ExitStatus.assertViolation, rule)
    }
  }

  func testIndexesFarOutside() throws {
    for text in ["abc", "é\\r\\n"] {
      let start = "/// @always\nfunc holds(_ n: Bool) -> Bool { let s = \"\(text)\"; return "
      let far = try check(
        start + "s.index(s.startIndex, offsetBy: .max, limitedBy: s.endIndex) == nil }")
      XCTAssertEqual(far.status, .success)
      let crash = try check(start + "s.index(s.endIndex, offsetBy: .max) == s.endIndex }")
      XCTAssertTrue(crash.failure?.message.contains("String index is out of bounds") == true)
      let bytes = try check(start + "s.utf8.index(s.endIndex, offsetBy: .max) == s.endIndex }")
      XCTAssertTrue(bytes.failure?.message.contains("outside the bytes of a String") == true)
    }
  }

  func testTracesNameActionsAsWritten() throws {
    let source = """
      enum Farbe { case grün, 待機 }
      struct Kiste {
        private(set) var farbe = Farbe.grün
        private(set) var größe = 0
        mutating func öffne(größe f: Farbe) { farbe = f; größe += 1 }
        mutating func schließe() { größe = 0 }
      }
      /// @always
      func klein(_ k: Kiste) -> Bool { k.größe < 9 }
      """
    func run(_ step: String) throws -> TraceVerdict {
      let steps = "{\"farbe\":{\"grün\":{}},\"größe\":0}\n\(step)"
      return try validateTrace(
        options(try compile(source, trace: steps)), parseObservedTrace(steps, "trace")
      ).verdict
    }
    let after = #""state":{"farbe":{"待機":{}},"größe":1}}"#
    for action in [
      #""action":"öffne(größe:)""#, #""action":"öffne""#, #""action":"öffne(größe: .待機)""#,
      #""action":"öffne","args":["待機"]"#, #""action":"öffne","args":[{"待機":{}}]"#,
    ] {
      let verdict = try run("{\(action),\(after)")
      guard case .allowed(2) = verdict else { return XCTFail("\(action): \(verdict)") }
    }
    guard
      case .mismatch(let wrong, _, _, _) = try run("{\"action\":\"öffne(größe: .grün)\",\(after)")
    else { return XCTFail("another argument") }
    XCTAssertTrue(wrong.contains("öffne(\"grün\") reaches farbe = \"grün\""), wrong)
    XCTAssertThrowsError(try run("{\"action\":\"öffner\",\(after)")) { error in
      let said = (error as? TlaTraceError)?.message ?? "\(error)"
      XCTAssertTrue(said.contains("Its actions are öffne, schließe."), said)
    }
  }

  func testTracesNameOverrides() throws {
    let source = """
      class Animal {
        fileprivate(set) var energy = 2
        func eat(_ amount: Int) { energy += 1 }
      }
      class Bird: Animal { override func eat(_ amount: Int) { energy += 5 } }
      /// @always
      func alive(_ a: Animal) -> Bool { a.energy < 7 }
      """
    let result = try check(source)
    XCTAssertEqual(
      result.violation?.trace.last?.label?.hasPrefix("Bird.eat("), true,
      result.violation?.trace.last?.label ?? "none")
    for name in ["eat(_:)", "Bird.eat(_:)", "Bird.eat"] {
      let steps = "{\"energy\":2}\n{\"action\":\"\(name)\",\"state\":{\"energy\":9}}"
      let model = try compile(source, trace: steps)
      let verdict = try validateTrace(options(model), parseObservedTrace(steps, "trace")).verdict
      guard case .mismatch(let said, _, _, _) = verdict else { return XCTFail("\(verdict)") }
      XCTAssertTrue(said.contains("eat(") && !said.contains("Bird_eat"), said)
    }
  }

  func testRefusals() throws {
    for (rule, reason) in [
      // Swift 6.0 and Swift 6.4 divide these differently.
      (
        #""\u{915}\u{94D}\u{B95}".count == 1"#, "can't count the Characters of a String with U+0B95"
      ),
      (
        #""\u{2605}\u{200D}\u{2605}".count == 1"#,
        "can't count the Characters of a String with U+2605"
      ),
      (#""\u{212A}" == "K""#, "can't model U+212A"),
      (#""\u{1C8A}".count == 1"#, "can't model U+1C8A in a String, because Swift 6.0"),
      (#""\u{E0067}\u{301}".count == 1"#, "can't model the String U+E0067 U+0301"),
      (#""\u{A7D3}".uppercased() == """#, "can't model"),
    ] {
      let said = try failure(rule)
      XCTAssertTrue(said.contains(reason), "\(rule): \(said)")
    }
    try assertHolds(#""\u{2605}".count == 1"#, "a star alone")
    try assertHolds(
      #""தமிழ்".count == 3 && "संस्कृत".count == 3 && "ខ្មែរ".count == 3"#, "words with viramas")
  }

  func testFoundationIsRefusedByName() throws {
    for (rule, name) in [
      (#"" é ".trimmingCharacters(in: .whitespaces) == "é""#, "String.trimmingCharacters"),
      (#""a,é".components(separatedBy: ",").count == 2"#, "String.components"),
      (#""aé".replacingOccurrences(of: "é", with: "e") == "ae""#, "String.replacingOccurrences"),
    ] {
      let result = try check(
        "import Foundation\n/// @always\nfunc holds(_ n: Bool) -> Bool { \(rule) }")
      let said = result.failure?.message ?? "none"
      XCTAssertTrue(said.contains("can't model \(name) outside ASCII"), said)
    }
  }

  func testFormats() throws {
    let start = "import Foundation\n/// @always\nfunc holds(_ n: Bool) -> Bool { "
    for rule in [
      #"String(format: "é %.2f €", 1.5) == "e\u{301} 1.50 €""#,
      #"String(format: "%@\u{301}", "e") == "é" && String(format: "%@👍", "é").count == 2"#,
    ] {
      let result = try check(start + rule + " }")
      XCTAssertEqual(result.status, .success, "\(rule) \(result.failure?.message ?? "")")
    }
    for (rule, reason) in [
      (#"String(format: "%3@", "é") == "  é""#, "%3@ and text outside ASCII"),
      (#"String(format: "%@", "\u{FEFF}é") == "é""#, "U+FEFF"),
    ] {
      let said = try check(start + rule + " }").failure?.message ?? ""
      XCTAssertTrue(said.contains("String(format:) with " + reason), said)
    }
  }

  /// Without the checker's own operators, the module must not pass.
  func testModuleNeedsTheMode() throws {
    let model = try compile("/// @always\nfunc holds(_ n: Bool) -> Bool { \"é\".count == 1 }")
    var options = options(model)
    let library = try XCTUnwrap(model.modules[silLibraryModuleName])
    options.loadModule = { $0 == silLibraryModuleName ? library + "\n" : nil }
    XCTAssertEqual(try parallelCheck(options).status, .assumptionViolation)
  }

  func testAsciiProgramKeepsItsModule() throws {
    let model = try compile("/// @always\nfunc holds(_ n: Bool) -> Bool { \"a\".count == 1 }")
    XCTAssertEqual(model.modules[silLibraryModuleName], silLibraryModule)
    XCTAssertFalse(getSilLibrary(.characters).contains("== SilText(text)"))
  }

  func testNamesAndValuesPrintAsWritten() throws {
    let source = """
      enum Farbe { case grün, rot }
      struct Kiste {
        var höhe = 1
        var farbe = Farbe.rot
        var text = ""
        mutating func färbe(_ f: Farbe) { farbe = f; höhe += 1; text = "\\(f) 👍" }
      }
      /// @always
      func istKlöin(_ k: Kiste) -> Bool { k.höhe < 2 || k.text != "grün 👍" }
      """
    let model = try compile(source)
    XCTAssertTrue(model.notes.contains("actions: Kiste.färbe(_:)"), "\(model.notes)")
    XCTAssertTrue(model.notes.contains("rules: istKlöin"), "\(model.notes)")
    let result = try checkSilSearch(options(model), check: parallelCheck, bounded: { _ in })
    let step = try XCTUnwrap(result.violation?.trace.last)
    XCTAssertEqual(step.label, #"färbe("grün")"#)
    XCTAssertEqual(
      try formatState(step.state), "/\\ höhe = 2\n/\\ farbe = \"grün\"\n/\\ text = \"grün 👍\"\n")
    XCTAssertEqual(silWritten(try XCTUnwrap(result.violation?.name)), "istKlöin")
  }

  func testApiAndCrashesNameThingsAsWritten() throws {
    let crash = """
      struct Kiste {
        private(set) var größe = 0
        mutating func füge(_ n: Int) { größe += 1; precondition(größe < 2) }
      }
      /// @always
      func klein(_ k: Kiste) -> Bool { k.größe < 9 }
      """
    let crashed = TLA.check(try TLA.compile(source: crash, fileName: "Crash.swift"))
    XCTAssertTrue(
      crashed.failure?.message.contains("failed in Kiste.füge(") == true, "\(crashed)")
    let plain = "/// @always\nfunc spät(_ ñ: Int) -> Bool { ñ < 1 }"
    let wrong = TLA.check(try TLA.compile(source: plain, fileName: "Plain.swift"))
    XCTAssertEqual(wrong.violation?.name, "spät")
    XCTAssertEqual(wrong.violation?.trace.last?.state["tried"]?.text, "[spät |-> [ñ |-> 1]]")
    for result in [crashed, wrong] { XCTAssertFalse("\(result)".contains("zx"), "\(result)") }
    let model = try options(compile(plain))
    let found = try checkSilSearch(model, check: parallelCheck, bounded: { _ in })
    let shown = try XCTUnwrap(found.violation?.trace.last?.state)
    XCTAssertEqual(try formatState(shown), "tried = [spät |-> [ñ |-> 1]]\n")
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).json")
    try writeProgramTrace(
      found, file.path, model, createMessagePrinter(MessagePrinterOptions(isTool: false)))
    defer { do { try FileManager.default.removeItem(at: file) } catch { XCTFail("\(error)") } }
    let json = try String(contentsOf: file, encoding: .utf8)
    XCTAssertTrue(json.contains(#""name":"spät""#) && !json.contains("zx"), json)
  }

  func testNamesThatDifferOnlyOutsideAscii() throws {
    let result = try check(
      """
      var größe = 0
      var gre = 5
      func ändern() { größe += 1 }
      /// @always
      func klein() -> Bool { größe < 1 && gre == 5 }
      """)
    XCTAssertEqual(
      try formatState(XCTUnwrap(result.violation?.trace.last?.state)),
      "/\\ größe = 1\n/\\ gre = 5\n")
  }

  func testTextInTagsAndTraces() throws {
    let source = """
      var name = ""
      /// @values("é", "👍")
      func rename(_ to: String) { name = to }
      /// @always
      func holds() -> Bool { name.count < 3 }
      """
    let found = try check(source.replacingOccurrences(of: "name.count < 3", with: #"name != "é""#))
    XCTAssertEqual(found.violation?.trace.last?.label, #"rename("é")"#)
    for (text, expected) in [("e\u{301}ü", true), ("e\u{301}üx", false)] {
      let steps =
        "{\"name\":\"\"}\n{\"action\":\"rename\",\"args\":[\"\(text)\"],\"state\":{\"name\":\"éü\"}}"
      let model = try compile(source, trace: steps)
      let result = try validateTrace(options(model), parseObservedTrace(steps, "trace"))
      var isAllowed = false
      if case .allowed(2) = result.verdict { isAllowed = true }
      XCTAssertEqual(isAllowed, expected, "\(result.verdict)")
    }
  }
}
