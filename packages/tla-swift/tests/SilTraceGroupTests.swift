import Foundation
import XCTest

@testable import TLA

/// Files with more rules than the one state that a trace or a dump follows.
final class SilTraceGroupTests: XCTestCase {
  private var folder = URL(fileURLWithPath: "/")

  override func setUpWithError() throws {
    folder = FileManager.default.temporaryDirectory.appendingPathComponent("tla-\(UUID())")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  }

  override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

  /// The exit status and the output of `tla` for a program. An argument with a dot is a file.
  private func run(
    _ source: String, _ arguments: String..., trace: String = ""
  ) throws -> (status: Int, output: String) {
    let program = folder.appendingPathComponent("Program.swift").path
    try Data(source.utf8).write(to: URL(fileURLWithPath: program))
    try Data(trace.utf8).write(to: folder.appendingPathComponent("trace.ndjson"))
    let paths = arguments.map {
      $0.contains(".") ? folder.appendingPathComponent($0).path : $0
    }
    let java = JavaProperties(systemProperties: OrderedMap(), libraries: [folder.path])
    fflush(stdout)
    let pipe = Pipe()
    let streams = [STDOUT_FILENO, STDERR_FILENO]
    let saved = streams.map { dup($0) }
    for stream in streams { dup2(pipe.fileHandleForWriting.fileDescriptor, stream) }
    let result = Result { try checkSpecs([program] + paths, java) }
    fflush(stdout)
    for (stream, copy) in zip(streams, saved) {
      dup2(copy, stream)
      close(copy)
    }
    try pipe.fileHandleForWriting.close()
    let output = pipe.fileHandleForReading.readDataToEndOfFile()
    return (try result.get(), String(decoding: output, as: UTF8.self))
  }

  private func assertContains(_ output: String, _ texts: String..., line: UInt = #line) {
    for text in texts { XCTAssertTrue(output.contains(text), "\(text)\n\(output)", line: line) }
  }

  private let account = """
    struct Low: Error {}
    struct Account {
      private(set) var balance = 2
      init() {}
      /// @values(1, 2, 3)
      mutating func withdraw(_ amount: Int) throws -> Int {
        if amount > balance { throw Low() }
        balance -= amount
        return balance
      }
    }
    /// @contract withdraw modifies balance
    func withdrawn(
      _ amount: Int, _ result: Result<Int, Error>, _ before: Account, _ after: Account
    ) -> Bool {
      switch result {
      case .success(let left): return left == before.balance - amount
      case .failure: return after.balance == before.balance
      }
    }
    /// @always
    func solvent(_ a: Account) -> Bool { a.balance >= LEAST }
    /// @always
    func maxSym(_ l: Int, _ r: Int) -> Bool { max(l, r) == max(r, l) }

    """.replacingOccurrences(of: "LEAST", with: "0")
  private let calls = """
    {"balance":2}
    {"action":"withdraw","args":[1],"returns":LEFT,"state":{"balance":1}}
    {"action":"withdraw","args":[3],"throws":"Low","state":{"balance":1}}
    """
  private let counter = """
    struct Counter {
      private(set) var count = 0
      init() {}
      mutating func bump() { if count < 3 { count += STEP } }
    }

    """.replacingOccurrences(of: "STEP", with: "1")
  private let bumps = "{}\n{\"action\":\"bump\"}"
  private let skipped = "NOT COVERED by this result: the rules about plain values: "

  func testTraceFollowsTheStateAndNamesThePlainRules() throws {
    let allowed = calls.replacingOccurrences(of: "LEFT", with: "1")
    let (status, output) = try run(account, "--trace", "trace.ndjson", trace: allowed)
    XCTAssertEqual(status, 0)
    assertContains(
      output, "rules: withdrawn, solvent\n",
      skipped + "maxSym. They have no state to follow, so check them without --trace\n",
      "The contracts allow the trace: all of its 3 steps keep to them.")
    let refused = calls.replacingOccurrences(of: "LEFT", with: "0")
    XCTAssertEqual(try run(account, "--trace", "trace.ndjson", trace: refused).status, 15)
    let poor = account.replacingOccurrences(of: "balance >= 0", with: "balance >= 2")
    XCTAssertEqual(try run(poor, "--trace", "trace.ndjson", trace: allowed).status, 12)
  }

  func testEveryRuleThatATraceLeavesOutHasALine() throws {
    let rules = """
      /// @always
      func bad(_ n: Int) -> Bool { n < 2 }
      /// @always
      func worse(_ n: Int) -> Bool { n < 1 }
      /// @always
      func small(_ c: Counter) -> Bool { c.count < 9 }

      """
    let (status, output) = try run(rules + counter, "--trace", "trace.ndjson", trace: bumps)
    XCTAssertEqual(status, 0)
    assertContains(output, skipped + "bad, worse. ", "rules: small\n")

    let promised = """
      struct Low: Error {}
      /// @neverThrows
      func half(_ n: Int) throws -> Int { if n == 3 { throw Low() }; return n / 2 }
      /// @always
      func halves(_ n: Int) -> Bool { (try? half(n)) != 9 }

      """
    assertContains(
      try run(
        rules + counter + promised, "--trace", "trace.ndjson", trace: bumps
      ).output, "NOT COVERED by this result: an error that these throw: half\n")

    // Rules about a step or the future, which a trace check has never looked at.
    let later = """
      /// @eventually
      func full(_ c: Counter) -> Bool { c.count == 3 }
      /// @always
      func still(before: Counter, after: Counter) -> Bool { after.count == before.count }
      /// @always
      func small(_ c: Counter) -> Bool { c.count < 9 }

      """
    for more in ["", "/// @always\nfunc bad(_ n: Int) -> Bool { n < 2 }\n"] {
      let output = try run(counter + later + more, "--trace", "trace.ndjson", trace: bumps).output
      assertContains(
        output,
        "NOT COVERED by this result: full, still. A trace check looks only at rules about one state\n"
      )
      XCTAssertEqual(output.contains(skipped + "bad. "), !more.isEmpty)
    }
    let covered = try run(account, "--trace", "trace.ndjson", trace: "{\"balance\":2}").output
    XCTAssertFalse(covered.contains("A trace check looks only"), covered)
  }

  func testTraceWithoutOneStateIsRefused() throws {
    let other = counter.replacingOccurrences(of: "Counter", with: "Meter")
    let rules = """
      /// @always
      func small(_ c: Counter) -> Bool { c.count < 9 }
      /// @always
      func low(_ c: Meter) -> Bool { c.count < 9 }

      """
    let plain = "/// @always\nfunc bad(_ n: Int) -> Bool { n < 2 }\n"
    let several = try run(
      counter + other + rules + plain, "--trace", "trace.ndjson", trace: bumps)
    XCTAssertEqual(several.status, 255)
    assertContains(
      several.output,
      "--trace, -dump and -dumpTrace follow one state, but the file has the rules about Counter and the rules about Meter\n"
    )
    for source in [plain, "func share(_ n: Int) -> Int { n == 9 ? 0 : 6 / n }\n"] {
      let (status, output) = try run(source, "--trace", "trace.ndjson", trace: "{}")
      XCTAssertEqual(status, 255, source)
      assertContains(output, "--trace follows a state, but the file has no state to check\n")
    }
  }

  func testTraceOfAFileWithoutRules() throws {
    let source = counter + "func share(_ n: Int) -> Int { n == 9 ? 0 : 6 / n }\n"
    let (status, output) = try run(source, "--trace", "trace.ndjson", trace: bumps)
    XCTAssertEqual(status, 0)
    assertContains(
      output,
      "NOT COVERED by this result: functions without state. They have no state to follow, so check them without --trace\n",
      "matches all of its 2 steps")
  }

  func testDumpHoldsTheStateAndEveryRuleIsChecked() throws {
    let rules = """
      /// @always
      func bad(_ n: Int) -> Bool { n < 2 }
      /// @always
      func small(_ c: Counter) -> Bool { c.count < LIMIT }

      """
    let note =
      "-dump and -dumpTrace write nothing about this check: they follow the rules about Counter\n"
    let good = rules.replacingOccurrences(of: "LIMIT", with: "9")
    let dumped = try run(counter + good, "-dump", "states.dump")
    XCTAssertEqual(dumped.status, 12)
    assertContains(
      dumped.output, "Checking the rules about plain values: bad\n", note,
      "Error: Invariant bad is violated")
    let states = try String(
      contentsOf: folder.appendingPathComponent("states.dump"), encoding: .utf8)
    XCTAssertEqual(states.components(separatedBy: "count = ").count, 5, states)

    let low = rules.replacingOccurrences(of: "LIMIT", with: "2")
    let traced = try run(counter + low, "-dumpTrace", "json", "trace.json")
    XCTAssertEqual(traced.status, 12)
    assertContains(
      traced.output, note, "Error: Invariant bad is violated", "Error: Invariant small is violated")
    let written = try String(
      contentsOf: folder.appendingPathComponent("trace.json"), encoding: .utf8)
    XCTAssertTrue(written.contains("bump"), written)
  }
}
