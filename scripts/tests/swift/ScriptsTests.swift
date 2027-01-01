import XCTest

@testable import scripts

final class ScriptsTests: XCTestCase {
  private let root = "/tmp/tla-ts/packages/conformance/test/tlc/"

  private func summary(
    _ log: String, previousCommit: String = "", previousFailures: Set<String> = []
  ) throws -> ConformanceSummary {
    let parsed = try parseConformanceLog(log)
    return ConformanceSummary(
      records: parsed.records, logCount: 1,
      incompleteLogs: parsed.isComplete ? [] : ["result-a.log"],
      expectedShards: 1, commit: "abc", previousCommit: previousCommit,
      previousFailures: previousFailures, commitsBetween: [])
  }

  func testSummaryCountsFoldersAndNamesLostCases() throws {
    let log = """
      PASS \(root)generated/binary/cross/a.tla [assume]
      FAIL \(root)generated/binary/cross/b.tla [assume]: Expected exit 10, got 0
      - 2154:1 expected
      + actual
      - ignored
      FAIL \(root)checker/c.tla: Expected exit 0, got 12
      1 passed, 2 failed
      """
    let summary = try summary(
      log, previousCommit: "0123456789abcdef", previousFailures: ["tlc/checker/c.tla"])
    XCTAssertEqual(summary.lost, ["tlc/generated/binary/cross/b.tla [assume]"])
    XCTAssertEqual(
      summary.failureTable(),
      "case\treason\texpected\tactual\n"
        + "tlc/generated/binary/cross/b.tla [assume]\tExpected exit 10, got 0\t2154:1 expected\tactual\n"
        + "tlc/checker/c.tla\tExpected exit 0, got 12\t\t\n")
    let markdown = try summary.markdown()
    for line in [
      "| generated/binary | 1 | 1 | 2 |", "| checker | 0 | 1 | 1 |",
      "| Broken specs that pass (expected error, got 0) | 1 |", "| Correct specs refused | 1 |",
      "## Lost since 0123456789ab",
    ] {
      XCTAssertTrue(lines(of: markdown).contains(line), line)
    }
    XCTAssertTrue(summary.isComplete)
  }

  func testSummaryFailsWhileAKnownFailureRemains() throws {
    let failing = try summary(
      "FAIL \(root)checker/c.tla: Expected exit 0, got 12\n0 passed, 1 failed\n",
      previousCommit: "0123456789abcdef", previousFailures: ["tlc/checker/c.tla"])
    XCTAssertEqual(failing.lost, [])
    XCTAssertFalse(failing.didPass)
    XCTAssertTrue(try summary("PASS \(root)checker/c.tla\n1 passed, 0 failed\n").didPass)
  }

  func testSummaryReportsALogWithoutTotals() throws {
    let summary = try summary("PASS \(root)checker/a.tla\n")
    XCTAssertFalse(summary.isComplete)
    XCTAssertTrue(try summary.markdown().contains("- `result-a.log` did not finish"))
  }

  func testMissingLinesKeepsOrderAndIgnoresTimes() throws {
    let actual = "one\nFinished in 12s at (2026-01-02 03:04:05)\ntwo\n"
    XCTAssertEqual(
      try missingLines(expected: "one\nFinished in 0s at (2025-01-01 00:00:00)", actual: actual), []
    )
    XCTAssertEqual(try missingLines(expected: "Finished in 0s at (<time>)", actual: actual), [])
    XCTAssertEqual(try missingLines(expected: "two\n\none", actual: actual), ["one"])
    func step(_ name: String, _ line: Int, _ module: String) -> String {
      "State 2: <\(name) line \(line), col 3 to line \(line), col 9 of module \(module)>"
    }
    let compiled = step("pay", 7, "Program")
    XCTAssertEqual(try missingLines(expected: step("pay", 9, "Program"), actual: compiled), [])
    XCTAssertEqual(
      try missingLines(expected: step("fail", 7, "Program"), actual: compiled).count, 1)
    XCTAssertEqual(
      try missingLines(expected: step("pay", 9, "Lamp"), actual: step("pay", 7, "Lamp")).count, 1)
  }

  func testExitCodesComeFromSentencesAboutTheCommand() throws {
    XCTAssertEqual(
      try exitCodes(in: "The command exits with status 12. It has 3 states.", subject: "A.swift"),
      [12])
    XCTAssertEqual(try exitCodes(in: "Another tool exits with 7.", subject: "A.swift"), [])
  }

  func testRunCommandStopsAtTheTimeout() throws {
    let stopped = try runCommand(["sleep", "30"], timeout: 0.2)
    XCTAssertNil(stopped.exitCode)
    XCTAssertLessThan(stopped.seconds, 10)
    let finished = try runCommand(["/bin/sh", "-c", "cat; echo bad >&2; exit 3"], input: "in")
    XCTAssertEqual(finished.exitCode, 3)
    XCTAssertEqual(finished.output, "in")
    XCTAssertEqual(finished.errorOutput, "bad\n")
  }

  func testAuditReadsTheMarkOfARefusedCase() throws {
    XCTAssertTrue(try findRefusalMark("// audit: refused\nvar n = 0\n"))
    XCTAssertFalse(try findRefusalMark("var n = 0 // audit: refused\n"))
    XCTAssertThrowsError(try findRefusalMark("// audit: refused on Linux\n"))
  }

  private func makeSil(
    main: [String] = [], _ functions: [(name: String, symbol: String, references: [String])],
    tables: [String] = []
  ) -> AuditSil {
    let bodies = [("main", "main", main)] + functions
    let text = bodies.map { name, symbol, references in
      "// \(name)\n// Isolation: unspecified\nsil hidden [ossa] @\(symbol) : $@convention(thin) () -> () {\nbb0:\n"
        + references.map { reference in
          reference.hasPrefix("#")
            ? "  %1 = class_method %0, \(reference) : (A) -> () -> (), $@convention(method) (A) -> ()\n"
            : "  %1 = function_ref @\(reference) : $@convention(thin) () -> ()\n"
        }.joined() + "} // end sil function '\(symbol)'\n"
    }
    return AuditSil((text + tables).joined(separator: "\n"))
  }

  private func findCoverage(
    _ functions: [(name: String, symbol: String, references: [String])], calls: [String],
    tables: [String] = [], output: [String]
  ) -> AuditCoverage {
    scripts.findCoverage(
      program: makeSil(functions), calls: makeSil(main: calls, functions, tables: tables),
      output: output)
  }

  func testAuditSeesWhichFunctionsAPassLeftOut() {
    let functions = [
      ("add(_:)", "$s5Audit3add", [String]()), ("run(_:)", "$s5Audit3run", []),
      ("go(run:)", "$s5Audit2go", []), ("ok()", "$s5Audit2ok", []),
    ]
    let advice = "rules: none, so only a crash fails the check. To add one, put /// @always"
    XCTAssertEqual(
      findCoverage(
        functions, calls: ["$s5Audit3add"], output: ["state: n", "actions: go(run:)", advice]),
      .uncalled("add(_:)"))
    let passed = ["state: n", "actions: go(run:)", "rules: ok"]
    XCTAssertEqual(
      findCoverage(functions, calls: ["$s5Audit2go", "$s5Audit3run"], output: passed),
      .uncalled("run(_:)"))
    XCTAssertEqual(
      findCoverage(functions, calls: ["$s5Audit2go", "$s5Audit2ok"], output: passed), .complete)
    XCTAssertEqual(
      findCoverage(
        functions, calls: ["$s5Audit3run"],
        output: ["state: n", "actions: go(run:), run(_:)"] + passed),
      .uncalled("run(_:)"), "the check started again without it")
  }

  func testAuditSeesWhatAPassNamesAsNotCovered() {
    let functions = [
      ("bad.unsafeMutableAddressor", "$s5Audit3bad", [String]()),
      ("default argument 0 of pay(_:)", "$s5Audit3payA", []),
      ("use()", "$s5Audit3use", ["$s5Audit5Token"]), ("Token.init(n:)", "$s5Audit5Token", []),
    ]
    func name(_ call: String, _ limit: String) -> String? {
      findNamedLimit(
        calls: makeSil(main: [call], functions), output: ["NOT COVERED by this result: \(limit)"])
    }
    let value = "the first value of bad changes or makes a Till"
    XCTAssertEqual(name("$s5Audit3bad", value), "the first value of bad ")
    XCTAssertNil(name("$s5Audit3use", value))
    XCTAssertNil(name("$s5Audit3bad", "the first value of badge changes or makes a Till"))
    XCTAssertEqual(
      name("$s5Audit3payA", "a crash in default argument 0 of pay(_:)"),
      "default argument 0 of pay(_:)")
    let ending = "what Token.deinit does, because the checker never runs a deinit"
    XCTAssertEqual(name("$s5Audit3use", ending), "what Token.deinit does")
    XCTAssertNil(name("$s5Audit3bad", ending))
  }

  func testAuditCountsInitsAndSubscripts() {
    let functions = [
      ("Box.init()", "$s5Audit3BoxA", [String]()), ("Box.init(steps:)", "$s5Audit3BoxB", []),
      ("Box.subscript.getter", "$s5Audit3Boxcig", ["other"]),
      ("Box.subscript.modify", "$s5Audit3BoxciM", []),
      ("Log.init(n:)", "$s5Audit3LogB", []), ("Loud.init(n:)", "$s5Audit4LoudB", ["other"]),
    ]
    func cover(_ call: String, _ output: String...) -> AuditCoverage {
      findCoverage(functions, calls: [call], output: ["state: Box"] + output)
    }
    XCTAssertEqual(cover("$s5Audit3BoxB", "starts: Box.init()"), .uncalled("Box.init(steps:)"))
    XCTAssertEqual(cover("$s5Audit3BoxB", "starts: Box.init(), Box.init(steps:)"), .complete)
    let leftOut = "NOT COVERED by this result: Box.init(steps:) takes a [() -> Int]"
    XCTAssertEqual(cover("$s5Audit3BoxB", leftOut), .uncalled("Box.init(steps:)"))
    XCTAssertEqual(cover("$s5Audit3BoxA", leftOut), .complete)
    XCTAssertEqual(
      cover("$s5Audit3BoxA"), .undecided("can't tell which init the check starts with"))
    XCTAssertEqual(
      cover("$s5Audit3BoxciM", "called in every state to find a crash: Box.subscript"),
      .uncalled("Box.subscript.setter"))
    XCTAssertEqual(
      cover("$s5Audit3Boxcig", "called in every state to find a crash: Box.subscript"), .complete)
    XCTAssertEqual(cover("$s5Audit3BoxciM", "actions: Box.subscript.setter"), .complete)
    XCTAssertEqual(cover("$s5Audit3LogB"), .complete, "it only stores its argument")
    XCTAssertEqual(
      cover("$s5Audit4LoudB"), .undecided("can't tell whether the check calls Loud.init(n:)"))
  }

  func testAuditSaysWhichCallsItCannotTellApart() {
    let functions = [
      ("add(_:)", "$s5Audit3addSi", [String]()), ("add(_:)", "$s5Audit3addSS", []),
      ("A.f()", "$s5Audit1AC1f", []), ("B.f()", "$s5Audit1BC1f", []),
    ]
    XCTAssertEqual(
      findCoverage(
        functions, calls: ["$s5Audit3addSS"], output: ["state: n", "actions: add(_:) with Int"]),
      .undecided("can't tell which add(_:) the check calls"))
    let table = [
      "sil_vtable A {\n  #A.f: (A) -> () -> () : @$s5Audit1AC1f\t// A.f()\n}",
      "sil_vtable B {\n  #A.f: (A) -> () -> () : @$s5Audit1BC1f [override]\t// B.f()\n}",
    ]
    XCTAssertEqual(
      findCoverage(
        functions, calls: ["#A.f"], tables: table, output: ["state: A", "actions: A.f()"]),
      .undecided("can't tell whether the check calls B.f() or that of another type"))
    XCTAssertEqual(
      findCoverage(
        functions, calls: ["#A.f"], tables: table, output: ["state: A", "actions: A.f(), B.f()"]),
      .complete)
    XCTAssertEqual(
      findCoverage(functions, calls: ["#P.f"], output: ["state: A"]),
      .undecided("can't tell which function #P.f is"))
  }

  func testAuditVerdictCatchesFalsePassAndMissedTrap() throws {
    func verdict(
      _ native: AuditNativeOutcome, _ checker: AuditCheckerOutcome, isRefusalExpected: Bool = false
    ) -> AuditVerdict {
      auditVerdict(native: native, checker: checker, isRefusalExpected: isRefusalExpected)
    }
    XCTAssertEqual(verdict(.violated, .exited(0, detail: "")), .falsePass)
    XCTAssertEqual(verdict(.trap, .exited(0, detail: "")), .missedTrap)
    XCTAssertEqual(verdict(.violated, .exited(12, detail: "")), .ok)
    XCTAssertEqual(verdict(.trap, .exited(14, detail: "")), .ok)
    XCTAssertEqual(verdict(.passed, .exited(0, detail: "")), .ok)
    XCTAssertEqual(verdict(.passed, .exited(12, detail: "")), .check)
    XCTAssertEqual(verdict(.violated, .timedOut), .timeout)
    XCTAssertEqual(verdict(.violated, .exited(14, detail: "")), .falseTrap)
    for native in [AuditNativeOutcome.passed, .violated, .trap] {
      XCTAssertEqual(verdict(native, .exited(255, detail: "")), .falseTrap)
      XCTAssertEqual(verdict(native, .refused("")), .newRefusal)
      XCTAssertEqual(verdict(native, .refused(""), isRefusalExpected: true), .ok)
    }
    XCTAssertEqual(
      verdict(.violated, .exited(12, detail: ""), isRefusalExpected: true), .oldRefusal)
    XCTAssertEqual(verdict(.passed, .exited(0, detail: ""), isRefusalExpected: true), .oldRefusal)
    XCTAssertEqual(
      verdict(.violated, .exited(0, detail: ""), isRefusalExpected: true), .falsePass)
    XCTAssertEqual(verdict(.passed, .undecided("")), .undecided)
    XCTAssertEqual(verdict(.passed, .undecided(""), isRefusalExpected: true), .undecided)
    XCTAssertEqual(verdict(.violated, .undecided("")), .falsePass)
    XCTAssertEqual(verdict(.trap, .undecided("")), .missedTrap)
    XCTAssertTrue(AuditVerdict.undecided.isFailure)
    XCTAssertTrue(AuditVerdict.newRefusal.isFailure)
    XCTAssertTrue(AuditVerdict.oldRefusal.isFailure)
    XCTAssertTrue(AuditVerdict.falsePass.isFailure)
    XCTAssertTrue(AuditVerdict.missedTrap.isFailure)
    XCTAssertFalse(AuditVerdict.ok.isFailure)
    XCTAssertEqual(
      try splitCommandLine(".build/debug/tla sil -noGenerateSpecTE"),
      [".build/debug/tla", "sil", "-noGenerateSpecTE"])
    XCTAssertEqual(
      try splitCommandLine(#""/tmp/my tla" --flag 'a b'"#),
      ["/tmp/my tla", "--flag", "a b"])
  }
}
