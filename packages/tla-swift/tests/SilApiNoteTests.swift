import Foundation
import XCTest

@testable import TLA

/// `TLA.check` must return each line that the command prints about what a result leaves out.
final class SilApiNoteTests: XCTestCase {
  private var folder = URL(fileURLWithPath: "/")
  private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()

  override func setUpWithError() throws {
    folder = FileManager.default.temporaryDirectory.appendingPathComponent("tla-\(UUID())")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  }

  override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

  private func write(_ text: String, _ name: String = "Program.swift") throws -> String {
    let file = folder.appendingPathComponent(name)
    try Data(text.utf8).write(to: file)
    return file.path
  }

  /// What the command prints to both streams.
  private func runCommand(_ arguments: [String]) throws -> (status: Int, lines: [String]) {
    let output = folder.appendingPathComponent("output.txt")
    try Data().write(to: output)
    let handle = try FileHandle(forWritingTo: output)
    let java = JavaProperties(systemProperties: OrderedMap(), libraries: [folder.path])
    fflush(stdout)
    let streams = [STDOUT_FILENO, STDERR_FILENO]
    let saved = streams.map { dup($0) }
    for stream in streams { dup2(handle.fileDescriptor, stream) }
    let result = Result { try checkSpecs(arguments, java) }
    fflush(stdout)
    for (stream, copy) in zip(streams, saved) {
      dup2(copy, stream)
      close(copy)
    }
    try handle.close()
    let text = try String(contentsOf: output, encoding: .utf8)
    return (try result.get(), text.components(separatedBy: "\n"))
  }

  /// Written apart from the list in the library, so that a line can't go missing in both.
  private let limits = [
    "NOT COVERED", "starts again", "^search: (?!all reachable)", "^tried:", "^not called, because",
    "^not called when", #"calls \d+ of the"#, "does not fail", "are skipped", "^only ",
    "^constraint: ", "^view: ", "^@symmetric", "sampled", "stand-in", "of each async function",
    "goes on when", "^called only by", "^rules: none", "one at a time",
  ].joined(separator: "|")

  @discardableResult
  private func assertSameNotes(
    _ files: [String], trace: String? = nil, _ name: String = "", line: UInt = #line
  ) throws -> TLA.CheckResult? {
    var arguments = files
    var options = TLA.CheckOptions()
    options.onPrint = { _ in }
    if let trace {
      arguments += ["--trace", try write(trace, "trace.ndjson")]
      options.trace = trace
    }
    let command = try runCommand(arguments)
    let expected = command.lines.filter { $0.range(of: limits, options: .regularExpression) != nil }
      .filter { !$0.hasPrefix("TlaError") }
      .map { $0.hasPrefix("\"") ? String($0.dropFirst().dropLast()) : $0 }
    let spec: TLA.CompiledSpec
    do { spec = try TLA.compile(files: files) } catch let error as TLA.ApiError {
      XCTAssertEqual(command.status, 255, "\(name): \(error)", line: line)
      XCTAssertTrue(
        command.lines.joined(separator: "\n").contains(error.description), name, line: line)
      return nil
    }
    let result = TLA.check(spec, options: options)
    XCTAssertEqual(result.notes, expected, name, line: line)
    XCTAssertEqual(
      result.status == .success, command.status == 0, "\(name): \(result)", line: line)
    return result
  }

  private func checkHiddenCrashes(part: Int) throws {
    let text = try String(
      contentsOf: root.appendingPathComponent("fixtures/hidden-crashes.txt"), encoding: .utf8)
    let programs = text.components(separatedBy: "\n\n").filter { !$0.isEmpty }
    XCTAssertGreaterThan(programs.count, 45)
    for (index, program) in programs.enumerated() where index % 4 == part {
      try assertSameNotes([try write(program)], String(program.prefix { $0 != "\n" }))
    }
  }

  func testHiddenCrashesFirstPart() throws { try checkHiddenCrashes(part: 0) }
  func testHiddenCrashesSecondPart() throws { try checkHiddenCrashes(part: 1) }
  func testHiddenCrashesThirdPart() throws { try checkHiddenCrashes(part: 2) }
  func testHiddenCrashesFourthPart() throws { try checkHiddenCrashes(part: 3) }

  private var examples: String {
    root.appendingPathComponent("../../../examples").standardizedFileURL.path
  }

  func testShippedExamples() throws {
    for name in ["AsyncCache", "BankTransfer", "BoundedQueue", "Counter", "ProvableLedger", "Race"]
    {
      try assertSameNotes(["\(examples)/swift-source/\(name).swift"], name)
    }
  }

  func testShippedExamplesOfSeveralFiles() throws {
    let checkout = ["Checkout", "CheckoutRules"].map { "\(examples)/app-code/\($0).swift" }
    try assertSameNotes(checkout)
    let steps = try String(
      contentsOfFile: "\(examples)/app-code/Checkout.ndjson", encoding: .utf8)
    try assertSameNotes(checkout, trace: steps)
    for name in ["AbstractBank", "Bank", "SplitBank"] {
      try assertSameNotes(["\(examples)/refinement/\(name).swift"], name)
    }
  }

  /// Programs with async calls, callbacks, dictionaries, objects, text and observers.
  func testOtherKindsOfPrograms() throws {
    let cases = root.appendingPathComponent("../../../scripts/audit-cases").standardizedFileURL.path
    for name in [
      "AsyncClosureArgument", "CallbackThrowsSafe", "DictOrder", "InheritOverloads",
      "ManagedStorage", "NoRuleThrows", "ObservableSafe", "ObservedField", "OrderSet",
      "StoredClosure", "UuidEq",
    ] {
      try assertSameNotes(["\(cases)/\(name).swift"], name)
    }
  }

  private let light = """
    struct Light {
      private(set) var level = 0
      init() {}
      mutating func up() { if level < 2 { level += 1 } }
      func down(_ n: Int) -> Int { n == 0 ? 0 : 1 + down(n + 1) }
    }
    /// @always
    func low(_ light: Light) -> Bool { light.level < LIMIT }

    """
  private let plain = "/// @always\nfunc bad(_ n: Int) -> Bool { n < 2 }\n"

  func testRestartsAndBounds() throws {
    let restarted = try assertSameNotes([
      try write(light.replacingOccurrences(of: "LIMIT", with: "3"))
    ])
    XCTAssertEqual(
      restarted?.notes,
      [
        "search: every order of up to 6 calls",
        "tla-swift starts again with fewer functions: Light.down(1) can't be followed: its calls nest too deeply, as in a recursion without an end",
        "NOT COVERED by this result: a crash in Light.down: its calls nest too deeply, as in a recursion without an end",
      ])
    let endless = """
      nonisolated(unsafe) var count = 0
      func up() { count += 1 }
      /// @always
      func positive() -> Bool { count >= 0 }
      """
    let bounded = try assertSameNotes([try write(endless)])
    XCTAssertEqual(
      bounded?.notes,
      ["search: global search exceeded 10000 distinct states, checking up to 6 calls"])
    let guarded = """
      func share(_ n: Int) -> Int { precondition(n > 100); return 6 / n }
      func half(_ n: Int) -> Int { n == 0 ? 0 : 8 / n }
      """
    XCTAssertEqual(
      try assertSameNotes([try write(guarded)])?.notes.last,
      "NOT COVERED by this result: share(_:), because a precondition forbids every value tried. Give it other values with @range or @values"
    )
  }

  func testEveryGroupIsCheckedAfterAFailure() throws {
    let other = """
      struct Meter { private(set) var n = 0; init() {}; mutating func add(_ k: Int) { n += k } }
      /// @always
      func small(_ meter: Meter) -> Bool { meter.n < 900 }

      """
    let broken = light.replacingOccurrences(of: "LIMIT", with: "2")
    let result = try assertSameNotes([try write(broken + other + plain)])
    XCTAssertEqual(result?.violation?.name, "low")
    XCTAssertEqual(result?.notes.last, "search: only the values tried")
  }

  func testNothingToReportIsAnEmptyList() throws {
    let source = """
      nonisolated(unsafe) var isOn = false
      func flip() { isOn.toggle() }
      /// @always
      func eitherWay() -> Bool { isOn || !isOn }
      """
    let result = try assertSameNotes([try write(source)])
    XCTAssertEqual(result?.status, .success)
    XCTAssertEqual(result?.notes, [])
  }

  func testTraces() throws {
    let steps = "{}\n{\"action\":\"up\"}"
    let good = light.replacingOccurrences(of: "LIMIT", with: "3")
    let later = "/// @eventually\nfunc full(_ light: Light) -> Bool { light.level == 2 }\n"
    let result = try assertSameNotes([try write(good + later + plain)], trace: steps)
    XCTAssertEqual(result?.status, .success)
    XCTAssertEqual(
      result?.notes,
      [
        "NOT COVERED by this result: the rules about plain values: bad. They have no state to follow, so check them without --trace",
        "NOT COVERED by this result: full. A trace check looks only at rules about one state",
      ])
    let broken = light.replacingOccurrences(of: "LIMIT", with: "1")
    XCTAssertEqual(
      try assertSameNotes([try write(broken + plain)], trace: steps)?.violation?.name, "low")
    let refused = try assertSameNotes([try write(plain)], trace: "{}")
    XCTAssertEqual(refused?.status, .error)
    XCTAssertEqual(
      refused?.failure?.message, "--trace follows a state, but the file has no state to check")
    let two =
      good
      + good.replacingOccurrences(of: "Light", with: "Lamp")
      .replacingOccurrences(of: "low", with: "dim")
    XCTAssertEqual(try assertSameNotes([try write(two)], trace: steps)?.status, .error)
  }

  func testSourceTextAndOwnConfiguration() throws {
    let source = light.replacingOccurrences(of: "LIMIT", with: "3")
    let spec = try TLA.compile(source: source, fileName: "Light.swift")
    let notes = TLA.check(spec).notes
    XCTAssertEqual(notes.count, 3)
    let own = try TLA.compile(
      source: source.replacingOccurrences(of: "1 + down", with: "0 * down"),
      fileName: "Light.swift", config: spec.config)
    XCTAssertEqual(TLA.check(own).notes, ["search: every order of up to 6 calls"])
    let bad = try TLA.compile(source: plain, fileName: "Plain.swift")
    let ownBad = try TLA.compile(source: plain, fileName: "Plain.swift", config: bad.config)
    var traced = TLA.CheckOptions()
    traced.trace = "{}"
    XCTAssertEqual(TLA.check(ownBad, options: traced).status, .error)
    XCTAssertEqual(TLA.check(own, options: traced).status, .success)
    let module = "---- MODULE M ----\nVARIABLE x\nInit == x = 0\nNext == x' = x\n====\n"
    let tla = try TLA.compile(source: module, fileName: "M.tla", config: "INIT Init\nNEXT Next")
    XCTAssertEqual(TLA.check(tla).notes, [])
  }
}
