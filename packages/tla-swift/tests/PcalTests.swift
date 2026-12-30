import XCTest

@testable import TLA

final class PcalTests: XCTestCase {
  private func logSession() -> (PcalSession, () -> String) {
    var logged = ""
    let session = createPcalSession { line in logged += line }
    return (session, { logged })
  }

  private let counterSpec = #"""
    ---- MODULE Counter ----
    EXTENDS Naturals
    (* --algorithm Counter
    variables x = 0;
    begin
      while x < 3 do
        x := x + 1;
      end while;
    end algorithm; *)
    \* BEGIN TRANSLATION (chksum(pcal) = "f3520a51" /\ chksum(tla) = "5821f1e4")
    VARIABLES pc, x

    vars == << pc, x >>

    Init == (* Global variables *)
            /\ x = 0
            /\ pc = "Lbl_1"

    Lbl_1 == /\ pc = "Lbl_1"
             /\ IF x < 3
                   THEN /\ x' = x + 1
                        /\ pc' = "Lbl_1"
                   ELSE /\ pc' = "Done"
                        /\ x' = x

    (* Allow infinite stuttering to prevent deadlock on termination. *)
    Terminating == pc = "Done" /\ UNCHANGED vars

    Next == Lbl_1
               \/ Terminating

    Spec == Init /\ [][Next]_vars

    Termination == <>(pc = "Done")

    \* END TRANSLATION
    ====
    """#

  func testValidatesCounterChecksums() throws {
    let (session, logged) = logSession()
    let results = try validatePcalModule(session, counterSpec.components(separatedBy: "\n"))
    XCTAssertEqual(results.items, [.noDivergence], logged())
    XCTAssertEqual(logged(), "Labels added.")
  }

  func testReportsAlgorithmDivergence() throws {
    let spec = counterSpec.replacingOccurrences(of: "x := x + 1", with: "x := x + 2")
    let (session, logged) = logSession()
    let results = try validatePcalModule(session, spec.components(separatedBy: "\n"))
    XCTAssertEqual(results.items, [.pcalDivergenceExists], logged())
  }

  func testFairAlgorithmChecksum() throws {
    let spec = #"""
      ---- MODULE Fair ----
      EXTENDS Naturals
      (* --fair algorithm Fair
      variables x = 0;
      begin
        Step: while x < 3 \/ x = 4 do
          x := x + 1;
        end while;
      end algorithm; *)
      \* BEGIN TRANSLATION (chksum(pcal) = "2c64e8f2" /\ chksum(tla) = "e3ed5ed0")
      VARIABLES pc, x

      vars == << pc, x >>

      Init == (* Global variables *)
              /\ x = 0
              /\ pc = "Step"

      Step == /\ pc = "Step"
              /\ IF x < 3 \/ x = 4
                    THEN /\ x' = x + 1
                         /\ pc' = "Step"
                    ELSE /\ pc' = "Done"
                         /\ x' = x

      (* Allow infinite stuttering to prevent deadlock on termination. *)
      Terminating == pc = "Done" /\ UNCHANGED vars

      Next == Step
                 \/ Terminating

      Spec == /\ Init /\ [][Next]_vars
              /\ WF_vars(Next)

      Termination == <>(pc = "Done")

      \* END TRANSLATION
      ====
      """#
    let (session, logged) = logSession()
    let results = try validatePcalModule(session, spec.components(separatedBy: "\n"), .v174)
    XCTAssertEqual(results.items, [.noDivergence], logged())
  }

  func testMacroExpansionChecksum() throws {
    let spec = #"""
      ---- MODULE Macros ----
      (* --algorithm Macros {
        variable x = 0;
        macro assign(value) { x := value }
        macro wrap() { assign(42) }
        { a: wrap() }
      } *)
      \* BEGIN TRANSLATION (chksum(pcal) = "c5cd8d6a" /\ chksum(tla) \in STRING)
      VARIABLE x
      \* END TRANSLATION
      ====
      """#
    let (session, logged) = logSession()
    let results = try validatePcalModule(session, spec.components(separatedBy: "\n"))
    XCTAssertEqual(results.items, [.noDivergence], logged())
  }

  func testReportsUndeclaredAssignment() throws {
    let spec = #"""
      ---- MODULE Undeclared ----
      (* --algorithm Undeclared
      variables x = 0;
      begin
        a: y := 1;
      end algorithm; *)
      \* BEGIN TRANSLATION (chksum(pcal) = "ffffffff" /\ chksum(tla) = "ffffffff")
      VARIABLE x
      \* END TRANSLATION
      ====
      """#
    let (session, logged) = logSession()
    let results = try validatePcalModule(session, spec.components(separatedBy: "\n"))
    XCTAssertEqual(results.items, [.pcalDivergenceExists, .tlaDivergenceExists])
    XCTAssertTrue(
      logged().hasPrefix(
        "\nUnrecoverable error:\n -- Assignment to undeclared variable y\n    at line 5, column 6.\n"
      ),
      logged())
  }

  func testReportsDuplicateMacros() throws {
    let spec = #"""
      ---- MODULE Duplicate ----
      (* --algorithm Duplicate {
        variable x = 0;
        macro first() { x := 1 }
        macro second() { x := 2 }
        macro second() { x := 3 }
        macro first() { x := 4 }
        { first() }
      } *)
      \* BEGIN TRANSLATION (chksum(pcal) \in STRING /\ chksum(tla) \in STRING)
      VARIABLE x
      \* END TRANSLATION
      ====
      """#
    let (session, logged) = logSession()
    _ = try validatePcalModule(session, spec.components(separatedBy: "\n"))
    XCTAssertEqual(
      logged(),
      "\nUnrecoverable error:\n -- Multiple definitions of macro name `first'.\n")
  }

  func testOptionsErrorAndUnicodeArgument() throws {
    let optionError = counterSpec.replacingOccurrences(
      of: "(* --algorithm", with: "(* PlusCal options (-bogus) *)\n(* --algorithm")
    let (session, logged) = logSession()
    let results = try validatePcalModule(session, optionError.components(separatedBy: "\n"))
    XCTAssertEqual(results.items, [.noDivergence], logged())
    XCTAssertTrue(logged().contains("Unknown or illegal option in options statement: -bogus.."))

    let unicodeOption = counterSpec.replacingOccurrences(
      of: "(* --algorithm", with: "(* PlusCal options (-spec A\u{1F600}B) *)\n(* --algorithm")
    let (unicodeSession, unicodeLogged) = logSession()
    let unicodeResults = try validatePcalModule(
      unicodeSession, unicodeOption.components(separatedBy: "\n"))
    XCTAssertEqual(unicodeResults.items, [.noDivergence], unicodeLogged())
  }

  func testUnterminatedString() throws {
    let spec = #"""
      ---- MODULE Quote ----
      (* --algorithm Quote
      begin
        a: print "abc;
      end algorithm; *)
      \* BEGIN TRANSLATION
      \* END TRANSLATION
      ====
      """#
    let (session, logged) = logSession()
    let results = try validatePcalModule(session, spec.components(separatedBy: "\n"))
    XCTAssertEqual(results.items, [.errorEncountered])
    XCTAssertTrue(logged().contains("Unterminated string in line 4."), logged())
  }

  func testNoPlusCalAndNoTranslationResults() throws {
    let plain = "---- MODULE Plain ----\nVARIABLE x\n====\n"
    let (plainSession, _) = logSession()
    XCTAssertEqual(
      try validatePcalModule(plainSession, plain.components(separatedBy: "\n")).items,
      [.noPluscalExists])

    let noTranslation = #"""
      ---- MODULE NoTranslation ----
      (* --algorithm NoTranslation
      variables x = 0;
      begin
        x := x + 1;
      end algorithm; *)
      ====
      """#
    let (session, logged) = logSession()
    XCTAssertEqual(
      try validatePcalModule(session, noTranslation.components(separatedBy: "\n")).items,
      [.noTranslationExists])
    XCTAssertEqual(logged(), "")
  }

  func testParsesAndFormatsMultiProcessAlgorithm() throws {
    let spec = #"""
      ---- MODULE Multi ----
      (* --algorithm Multi
      variables x = 0;
      process P = 1
      begin
        A: x := x + 1;
      end process;
      process Q = 2
      begin
        B: x := x + 1;
      end process;
      end algorithm; *)
      ====
      """#
    let (session, logged) = logSession()
    let lines = spec.components(separatedBy: "\n")
    let beginLine = lines.firstIndex { $0.contains("--algorithm") }!
    let column = lines[beginLine].range(of: "--algorithm")!.upperBound.utf16Offset(
      in: lines[beginLine])
    let reader = PcalCharReader(
      lines, Array(lines[beginLine].unicodeScalars), beginLine, column, column)
    let parsed = try parsePcalAlgorithm(session, reader, false)
    XCTAssertTrue(parsed.ast is PcalMultiprocess)
    let formatted = formatPcalNode(parsed.ast, session.params.inputVersionNumber)
    XCTAssertTrue(formatted.contains("\"multiprocess\""), formatted)
    XCTAssertTrue(formatted.contains("\"P\""), formatted)
    XCTAssertTrue(formatted.contains("\"Q\""), formatted)
    XCTAssertEqual(logged(), "")
  }

  func testRenamesAmbiguousSymbols() throws {
    let spec = #"""
      ---- MODULE Rename ----
      (* --algorithm Rename
      variables y = 0;
      process P = 1
      variables x = 1;
      begin
        A: x := x + 1;
      end process;
      process Q = 2
      variables x = 1;
      begin
        B: x := x + 1;
      end process;
      end algorithm; *)
      ====
      """#
    let (session, logged) = logSession()
    let lines = spec.components(separatedBy: "\n")
    let beginLine = lines.firstIndex { $0.contains("--algorithm") }!
    let column = lines[beginLine].range(of: "--algorithm")!.upperBound.utf16Offset(
      in: lines[beginLine])
    let parsed = try parsePcalAlgorithm(
      session,
      PcalCharReader(lines, Array(lines[beginLine].unicodeScalars), beginLine, column, column),
      false)
    try translatePcalAlgorithm(parsed, session.log)
    XCTAssertTrue(logged().contains("Warning: symbols were renamed."), logged())
  }

  func testProcedureAndCallGotoChecksums() throws {
    let spec = #"""
      ---- MODULE Test ----
      EXTENDS Naturals, Sequences, FiniteSets
      (* --algorithm Proc
      variables x = 0;
      procedure Inc(n)
      variables t = 1;
      begin
        P1: x := x + n;
        P2: return;
      end procedure;
      begin
        a: call Inc(2);
        b: print x;
      end algorithm; *)
      \* BEGIN TRANSLATION (chksum(pcal) = "ee3ad835" /\ chksum(tla) \in STRING)
      VARIABLE x
      \* END TRANSLATION
      ====
      """#
    let (session, logged) = logSession()
    XCTAssertEqual(
      try validatePcalModule(session, spec.components(separatedBy: "\n")).items,
      [.noDivergence], logged())
  }

  func testCSyntaxWithMacroAndProcessChecksum() throws {
    let spec = #"""
      ---- MODULE Test ----
      EXTENDS Naturals, Sequences, FiniteSets
      (* --algorithm CSyntax {
        variables x = 0, y = 1;
        define { D == x + y }
        macro inc(v) { x := x + v }
        procedure P(a) {
          P1: x := x + a;
        }
        {
          a: inc(2);
          b: if (x > 0) { x := 0; } else { y := 2; };
          c: either { x := 1; } or { y := 2; };
          d: while (x < 3) { x := x + 1; };
          e: call P(1);
        }
      } *)
      \* BEGIN TRANSLATION (chksum(pcal) = "43c945bc" /\ chksum(tla) \in STRING)
      VARIABLE x
      \* END TRANSLATION
      ====
      """#
    let (session, logged) = logSession()
    XCTAssertEqual(
      try validatePcalModule(session, spec.components(separatedBy: "\n")).items,
      [.noDivergence], logged())
    XCTAssertEqual(logged(), "Warning: symbols were renamed.")
  }

  func testMultiprocessProceduresChecksum() throws {
    let spec = #"""
      ---- MODULE Test ----
      EXTENDS Naturals, Sequences, FiniteSets
      (* --algorithm MultiProc
      variables x = 0;
      procedure Inc(n)
      variables t = 0;
      begin
        I1: x := x + n;
        I2: return;
      end procedure;
      procedure Double(n)
      begin
        D1: call Inc(n);
        D2: x := x * 2;
        D3: return;
      end procedure;
      process P = 1
      begin
        P1: call Double(2);
        P2: print x;
      end process;
      process Q = 2
      begin
        Q1: call Inc(3);
      end process;
      end algorithm; *)
      \* BEGIN TRANSLATION (chksum(pcal) = "8040be" /\ chksum(tla) \in STRING)
      VARIABLE x
      \* END TRANSLATION
      ====
      """#
    let (session, logged) = logSession()
    XCTAssertEqual(
      try validatePcalModule(session, spec.components(separatedBy: "\n")).items,
      [.noDivergence], logged())
    XCTAssertEqual(logged(), "Warning: symbols were renamed.")
  }

  func testFairnessOptionAndMacroSubscriptChecksums() throws {
    let fair = #"""
      ---- MODULE Test ----
      EXTENDS Naturals, Sequences, FiniteSets
      (* PlusCal options (-wf) *)
      (* --algorithm FairOpt
      variables x = 0;
      process P = 1
      begin
        A: x := x + 1;
      end process;
      process Q = 2
      begin
        B: x := x + 2;
      end process;
      end algorithm; *)
      \* BEGIN TRANSLATION (chksum(pcal) = "e3faedfa" /\ chksum(tla) \in STRING)
      VARIABLE x
      \* END TRANSLATION
      ====
      """#
    let (fairSession, fairLog) = logSession()
    XCTAssertEqual(
      try validatePcalModule(fairSession, fair.components(separatedBy: "\n")).items,
      [.noDivergence], fairLog())

    let macro = #"""
      ---- MODULE Test ----
      EXTENDS Naturals, Sequences, FiniteSets
      (* PlusCal options (-label) *)
      (* --algorithm MacroSub
      variables x = <<0, 0>>;
      macro setAt(a, i, v) begin a[i] := v; end macro;
      begin
        a: setAt(x, 1, 5);
        b: x[2] := x[1];
      end algorithm; *)
      \* BEGIN TRANSLATION (chksum(pcal) = "3f69c478" /\ chksum(tla) \in STRING)
      VARIABLE x
      \* END TRANSLATION
      ====
      """#
    let (macroSession, macroLog) = logSession()
    XCTAssertEqual(
      try validatePcalModule(macroSession, macro.components(separatedBy: "\n")).items,
      [.noDivergence], macroLog())
  }

  func testGotoMissingLabelAndMultipleAssignmentErrors() throws {
    let gotoSpec = #"""
      ---- MODULE Test ----
      (* --algorithm BadGoto
      variables x = 0;
      begin
        a: goto missing;
      end algorithm; *)
      \* BEGIN TRANSLATION (chksum(pcal) = "ffffffff" /\ chksum(tla) \in STRING)
      VARIABLE x
      \* END TRANSLATION
      ====
      """#
    let (gotoSession, gotoLog) = logSession()
    _ = try validatePcalModule(gotoSession, gotoSpec.components(separatedBy: "\n"))
    XCTAssertEqual(
      gotoLog(),
      "\nUnrecoverable error:\n -- goto to non-existent label `missing' at line 5, column 6.\n")

    let assignSpec = #"""
      ---- MODULE Test ----
      (* --algorithm Errors
      variables x = 0;
      begin
        a: x := x + 1 || x := x + 2;
      end algorithm; *)
      \* BEGIN TRANSLATION (chksum(pcal) \in STRING /\ chksum(tla) \in STRING)
      VARIABLE x
      \* END TRANSLATION
      ====
      """#
    let (assignSession, assignLog) = logSession()
    _ = try validatePcalModule(assignSession, assignSpec.components(separatedBy: "\n"))
    XCTAssertTrue(assignLog().contains("Multiple assignment to x"), assignLog())
  }

  func testVersionNumbers() {
    XCTAssertEqual(getPcalVersionNumber("1.12"), 1120)
    XCTAssertEqual(getPcalVersionNumber("1.903"), 1903)
    XCTAssertEqual(getPcalVersionNumber("1.9999"), -1)
    XCTAssertEqual(getPcalVersionNumber("abc"), -1)
  }

  func testModuleValidatorReportsBothChecksumWarnings() throws {
    let source = #"""
      ---- MODULE W ----
      (* --algorithm W
      variables x = 0;
      begin
        a: x := x + 1;
      end algorithm; *)
      \* BEGIN TRANSLATION (chksum(pcal) = "00000000" /\ chksum(tla) = "00000000")
      VARIABLE x
      \* END TRANSLATION
      ====
      """#
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("tla-pcal-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let fileURL = directory.appendingPathComponent("W.tla")
    try source.write(to: fileURL, atomically: true, encoding: .utf8)
    let report = try getSanyReport(fileURL.path, { _ in nil }).analyze()
    let output = report.text
    XCTAssertTrue(
      output.contains("Warnings (1) during syntax parsing of W:"), output)
    XCTAssertTrue(output.contains("In module W"), output)
    XCTAssertTrue(
      output.contains(
        "Both the PlusCal algorithm and its TLA+ translation in module W have changed since the last translation."
      ),
      output)
  }
}
