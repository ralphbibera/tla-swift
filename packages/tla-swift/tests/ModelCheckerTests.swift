import XCTest

@testable import TLA

final class ModelCheckerTests: XCTestCase {
  @discardableResult
  private func check(
    _ definitions: String, config: String = "INIT Init\nNEXT Next", status: Int32 = 0,
    options: CheckOptions = CheckOptions(), tool: Bool = false, variables: String = "x",
    file: StaticString = #filePath, line: UInt = #line
  ) -> String {
    let source = """
      ---- MODULE M ----
      EXTENDS Naturals, Sequences, FiniteSets, TLC
      VARIABLE \(variables)
      \(definitions)
      ====
      """
    func run(_ workers: Int) -> (Int32, String) {
      var output = ""
      let reporter = Reporter { output += $0 }
      reporter.isToolMode = tool
      var options = options
      options.workers = workers
      let result = ModelChecker.run(
        module: "M", config: config, options: options, reporter: reporter
      ) { $0 == "M" ? source : nil }
      return (result, output)
    }
    func normalized(_ text: String) -> String {
      text.replacingOccurrences(
        of: #"\(?\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}\)?"#, with: "(time)",
        options: .regularExpression
      ).replacingOccurrences(
        of: #"in \d+ms at"#, with: "in (time) at",
        options: .regularExpression
      ).replacingOccurrences(
        of: #"__DebuggerExpr__\d+"#, with: "__DebuggerExpr__(time)",
        options: .regularExpression)
    }
    let baseline = run(1)
    for workers in [2, 4] {
      let parallel = run(workers)
      XCTAssertEqual(
        parallel.0, baseline.0, "workers \(workers): \(definitions)\n\(parallel.1)",
        file: file, line: line)
      XCTAssertEqual(
        normalized(parallel.1), normalized(baseline.1), "workers \(workers): \(definitions)",
        file: file, line: line)
    }
    XCTAssertEqual(baseline.0, status, "\(definitions)\n\(baseline.1)", file: file, line: line)
    return baseline.1
  }

  private func assertSummary(
    _ output: String, generated: Int, distinct: Int, depth: Int,
    file: StaticString = #filePath, line: UInt = #line
  ) {
    let summary = """
      \(generated) states generated, \(distinct) distinct states found, 0 states left on queue.
      The depth of the complete state graph search is \(depth).
      """
    XCTAssertTrue(output.contains(summary), output, file: file, line: line)
  }

  func testContinueRecordsInvariantViolation() {
    var options = CheckOptions()
    options.continuesAfterViolation = true
    let output = check(
      #"""
      Init == x = 0
      Next == x' = IF x < 2 THEN x + 1 ELSE x
      Inv == x = 0
      """#, config: "INIT Init\nNEXT Next\nINVARIANT Inv", status: 12, options: options)
    XCTAssertTrue(output.contains("Invariant Inv is violated."), output)
    XCTAssertFalse(output.contains("No error has been found"), output)
  }

  func testAliasReplacesStatesAndReadsTLCGetLevel() {
    let output = check(
      #"""
      Init == x = 0
      Next == x' = x + 1
      Inv == x < 2
      A == [n |-> x, l |-> TLCGet("level")]
      """#, config: "INIT Init\nNEXT Next\nINVARIANT Inv\nALIAS A", status: 12)
    XCTAssertTrue(
      output.contains(
        """
        State 1: <Initial predicate>
        /\\ n = 0
        /\\ l = 1
        """), output)
    XCTAssertTrue(output.contains("State 3: <Next "), output)
    XCTAssertTrue(output.contains("/\\ n = 2\n/\\ l = 3"), output)
  }

  func testConstantAliasFallsBackWithAliasError() {
    let output = check(
      #"""
      Init == x = 0
      Next == x' = x + 1
      Inv == x < 2
      A == [constant |-> 1]
      """#, config: "INIT Init\nNEXT Next\nINVARIANT Inv\nALIAS A", status: 12)
    XCTAssertTrue(output.contains("_ALIASEvalError"), output)
    XCTAssertTrue(output.contains("cannot be a constant"), output)
  }

  func testDiffTraceOnlyPrintsChangedAliasFields() {
    var options = CheckOptions()
    options.diffTrace = true
    let output = check(
      #"""
      Init == x = 0
      Next == x' = x + 1
      Inv == x < 2
      A == [same |-> 1, now |-> x]
      """#, config: "INIT Init\nNEXT Next\nINVARIANT Inv\nALIAS A", status: 12,
      options: options)
    XCTAssertTrue(output.contains("/\\ same = 1\n/\\ now = 0"), output)
    XCTAssertFalse(output.contains("/\\ same = 1\n/\\ now = 1"), output)
  }

  func testBranchingCycleCountsEveryEdgeButExpandsEachStateOnce() {
    let output = check(
      #"""
      Init == x = 0
      Next == x' \in {(x + 1) % 4, (x + 2) % 4}
      """#)
    XCTAssertTrue(output.contains("1 distinct state generated at"))
    XCTAssertTrue(output.contains("calculated (optimistic):  val = 1.1E-18"))
    assertSummary(output, generated: 9, distinct: 4, depth: 3)
  }

  func testDuplicateInitialStatesShareOneQueueEntry() {
    let output = check(
      #"""
      Init == x = 1 \/ x = 1
      Next == UNCHANGED x
      """#)
    XCTAssertTrue(output.contains("2 states generated, with 1 of them distinct at"), output)
    assertSummary(output, generated: 3, distinct: 1, depth: 1)
  }

  func testConstraintsExcludeSuccessorsWithoutCreatingDeadlock() {
    for (keyword, predicate) in [("CONSTRAINT", "x < 3"), ("ACTION_CONSTRAINT", "x' < 3")] {
      let output = check(
        """
        Init == x = 0
        Next == x' = IF x < 4 THEN x + 1 ELSE x
        Limit == \(predicate)
        """, config: "INIT Init\nNEXT Next\n\(keyword) Limit")
      assertSummary(output, generated: 4, distinct: 3, depth: 3)
    }
  }

  func testDeadlockCountsQueuedSuccessorDepthWithoutExpandingIt() {
    let output = check(
      #"""
      Init == x \in {1, 2}
      Next == x = 1 /\ x' = 3
      """#, status: 11)
    XCTAssertTrue(output.contains("Error: Deadlock reached."), output)
    XCTAssertTrue(output.contains("State 1: <Initial predicate>\nx = 2"), output)
    XCTAssertTrue(
      output.contains(
        """
        3 states generated, 3 distinct states found, 1 states left on queue.
        The depth of the complete state graph search is 2.
        """), output)
  }

  func testFirstInvariantViolationWinsOverLaterSuccessorEvaluationError() {
    let output = check(
      #"""
      Init == x = 1
      Next == x' \in {2, 3} /\ (x' = 2 \/ 1 \div 0 = 0)
      Inv == x /= 2
      """#, config: "INIT Init\nNEXT Next\nINVARIANT Inv", status: 12)
    XCTAssertTrue(output.contains("Invariant Inv is violated."), output)
    XCTAssertFalse(output.contains("\\div"), output)
    XCTAssertTrue(output.contains("State 2: <Next "), output)
    assertSummary(output, generated: 2, distinct: 2, depth: 2)
  }

  func testTemporalEvaluationErrorPropagatesWithoutCrashing() {
    let output = check(
      #"""
      Init == x = 0
      Next == x' = x + 1
      Prop == []<>(1 \div 0 = 0)
      """#, config: "INIT Init\nNEXT Next\nPROPERTY Prop", status: 255)
    XCTAssertTrue(output.contains("The second argument of \\div is 0."), output)
  }

  func testNonUTF8SourceDecodesLossily() {
    let prefix = Array("---- MODULE M ----\nEXTENDS Integers\nVARIABLE x\n\\* ".utf8)
    let suffix = Array("\nInit == x = 0\nNext == x' = x\n====\n".utf8)
    let source = String(decoding: prefix + [0xFF] + suffix, as: UTF8.self)
    let reporter = Reporter { _ in }
    let result = ModelChecker.run(
      module: "M", config: "INIT Init\nNEXT Next", options: CheckOptions(), reporter: reporter
    ) { $0 == "M" ? source : nil }
    XCTAssertEqual(result, 0)
  }

  func testConstraintExcludedSuccessorDoesNotInflateDepth() {
    let output = check(
      #"""
      Init == x = 0
      Next == x' = x + 1
      Limit == x < 2
      """#, config: "INIT Init\nNEXT Next\nCONSTRAINT Limit")
    assertSummary(output, generated: 3, distinct: 2, depth: 2)
  }

  func testAllInitialStatesExcluded() {
    let output = check(
      #"""
      Init == x \in {5, 6}
      Next == x' = x
      Limit == x < 2
      """#, config: "INIT Init\nNEXT Next\nCONSTRAINT Limit")
    XCTAssertTrue(output.contains("2 states generated, with 0 of them distinct at"))
    assertSummary(output, generated: 2, distinct: 0, depth: 1)
  }

  func testExcludedSuccessorStillCheckedByInvariant() {
    let output = check(
      """
      Init == x = 0
      Next == x' = 1
      Limit == x < 1
      Inv == x < 1
      """, config: "INIT Init\nNEXT Next\nCONSTRAINT Limit\nINVARIANT Inv", status: 12)
    XCTAssertTrue(output.contains("Invariant Inv is violated."))
    XCTAssertTrue(
      output.contains("2 states generated, 1 distinct states found, 0 states left on queue."))
    XCTAssertTrue(output.contains("State 2: <Next "))
  }

  func testShortestTraceAcrossInitialStates() {
    let output = check(
      #"""
      Init == x \in {0, 8}
      Next == x' = x + 1
      Inv == x < 9
      """#, config: "INIT Init\nNEXT Next\nINVARIANT Inv", status: 12)
    XCTAssertTrue(
      output.contains(
        """
        State 1: <Initial predicate>
        x = 8

        State 2: <Next line 5, col 9 to line 5, col 18 of module M>
        x = 9
        """), output)
    XCTAssertTrue(output.contains("4 states generated, 4 distinct states found,"))
    XCTAssertTrue(output.contains("The depth of the complete state graph search is 2."))
  }

  func testShorterNamedActionWinsOverEarlierLongPath() {
    let output = check(
      #"""
      Init == x = 0
      Long == x < 4 /\ x' = x + 1
      Short == x = 0 /\ x' = 4
      Next == Long \/ Short
      Inv == x < 4
      """#, config: "INIT Init\nNEXT Next\nINVARIANT Inv", status: 12, tool: true)
    XCTAssertTrue(
      output.contains(
        """
        @!@!@STARTMSG 2110:1 @!@!@
        Invariant Inv is violated.
        @!@!@ENDMSG 2110 @!@!@
        @!@!@STARTMSG 2121:1 @!@!@
        The behavior up to this point is:
        @!@!@ENDMSG 2121 @!@!@
        @!@!@STARTMSG 2217:4 @!@!@
        1: <Initial predicate>
        x = 0

        @!@!@ENDMSG 2217 @!@!@
        @!@!@STARTMSG 2217:4 @!@!@
        2: <Short line 6, col 10 to line 6, col 24 of module M>
        x = 4

        @!@!@ENDMSG 2217 @!@!@
        """), output)
    XCTAssertFalse(output.contains("<Long "))
  }

  func testInitialInvariantViolationStopsBeforeExpansion() {
    let output = check(
      """
      Init == x = 0
      Next == x' = x
      Inv == x > 0
      """, config: "INIT Init\nNEXT Next\nINVARIANT Inv", status: 12)
    XCTAssertTrue(output.contains("Invariant Inv is violated by the initial state:\nx = 0"))
    XCTAssertFalse(output.contains("Finished computing initial states"))
    XCTAssertFalse(output.contains("State 1:"))
  }

  func testContinuedSearchReportsMultipleViolations() {
    var options = CheckOptions()
    options.continuesAfterViolation = true
    let output = check(
      """
      Init == x = 0
      Next == x' = (x + 1) % 3
      Inv == x = 0
      """, config: "INIT Init\nNEXT Next\nINVARIANT Inv", status: 12, options: options)
    XCTAssertEqual(output.components(separatedBy: "Invariant Inv is violated.").count - 1, 2)
    assertSummary(output, generated: 4, distinct: 3, depth: 3)
  }

  func testDeadlockTraceAndConfigurationOverride() {
    let model = #"""
      Init == x = 0
      Next == x < 2 /\ x' = x + 1
      """#
    let output = check(model, status: 11)
    XCTAssertTrue(output.contains("Error: Deadlock reached."))
    XCTAssertTrue(output.contains("State 3: <Next "))
    XCTAssertTrue(output.contains("\nx = 2\n"))
    assertSummary(output, generated: 3, distinct: 3, depth: 3)
    check(model, config: "INIT Init\nNEXT Next\nCHECK_DEADLOCK FALSE")
    var options = CheckOptions()
    options.checksDeadlock = false
    check(model, options: options)
    check(model, config: "INIT Init\nNEXT Next\nCHECK_DEADLOCK TRUE", options: options)
  }

  func testIncompleteSuccessorIncludesMissingVariablesAndPartialState() {
    let output = check(
      #"""
      VARIABLES y, z
      Init == x = 0 /\ y = 1 /\ z = 2
      Next == x' = 1
      """#, status: 75)
    XCTAssertTrue(output.contains("The following variables are not defined: y, z."), output)
    XCTAssertTrue(output.contains("/\\ x = 1\n/\\ y = null\n/\\ z = null"), output)
  }

  func testActionPropertyCheckedOnTransitionBackToVisitedState() {
    let output = check(
      #"""
      Init == x = 0
      Next == x' = (x + 1) % 2
      Increasing == [][x' > x]_x
      """#, config: "INIT Init\nNEXT Next\nPROPERTY Increasing", status: 13)
    XCTAssertTrue(output.contains("Action property Increasing is violated."), output)
    XCTAssertTrue(output.contains("State 3: <Next "))
  }

  func testAssumptionsPrecedeSearchAndPostconditionsFollowIt() {
    let model = "Init == x = 0\nNext == x' = x"
    let before = check("ASSUME FALSE\n" + model, status: 10)
    XCTAssertFalse(before.contains("Computing initial states"))
    let after = check(
      model + "\nDone == x = 0", config: "INIT Init\nNEXT Next\nPOSTCONDITION Done", status: 10)
    XCTAssertTrue(after.contains("Evaluating postcondition Done at "), after)
    XCTAssertFalse(after.contains("Model checking completed"))
    assertSummary(after, generated: 2, distinct: 1, depth: 1)
  }

  func testSpecificationAndConfiguredConstant() {
    let output = check(
      #"""
      CONSTANT N
      Init == x = 0
      Next == x' = (x + 1) % N
      Spec == Init /\ [][Next]_x
      TypeOK == x \in 0..(N - 1)
      """#, config: "SPECIFICATION Spec\nCONSTANT N = 3\nINVARIANT TypeOK")
    assertSummary(output, generated: 4, distinct: 3, depth: 3)
  }

  func testInitialPropertyViolationIsNotAnInvariantViolation() {
    let output = check(
      """
      Init == x = 1
      Next == x' = x
      Zero == x = 0
      """, config: "INIT Init\nNEXT Next\nPROPERTY Zero", status: 13)
    XCTAssertTrue(output.contains("Property Zero is violated by the initial state:\nx = 1"), output)
    XCTAssertFalse(output.contains("State 1:"))
  }

  func testUnchangedTupleAndExistentialActionEnumeration() {
    let output = check(
      #"""
      VARIABLES y, z
      Init == x = 0 /\ y = 5 /\ z = TRUE
      Next == \E i \in 1..2 : x' = (x + i) % 3 /\ UNCHANGED <<y, z>>
      Safe == y = 5 /\ z
      """#, config: "INIT Init\nNEXT Next\nINVARIANT Safe")
    assertSummary(output, generated: 7, distinct: 3, depth: 2)
  }

  func testModelValuesAndSetsIgnoreEnumerationOrder() {
    let output = check(
      #"""
      CONSTANTS A, B
      Init == x = {A, B}
      Next == x' = {B, A}
      Pair == Cardinality(x) = 2
      """#, config: "INIT Init\nNEXT Next\nCONSTANTS A = A B = B\nINVARIANT Pair")
    assertSummary(output, generated: 2, distinct: 1, depth: 1)
  }

  func testFailedInvariantEvaluationIsNotAFalseInvariant() {
    let output = check(
      #"""
      Init == x = 0
      Next == x' = 1
      Safe == x = 0 \/ <<1>>[x + 1] = 1
      """#, config: "INIT Init\nNEXT Next\nINVARIANT Safe", status: 76)
    XCTAssertTrue(output.contains("Evaluating invariant Safe failed."), output)
    XCTAssertTrue(output.contains("State 2: <Next "))
    XCTAssertFalse(output.contains("Invariant Safe is violated."))
  }

  func testFiniteExpressionsInStatePredicates() {
    for expression in [
      #"Cardinality(SUBSET {1, 2, 3}) = 8"#,
      #"UNION {{1, 2}, {2, 3}} = 1..3"#,
      #"{i * i : i \in 1..3} = {9, 4, 1}"#,
      #"{i \in 1..5 : i % 2 = 0} = {2, 4}"#,
      #"\A i \in 1..3 : \E j \in 2..4 : j = i + 1"#,
      #"(CHOOSE i \in 1..3 : i > 2) = 3"#,
      #"LET F(i) == i + 1 IN F(x) = 3"#,
      #"Head(Tail(Append(<<1>>, x))) = 2"#,
      #"SubSeq(<<1, 2, 3>>, 2, 3) = <<2, 3>>"#,
      #"[a |-> 1, b |-> x] \in [a : {1}, b : {2}]"#,
      #"[<<1, 2>> EXCEPT ![2] = @ + 1] = <<1, 3>>"#,
      #"IF x = 2 THEN TRUE ELSE (1 \div 0) = 0"#,
      #"TRUE \/ <<>>[1] = 1"#,
    ] {
      check(
        "Init == x = 2\nNext == x' = x\nInv == \(expression)",
        config: "INIT Init\nNEXT Next\nINVARIANT Inv")
    }
  }

  func testEvaluationFailureReportsNestedSourceLocations() {
    let output = check(
      """
      Bad(i) == <<1>>[i]
      Init == x = 2
      Next == x' = Bad(x)
      """, status: 75)
    XCTAssertTrue(output.contains("State 1: <Initial predicate>\nx = 2"))
    XCTAssertTrue(output.contains("expressions at the following positions:"))
    XCTAssertTrue(output.contains("line 4"), output)
    XCTAssertTrue(output.contains("line 6"), output)
    assertSummary(output, generated: 1, distinct: 1, depth: 1)
  }

  func testExitStatusesByEvaluationPhase() {
    let cases: [(String, Int32)] = [
      ("Init == x = = 0\nNext == x' = x", 150),
      ("Init == x = unknown\nNext == x' = x", 150),
      ("CONSTANT C\nInit == x = 0\nNext == x' = x", 151),
      ("VARIABLE y\nInit == x = 0\nNext == x' = x", 255),
      ("Init == x = 1 \\div 0\nNext == x' = x", 75),
      ("Init == x = 0 /\\ Assert(FALSE, \"init\")\nNext == x' = x", 75),
      ("Init == x = 0\nNext == x' = 1 \\div 0", 255),
      ("Init == x = 0\nNext == x' = Len(1)", 255),
      ("Init == x = 0\nNext == Assert(x < 0, \"next\") /\\ x' = x", 14),
    ]
    for (model, status) in cases { check(model, status: status) }
  }

  func testTLCExitStatusCategories() {
    let categories: [(Int32, [Int])] = [
      (0, [0]),
      (
        10,
        [
          Code.assumptionFalse, Code.assumptionEvaluationError, Code.postconditionFalse,
          Code.postconditionEvaluationError, Code.possibleUnwitnessed,
        ]
      ),
      (11, [Code.deadlockReached]),
      (12, [Code.invariantViolatedInitial, Code.invariantViolatedBehavior]),
      (
        13,
        [
          Code.actionPropertyViolatedBehavior, Code.actionPropertyEvaluationFailed,
          Code.temporalPropertyViolated, Code.propertyViolatedInitial,
        ]
      ),
      (14, [Code.valueAssertFailed]),
      (
        75,
        [
          Code.stateNotCompletelySpecifiedNext, Code.statesAndNoNextAction,
          Code.nestedExpression, Code.fingerprintException,
        ]
      ),
      (76, [Code.invariantEvaluationFailed, Code.invariantViolatedLevel]),
      (77, [Code.liveFormulaTautology]),
      (150, [Code.parsingFailed, Code.parsingFailed2]),
      (151, [2222, 2245, 2272, 2274, 2280, 2281, 2288, 5001, 5007]),
      (255, [Code.general, Code.systemStackOverflow, -1]),
    ]
    for (status, codes) in categories {
      for code in codes { XCTAssertEqual(ExitStatus.get(for: code), status, "TLC message \(code)") }
    }
  }

  func testNonBooleanInvariantDefinitionReportsValueAndEvaluationFailure() {
    let output = check(
      """
      Init == x = 1
      Next == UNCHANGED x
      Inv == 1
      """, config: "INIT Init\nNEXT Next\nINVARIANT Inv", status: 75)
    XCTAssertTrue(
      output.contains("TLC expected a boolean value, but did not find one. 1"), output)
  }

  func testConstantInitialPredicateIsRejected() {
    let output = check(
      """
      D == 3
      Init == D
      Next == x' = x
      """, status: 151)
    XCTAssertTrue(
      output.contains("The initial predicate Init cannot be a constant."), output)
  }

  func testPrimedInvariantIncludesLevelBugNote() {
    let output = check(
      """
      Init == x = 0
      Next == x' = x
      Inv == x' = x
      """, config: "INIT Init\nNEXT Next\nINVARIANT Inv", status: 76)
    XCTAssertTrue(
      output.contains(
        "The invariant Inv is not a state predicate (one with no primes or temporal operators)."),
      output)
    XCTAssertTrue(
      output.contains("Note that a bug can cause TLC to incorrectly report this error."), output)
    XCTAssertTrue(
      output.contains(
        "please check if this bug described in LevelNode.java starting at line 590ff affects you."),
      output)
  }

  func testConstantBooleanInvariantDefinitionIsStillChecked() {
    let output = check(
      """
      Init == x = 1
      Next == UNCHANGED x
      Inv == TRUE
      """, config: "INIT Init\nNEXT Next\nINVARIANT Inv")
    XCTAssertTrue(output.contains("distinct states found"), output)
    XCTAssertTrue(output.contains("constant-level formula"), output)
    XCTAssertFalse(output.contains("is violated"), output)
  }

  func testConstantFalseInvariantDefinitionIsRejected() {
    let output = check(
      """
      Init == x = 1
      Next == UNCHANGED x
      Inv == FALSE
      """, config: "INIT Init\nNEXT Next\nINVARIANT Inv", status: 151)
    XCTAssertTrue(output.contains("The invariant of Inv is equal to FALSE"), output)
  }

  func testDuplicateSetMembersInNextStateCountOnce() {
    let output = check(
      """
      Init == x = 0
      Next == x' \\in {0, 0}
      """, config: "INIT Init\nNEXT Next")
    assertSummary(output, generated: 2, distinct: 1, depth: 1)
  }

  func testNonBooleanConjunctReportsExpectedExpression() {
    let output = check(
      """
      Init == x = 0 /\\ 3
      Next == x' = x
      """, status: 75, tool: true)
    XCTAssertTrue(
      output.contains("In computing initial states, TLC expected a boolean expression,\nbut instead found 3.\n3"),
      output)
  }

  func testNonBooleanAssumptionIsNamedByOrdinal() {
    let output = check(
      """
      ASSUME 1
      Init == x = 0
      Next == x' = x
      """, status: 10, tool: true)
    XCTAssertTrue(output.contains("Evaluating assumption 1 failed."), output)
  }

  func testPostconditionReadsTLCGetStats() {
    let output = check(
      """
      Init == x = 0
      Next == x' = x
      Post == TLCGet("stats").distinct = 99
      """, config: "INIT Init\nNEXT Next\nPOSTCONDITION Post", status: 10, tool: true)
    XCTAssertTrue(output.contains("Postcondition Post at line 6,"), output)
    XCTAssertTrue(output.contains("is false."), output)
  }

  func testRuntimeInvariantFromCommandLineChecksSyntheticExpression() {
    var options = CheckOptions()
    options.runtimeInvariants = ["x < 1"]
    let output = check(
      """
      Init == x = 0
      Next == x' = (x + 1) % 3
      """, status: 12, options: options)
    XCTAssertTrue(output.contains("Invariant __DebuggerExpr__"), output)
    XCTAssertTrue(output.contains("is violated."), output)
  }

  func testRuntimeInvariantLevelUsesCurrentTLCLevel() {
    var options = CheckOptions()
    options.runtimeInvariants = [
      "LET _T == INSTANCE TLC _N == INSTANCE Naturals IN _N!<(_T!TLCGet(\"level\"), 2)"
    ]
    let output = check(
      """
      Init == x = 0
      Next == x' = (x + 1) % 3
      """, status: 12, options: options)
    XCTAssertTrue(output.contains("Invariant __DebuggerExpr__"), output)
    assertSummary(output, generated: 2, distinct: 2, depth: 2)
  }

  func testRuntimeInvariantParseFailureStopsWithParsingStatus() {
    var options = CheckOptions()
    options.runtimeInvariants = ["nope = 1"]
    let output = check(
      """
      Init == x = 0
      Next == x' = x
      """, status: 150, options: options)
    XCTAssertTrue(output.contains("Semantic error while parsing breakpoint expression"), output)
  }

  func testUnchangedOnAssignedVariableStillWarnsInSolver() {
    let output = check(
      """
      Init == x = 0
      Next == x' = 1 /\\ UNCHANGED x
      """, status: 11)
    XCTAssertTrue(
      output.contains("The variable x was changed while it is specified as UNCHANGED at"), output)
  }

  func testTLCLevelStaysZeroDuringInitialStateEvaluation() {
    let output = check(
      """
      Init == x = 0 \\/ PrintT(TLCGet("level"))
      Next == UNCHANGED x
      """, status: 255)
    XCTAssertTrue(output.contains("\n0\n"), output)
    XCTAssertFalse(output.contains("\n1\n"), output)
  }

  func testSymmetryWarningRequiresActualLivenessProperty() {
    let output = check(
      """
      Init == x = 0
      Next == UNCHANGED x
      Prop == x = 0
      Sym == {<<>>}
      """, config: "INIT Init\nNEXT Next\nPROPERTY Prop\nSYMMETRY Sym")
    XCTAssertFalse(output.contains("Declaring symmetry during liveness"), output)
  }

  func testSubscriptWarningsSortByVariableName() {
    let output = check(
      """
      VARIABLES b, a
      Spec == b = 1 /\\ a = 0 /\\ [][UNCHANGED <<a, b>>]_<<>>
      """, config: "SPECIFICATION Spec", status: 255)
    guard let a = output.range(of: "state variable a"),
      let b = output.range(of: "state variable b")
    else { return XCTFail(output) }
    XCTAssertLessThan(a.lowerBound, b.lowerBound, output)
  }

  func testRecordEqualityWithTupleReportsRecordComparison() {
    let output = check(
      """
      Init == x = IF ([a |-> 1] = <<1>>) THEN 0 ELSE 1
      Next == UNCHANGED x
      """, status: 75)
    XCTAssertTrue(output.contains("Attempted to check equality of record:"), output)
  }

  func testMixedSetEqualityWithModelValueIsFalseWithoutSorting() {
    let output = check(
      """
      CONSTANT mv
      Init == x = IF ({1, "a"} = mv) THEN 0 ELSE 1
      Next == UNCHANGED x
      """, config: "CONSTANT mv = mv\nINIT Init\nNEXT Next")
    assertSummary(output, generated: 2, distinct: 1, depth: 1)
  }

  func testFunctionSetMembershipNormalizesSetMemberBeforeChecking() {
    let output = check(
      """
      Init == x = IF ({1, "a"} \\in ([{1} -> {2}])) THEN 0 ELSE 1
      Next == UNCHANGED x
      """, status: 75)
    XCTAssertTrue(output.contains("Attempted to compare string \"a\" with non-string:"), output)
  }

  func testLazyValueReevaluatesArgumentReadingVariableInAnotherState() throws {
    let variable = Symbol("x", .variable, at: .unknown)
    variable.index = 0
    let expression = Expression(.apply, [], at: .unknown)
    expression.symbol = variable
    let lazy = LazyValue(expression, nil)
    let evaluator = Evaluator()
    let first = State(count: 1)
    first.assign(.integer(1), to: variable)
    let second = State(count: 1)
    second.assign(.integer(2), to: variable)

    let firstValue = try lazy.evaluate(evaluator, first, nil, [])
    guard case .integer(let firstInteger) = firstValue else {
      return XCTFail("expected an integer")
    }
    XCTAssertEqual(firstInteger, 1)
    let secondValue = try lazy.evaluate(evaluator, second, nil, [])
    guard case .integer(let secondInteger) = secondValue else {
      return XCTFail("expected an integer")
    }
    XCTAssertEqual(secondInteger, 2)
  }

  func testLazyLetReadingTLCGetIsNotCachedAfterRegisterChange() {
    let output = check(
      #"""
      ASSUME
        /\ TLCSet(1, 1)
        /\ LET v == TLCGet(1)
           IN /\ v = 1
              /\ TLCSet(1, 2)
              /\ v = 2
      Init == x = 0
      Next == UNCHANGED x
      """#)
    assertSummary(output, generated: 2, distinct: 1, depth: 1)
  }

  func testLazyLetUsingRandomElementIsNotCached() {
    var options = CheckOptions()
    options.seed = 3
    let output = check(
      #"""
      ASSUME
        LET v == RandomElement({1, 2, 3, 4, 5})
        IN /\ v = 4
           /\ v = 1
      Init == x = 0
      Next == UNCHANGED x
      """#, options: options)
    assertSummary(output, generated: 2, distinct: 1, depth: 1)
  }

  func testLongChainBuildsNoTraceFieldsWithoutReaders() throws {
    let source = """
      ---- MODULE LongChain ----
      EXTENDS Naturals
      VARIABLE x
      Init == x = 0
      Next == x' = IF x < 20000 THEN x + 1 ELSE x
      Inv == x <= 20000
      ====
      """
    let loader = ModuleLoader { name in
      name == "LongChain" ? source : StandardModules.read(name)
    }
    let specification = try Specification(
      module: try loader.load("LongChain"),
      config: try Config.parse("INIT Init\nNEXT Next\nINVARIANT Inv"))
    var output = ""
    let reporter = Reporter { output += $0 }
    let session = CheckSession(reporter: reporter)
    let code = CheckSession.$current.withValue(session) {
      Checker(specification, CheckOptions(), reporter).run()
    }
    XCTAssertEqual(code, 0, output)
    XCTAssertTrue(output.contains("20001 distinct states found"), output)
    XCTAssertEqual(session.traceBuilds, 0)
  }

  func testHugeProductCardinalityReportsOverflowInsteadOfRecursing() {
    let output = check(
      """
      Init == x = IF Cardinality((1..65536) \\X (1..65536)) = 0 THEN 0 ELSE 1
      Next == UNCHANGED x
      """, status: 75)
    XCTAssertTrue(
      output.contains("Overflow when computing the number of elements in (1..65536 \\X 1..65536)"),
      output)
  }

  func testIsFiniteSetErrorUsesTlcMethodSignature() {
    let output = check(
      """
      Init == x = IF IsFiniteSet(Nat \\cap Nat) THEN 0 ELSE 1
      Next == UNCHANGED x
      """, status: 75)
    XCTAssertTrue(
      output.contains("public static tlc2.value.IBoolValue tlc2.module.FiniteSets.IsFiniteSet"),
      output)
  }

  func testIoUtilsSerializeNdJsonWritesAndReadsBack() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let previous = FileManager.default.currentDirectoryPath
    FileManager.default.changeCurrentDirectoryPath(directory.path)
    defer {
      FileManager.default.changeCurrentDirectoryPath(previous)
      try? FileManager.default.removeItem(at: directory)
    }
    let source = """
      ---- MODULE M ----
      EXTENDS Naturals, TLC, Json, IOUtils
      VARIABLE x
      Init == x = IF Serialize(<<1>>, "out.ndjson", [format |-> "NDJSON", charset |-> "UTF-8", openOptions |-> <<"WRITE", "CREATE", "TRUNCATE_EXISTING">>]) THEN 0 ELSE 1
      Next == UNCHANGED x
      ====
      """
    let included = """
      ---- MODULE IOUtils ----
      Serialize(value, path, options) == <<"fallback">>
      ====
      """
    var output = ""
    let reporter = Reporter { output += $0 }
    let result = ModelChecker.run(module: "M", config: "INIT Init\nNEXT Next", options: CheckOptions(), reporter: reporter) {
      $0 == "M" ? source : $0 == "IOUtils" ? included : nil
    }
    XCTAssertEqual(result, 0, output)
    XCTAssertEqual(try String(contentsOf: directory.appendingPathComponent("out.ndjson"), encoding: .utf8), "1\n")
  }
  func testLivenessLeadsToAlwaysReportsViolationWithAndWithoutFairness() {
    for fairness in ["", " /\\ WF_x(Next)"] {
      let output = check(
        """
        Init == x = 0
        Next == x < 2 /\\ x' = x + 1
        Spec == Init /\\ [][Next]_x\(fairness)
        Prop == (x = 0) ~> [](x = 1)
        """,
        config: "SPECIFICATION Spec\nPROPERTY Prop\nCHECK_DEADLOCK FALSE", status: 13)
      XCTAssertTrue(output.contains("Temporal property Prop was violated."), output)
    }
  }

  func testLivenessActionUnderViewFindsViolation() {
    let output = check(
      """
      Next == x' = (x + 1) % 2
      Spec == x = 0 /\\ [][Next]_x /\\ WF_x(Next)
      Prop == <>[](LET a == x' # 0 IN a)
      MutationView == 0
      """,
      config: "SPECIFICATION Spec\nPROPERTY Prop\nCHECK_DEADLOCK FALSE\nVIEW MutationView",
      status: 13)
    XCTAssertTrue(output.contains("Temporal property Prop was violated."), output)
  }

  func testLivenessFollowsStepFromViewMergedStateToLaterState() {
    let output = check(
      """
      vars == <<x, y>>
      Init == x = 0 /\\ y = 0
      Next ==
        \\/ x = 0 /\\ x' = 1 /\\ y' = 0
        \\/ x = 0 /\\ x' = 2 /\\ y' = 1
        \\/ x = 0 /\\ x' = 4 /\\ y' = 0
        \\/ x = 2 /\\ x' = 1 /\\ y' = y
        \\/ x = 1 /\\ y = 0 /\\ x' = 5 /\\ y' = y
        \\/ x = 1 /\\ y = 1 /\\ x' = 3 /\\ y' = y
        \\/ x = 4 /\\ x' = 3 /\\ y' = y
      Spec == Init /\\ [][Next]_vars /\\ WF_vars(Next)
      Prop == (x = 2) ~> (x = 5)
      View == x
      """,
      config: "SPECIFICATION Spec\nPROPERTY Prop\nVIEW View\nCHECK_DEADLOCK FALSE",
      status: 13, variables: "x, y")
    XCTAssertTrue(output.contains("Temporal property Prop was violated."), output)
  }

  func testLivenessLateExpansionWithMultipleActionSuccessors() {
    let output = check(
      """
      Init == x = 0
      Next == x' \\in {0, 1, 2}
      Spec == Init /\\ [][Next]_x /\\ WF_x(Next)
      Prop == (x = 0) ~> [](x = 1)
      """,
      config: "SPECIFICATION Spec\nPROPERTY Prop\nCHECK_DEADLOCK FALSE", status: 13)
    XCTAssertTrue(output.contains("Temporal property Prop was violated."), output)
  }

  func testLivenessChainLongerThan256States() throws {
    let output = check(
      """
      Init == x = 0
      Next == IF x < 300 THEN x' = x + 1 ELSE x' = 0
      Spec == Init /\\ [][Next]_x /\\ WF_x(Next)
      Fair == []<>(x = 0)
      """,
      config: "SPECIFICATION Spec\nPROPERTY Fair\nCHECK_DEADLOCK FALSE", status: 0)
    XCTAssertTrue(output.contains("No error has been found"), output)
  }

  func testLivenessEvaluationErrorIsReported() throws {
    check(
      """
      Init == x = 0
      Next == x' = 1
      Prop == []<>(1 \\div 0 = 1)
      """,
      config: "INIT Init\nNEXT Next\nPROPERTY Prop", status: 255)
  }

  func testAngleActionIsFalseOnStutteringStep() {
    let output = check(
      """
      Init == x = 0
      Next == x < 2 /\\ x' = x + 1
      Spec == Init /\\ [][Next]_x /\\ WF_x(Next)
      Prop == []<> <<TRUE>>_x
      """,
      config: "SPECIFICATION Spec\nPROPERTY Prop\nCHECK_DEADLOCK FALSE", status: 13)
    XCTAssertTrue(output.contains("Temporal property Prop was violated."), output)
    XCTAssertTrue(output.contains("Stuttering"), output)
  }

  func testAngleActionSubscriptErrorPropagates() {
    check(
      """
      Init == x = 0
      Next == x < 2 /\\ x' = x + 1
      Spec == Init /\\ [][Next]_x /\\ WF_x(Next)
      Prop == []<> <<TRUE>>_(x + "a")
      """,
      config: "SPECIFICATION Spec\nPROPERTY Prop\nCHECK_DEADLOCK FALSE", status: 255)
  }

  func testDeadlockSuppressesEventualLivenessReport() {
    let output = check(
      """
      Init == x = 0
      Spec == Init /\\ [][FALSE]_x
      Prop == []<>(x = 99)
      """,
      config: "SPECIFICATION Spec\nPROPERTY Prop", status: 11)
    XCTAssertTrue(output.contains("Deadlock reached."), output)
    XCTAssertFalse(output.contains("Temporal property"), output)
  }

  func testTemporalViolationAfterDeadlockIsStillReported() {
    let output = check(
      """
      Init == x = 0
      Next == x < 2 /\\ x' = x + 1
      Spec == Init /\\ [][Next]_x
      Prop == [](x = 1 => [](x = 1))
      """,
      config: "SPECIFICATION Spec\nPROPERTY Prop", status: 11)
    XCTAssertTrue(output.contains("Deadlock reached."), output)
    XCTAssertTrue(output.contains("Temporal property Prop was violated."), output)
  }

  func testMixedSetConstantErrorIsNotCached() throws {
    check(
      """
      C == {1, "a"}
      C2 == C
      Init == x = 0
      Next == x' = x
      Inv == C2 /= {}
      """,
      config: "INIT Init\nNEXT Next\nINVARIANT Inv", status: 75)
  }

  func testPropertySplitListsImpliedInitsActionsAndTemporals() throws {
    let source = """
      ---- MODULE M ----
      EXTENDS Naturals
      VARIABLE x
      Init == x = 0
      Next == x' = x
      Spec == Init /\\ [][Next]_x
      P == x = 0 /\\ [][Next]_x /\\ []<>(x = 1)
      ====
      """
    let loader = ModuleLoader { name in
      name == "M" ? source : StandardModules.read(name)
    }
    let specification = try Specification(
      module: try loader.load("M"),
      config: try Config.parse("SPECIFICATION Spec\nPROPERTY P"))
    XCTAssertEqual(specification.impliedInitials.count, 1)
    XCTAssertEqual(specification.impliedActions.count, 1)
    XCTAssertEqual(specification.impliedTemporals.count, 1)
  }

  func testParameterizedInstancePropertyStaysTemporal() throws {
    let main = """
      ---- MODULE M ----
      EXTENDS Naturals
      VARIABLE s
      Init == s = 0
      Next == s' = s + 1
      Spec == Init /\\ [][Next]_s
      Test(e) == TRUE
      A == INSTANCE Abstract
      Prop == A!Double(Test, s)
      ====
      """
    let abstract = """
      ---- MODULE Abstract ----
      EXTENDS Naturals
      VARIABLE s
      Property(ns(_), a) == [](ns(a))
      Double(ns(_), a) == Property(ns, a)
      ====
      """
    let loader = ModuleLoader { name in
      name == "M" ? main : name == "Abstract" ? abstract : StandardModules.read(name)
    }
    let specification = try Specification(
      module: try loader.load("M"),
      config: try Config.parse("SPECIFICATION Spec\nPROPERTY Prop\nCHECK_DEADLOCK FALSE"))
    XCTAssertEqual(specification.impliedTemporals.map(\.name), ["Prop"])
    XCTAssertTrue(specification.invariants.isEmpty)
  }

  func testFairnessWarningUsesPropertySymbolOrigin() throws {
    let main = """
      ---- MODULE M ----
      EXTENDS Naturals
      VARIABLE b
      Init == b = FALSE
      Next == b' = TRUE
      Spec == Init /\\ [][Next]_b /\\ WF_b(Next)
      A == INSTANCE Abstract
      Prop == A!Spec
      ====
      """
    let abstract = """
      ---- MODULE Abstract ----
      EXTENDS Naturals
      VARIABLE b
      Init == b = FALSE
      Next == b' = TRUE
      Spec == Init /\\ [][Next]_b /\\ WF_b(Next)
      ====
      """
    var output = ""
    let reporter = Reporter { output += $0 }
    let result = ModelChecker.run(
      module: "M",
      config: "SPECIFICATION Spec\nPROPERTY Prop\nCHECK_DEADLOCK FALSE",
      options: CheckOptions(), reporter: reporter
    ) { name in
      name == "M" ? main : name == "Abstract" ? abstract : StandardModules.read(name)
    }
    XCTAssertEqual(result, 0, output)
    XCTAssertFalse(output.contains("Implied-temporal checking is a tautology."), output)
  }

  func testSemanticFailurePrintsStartingBeforeError() throws {
    let source = """
      ---- MODULE M ----
      EXTENDS Naturals
      VARIABLE x
      Init == x = 0
      Next == x' ~> []x
      ====
      """
    var output = ""
    let reporter = Reporter { output += $0 }
    var options = CheckOptions()
    options.sourcePath = "/tmp/M.tla"
    let result = ModelChecker.run(
      module: "M", config: "INIT Init\nNEXT Next", options: options, reporter: reporter
    ) { $0 == "M" ? source : nil }
    XCTAssertEqual(result, 150, output)
    let starting = try XCTUnwrap(output.range(of: "Starting..."))
    let failed = try XCTUnwrap(output.range(of: "Parsing or semantic analysis failed."))
    XCTAssertLessThan(starting.lowerBound, failed.lowerBound, output)
  }

  func testMissingConfigPrintsBanner() throws {
    let root = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
    var tla: URL?
    for start in [Bundle.main.executableURL, Bundle(for: ModelCheckerTests.self).bundleURL] {
      var directory = start?.deletingLastPathComponent()
      while let current = directory {
        let candidate = current.appendingPathComponent("tla")
        if FileManager.default.isExecutableFile(atPath: candidate.path) {
          tla = candidate
          break
        }
        if current.path == "/" { break }
        directory = current.deletingLastPathComponent()
      }
      if tla != nil { break }
    }
    let executable = try XCTUnwrap(tla, "built tla executable not found")
    let directory = NSTemporaryDirectory() + "/tla-missing-config-\(UUID().uuidString)"
    try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(atPath: directory) }
    let spec = URL(fileURLWithPath: directory).appendingPathComponent("M.tla")
    try "---- MODULE M ----\nVARIABLE x\nInit == x = 0\nNext == x' = x\n====\n".write(
      to: spec, atomically: true, encoding: .utf8)
    let process = Process()
    process.executableURL = executable
    process.arguments = [spec.path]
    process.currentDirectoryURL = URL(fileURLWithPath: directory)
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = pipe
    try process.run()
    let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    process.waitUntilExit()
    XCTAssertEqual(process.terminationStatus, 151, output)
    XCTAssertTrue(output.contains("TLC2 Version"), output)
    XCTAssertTrue(output.contains("Running breadth-first search"), output)
    XCTAssertTrue(output.contains("M.cfg"), output)
  }

  func testRejectsTheoremAsProperty() {
    let source = """
      ---- MODULE M ----
      EXTENDS Naturals
      VARIABLE x
      Init == x = 0
      Next == x' = (x + 1) % 2
      THEOREM T == x \\in {0, 1}
      P == T
      ====
      """
    var output = ""
    let reporter = Reporter { output += $0 }
    let result = ModelChecker.run(
      module: "M", config: "INIT Init\nNEXT Next\nPROPERTY P", options: CheckOptions(),
      reporter: reporter
    ) { $0 == "M" ? source : nil }
    XCTAssertEqual(result, 151, output)
    XCTAssertTrue(output.contains("The operator T, which equals"), output)
    XCTAssertTrue(output.contains("cannot be used as a property"), output)
  }

  func testRejectsTriviallyFalseSpecificationConjunct() {
    let source = """
      ---- MODULE M ----
      EXTENDS Naturals
      VARIABLE x
      Init == x = 0
      Next == x' = (x + 1) % 2
      F(p) == p = 0 /\\ FALSE
      Spec == Init /\\ [][Next]_x /\\ F(x)
      ====
      """
    var output = ""
    let reporter = Reporter { output += $0 }
    let result = ModelChecker.run(
      module: "M", config: "SPECIFICATION Spec", options: CheckOptions(), reporter: reporter
    ) { $0 == "M" ? source : nil }
    XCTAssertEqual(result, 151, output)
    XCTAssertTrue(output.contains("The spec is trivially false because FALSE is false."), output)
  }

  func testConfigCannotNameATheorem() {
    let source = """
      ---- MODULE M ----
      EXTENDS Naturals
      VARIABLE x
      Init == x = 0
      Next == x' = (x + 1) % 2
      THEOREM T == x \\in {0, 1}
      ====
      """
    var output = ""
    let reporter = Reporter { output += $0 }
    let result = ModelChecker.run(
      module: "M", config: "INIT Init\nNEXT Next\nPROPERTY T", options: CheckOptions(),
      reporter: reporter
    ) { $0 == "M" ? source : nil }
    XCTAssertEqual(result, 151, output)
    XCTAssertTrue(
      output.contains("The property T specified in the configuration file"), output)
    XCTAssertTrue(output.contains("is not defined in the specification."), output)
  }

  func testConfigCannotTargetATheorem() {
    let source = """
      ---- MODULE M ----
      EXTENDS Integers
      VARIABLE x
      Init == x = 0
      Next == x' = x
      Def == 3
      THEOREM T == TRUE
      ====
      """
    var output = ""
    let reporter = Reporter { output += $0 }
    let result = ModelChecker.run(
      module: "M", config: "CONSTANT T <- Def\nINIT Init\nNEXT Next", options: CheckOptions(),
      reporter: reporter
    ) { $0 == "M" ? source : nil }
    XCTAssertEqual(result, 151, output)
    XCTAssertTrue(
      output.contains("In the configuration file, the identifier T does not appear in the specification."),
      output)
  }

  func testConstantViewIsRejected() {
    let source = """
      ---- MODULE M ----
      CONSTANT N
      View == N
      ====
      """
    var output = ""
    let reporter = Reporter { output += $0 }
    let result = ModelChecker.run(
      module: "M", config: "CONSTANT N = 3\nVIEW View", options: CheckOptions(),
      reporter: reporter
    ) { $0 == "M" ? source : nil }
    XCTAssertEqual(result, 151, output)
    XCTAssertTrue(output.contains("The view function View cannot be a constant."), output)
  }

  func testExceptAtPrimeReadsThePrimedBase() {
    let source = """
      ---- MODULE M ----
      EXTENDS Naturals
      VARIABLES x, f
      Init == x = FALSE /\\ f = <<FALSE>>
      Next == x' = ~x /\\ f' = [<<x>> EXCEPT ![1] = @']
      Spec == Init /\\ [][Next]_<<x, f>>
      Inv == x => f[1] = FALSE
      ====
      """
    var output = ""
    let reporter = Reporter { output += $0 }
    let result = ModelChecker.run(
      module: "M", config: "SPECIFICATION Spec\nINVARIANT Inv", options: CheckOptions(),
      reporter: reporter
    ) { $0 == "M" ? source : nil }
    XCTAssertEqual(result, 12, output)
    XCTAssertTrue(output.contains("Invariant Inv is violated."), output)
  }

  func testExceptAtPrimeThroughLet() {
    let source = """
      ---- MODULE M ----
      EXTENDS Naturals
      VARIABLES x, checks
      Init == x = FALSE /\\ checks = TRUE
      Step(c) == x' = ~x /\\ checks' = c
      Next == Step([<<x>> EXCEPT ![1] = LET a == @ IN a'] = <<x'>>)
      Inv == checks
      ====
      """
    var output = ""
    let reporter = Reporter { output += $0 }
    let result = ModelChecker.run(
      module: "M", config: "INIT Init\nNEXT Next\nINVARIANT Inv", options: CheckOptions(),
      reporter: reporter
    ) { $0 == "M" ? source : nil }
    XCTAssertEqual(result, 0, output)
  }

  func testConfiguredViewReplacementIsUsed() {
    let source = """
      ---- MODULE M ----
      EXTENDS Naturals
      VARIABLE x
      Init == x = 0
      Next == x < 2 /\\ x' = x + 1
      Inv == x < 2
      View == x
      View2 == 0
      ====
      """
    var output = ""
    let reporter = Reporter { output += $0 }
    let result = ModelChecker.run(
      module: "M",
      config: "INIT Init\nNEXT Next\nINVARIANT Inv\nVIEW View\nCHECK_DEADLOCK FALSE\nCONSTANT View <- [M] View2",
      options: CheckOptions(), reporter: reporter
    ) { $0 == "M" ? source : nil }
    XCTAssertEqual(result, 0, output)
  }

  func testDuplicateExtendedVariablesShareTheInstanceSubstitution() {
    let modules = [
      "P1": "---- MODULE P1 ----\nVARIABLE y\nf1 == y\n====\n",
      "P2": "---- MODULE P2 ----\nVARIABLE y\nf2 == y\n====\n",
      "Q": "---- MODULE Q ----\nEXTENDS P1, P2\nval == <<f1, f2, y>>\n====\n",
      "M": """
        ---- MODULE M ----
        EXTENDS Naturals
        VARIABLE y, z
        I == INSTANCE Q WITH y <- z
        Init == y = 1 /\\ z = 2
        Next == UNCHANGED <<y, z>>
        Inv == I!val = <<2, 1, 2>>
        ====
        """,
    ]
    var output = ""
    let reporter = Reporter { output += $0 }
    let result = ModelChecker.run(
      module: "M", config: "INIT Init\nNEXT Next\nINVARIANT Inv", options: CheckOptions(),
      reporter: reporter
    ) { modules[$0] }
    XCTAssertEqual(result, 12, output)
  }

  func testEmptyBoundedForallPropertyIsATautology() {
    let source = """
      ---- MODULE M ----
      VARIABLE x
      Spec == x = 0 /\\ [][x' = x]_x
      Property == \\A n \\in {} : x # n
      ====
      """
    var output = ""
    let reporter = Reporter { output += $0 }
    let result = ModelChecker.run(
      module: "M", config: "SPECIFICATION Spec\nPROPERTY Property", options: CheckOptions(),
      reporter: reporter
    ) { $0 == "M" ? source : nil }
    XCTAssertEqual(result, 77, output)
    XCTAssertTrue(
      output.contains("Temporal formula is a tautology (its negation is unsatisfiable)."), output)
  }

  func testConstantSubstitutionReadingCheckerStatIsRejected() {
    let source = """
      ---- MODULE M ----
      EXTENDS TLC
      VARIABLE x
      Init == x = 0
      Next == x' = x
      CONSTANT C
      Foo == TLCGet("diameter")
      ====
      """
    var output = ""
    let reporter = Reporter { output += $0 }
    let result = ModelChecker.run(
      module: "M", config: "CONSTANT C <- Foo\nINIT Init\nNEXT Next",
      options: CheckOptions(), reporter: reporter
    ) { $0 == "M" ? source : StandardModules.read($0) }
    XCTAssertEqual(result, 151, output)
    XCTAssertTrue(
      output.contains("The configuration file substitutes constant C with non-constant Foo"),
      output)
  }

  func testLetDefinitionPrimeMakesPropertyActionLevel() {
    let source = """
      ---- MODULE M ----
      EXTENDS Naturals
      VARIABLE x
      Init == x = 0
      Next == x' = (x + 1) % 2
      P == ~~(LET A == x' = x IN x = 0)
      ====
      """
    var output = ""
    let reporter = Reporter { output += $0 }
    let result = ModelChecker.run(
      module: "M", config: "INIT Init\nNEXT Next\nPROPERTY P", options: CheckOptions(),
      reporter: reporter
    ) { $0 == "M" ? source : nil }
    XCTAssertEqual(result, 151, output)
    XCTAssertTrue(output.contains("is an action-level formula"), output)
  }

  func testRecursiveInstanceConjunctIsTriviallyFalse() {
    let source = """
      ---- MODULE M ----
      EXTENDS Naturals
      VARIABLE x
      Init == x = 0
      Next == x' = (x + 1) % 2
      ---- MODULE R ----
      VARIABLE z
      RECURSIVE Ev(_)
      Ev(n) == z = n /\\ FALSE
      ====
      INSTANCE R WITH z <- x
      Spec == Init /\\ [][Next]_x /\\ Ev(0)
      ====
      """
    var output = ""
    let reporter = Reporter { output += $0 }
    let result = ModelChecker.run(
      module: "M", config: "SPECIFICATION Spec", options: CheckOptions(), reporter: reporter
    ) { $0 == "M" ? source : nil }
    XCTAssertEqual(result, 151, output)
    XCTAssertTrue(output.contains("The spec is trivially false because FALSE is false."), output)
  }

  func testUnusedOperatorArgumentKeepsSanyLevel() {
    let source = """
      ---- MODULE M ----
      EXTENDS Naturals
      VARIABLE x
      Init == x = 0
      Next == x' = (x + 1) % 2
      F(p) == x = 0
      H == F(x')
      Spec == Init /\\ [][Next]_x /\\ []H
      ====
      """
    var output = ""
    let reporter = Reporter { output += $0 }
    let result = ModelChecker.run(
      module: "M", config: "SPECIFICATION Spec", options: CheckOptions(), reporter: reporter
    ) { $0 == "M" ? source : nil }
    XCTAssertEqual(result, 255, output)
    XCTAssertTrue(output.contains("TLC cannot handle the temporal formula"), output)
  }

  func testInstanceActionTemporalPropertyIsRejected() {
    let source = """
      ---- MODULE M ----
      EXTENDS Naturals
      VARIABLE x
      ---- MODULE P ----
      EXTENDS Naturals
      VARIABLE z
      Step == z' = (z + 1) % 2
      SpecArg(A) == [][A]_z
      Prop == SpecArg(Step)
      ====
      I == INSTANCE P WITH z <- x
      Init == x = 0
      Next == x' = (x + 1) % 2
      Spec == Init /\\ [][Next]_x
      Check == I!Prop
      ====
      """
    var output = ""
    let reporter = Reporter { output += $0 }
    let result = ModelChecker.run(
      module: "M", config: "SPECIFICATION Spec\nPROPERTY Check", options: CheckOptions(),
      reporter: reporter
    ) { $0 == "M" ? source : nil }
    XCTAssertEqual(result, 255, output)
    XCTAssertTrue(
      output.contains("Temporal formulas containing actions must be of forms <>[]A or []<>A."),
      output)
  }

  func testTemporalStateCheckFailureIsReported() {
    let source = """
      ---- MODULE M ----
      EXTENDS Integers
      VARIABLE x
      Init == x = 0
      Next == x' = (x + 1) % 4
      P == <>((CHOOSE n \\in {1, 2} : n > x) = 1)
      ====
      """
    var output = ""
    let reporter = Reporter { output += $0 }
    let result = ModelChecker.run(
      module: "M", config: "INIT Init\nNEXT Next\nPROPERTY P", options: CheckOptions(),
      reporter: reporter
    ) { $0 == "M" ? source : nil }
    XCTAssertEqual(result, 255, output)
    XCTAssertTrue(output.contains("CHOOSE x \\in S: P, but no element of S satisfied P."), output)
  }

  func testFairnessSubscriptAddsTypeCheckError() {
    let source = """
      ---- MODULE M ----
      EXTENDS Naturals
      VARIABLE t
      A == t' = <<TRUE, FALSE>>
      Spec == t = <<0, FALSE>> /\\ [][A]_t /\\ WF_t(A)
      Prop == <>(t = t)
      ====
      """
    var output = ""
    let reporter = Reporter { output += $0 }
    let result = ModelChecker.run(
      module: "M", config: "SPECIFICATION Spec\nPROPERTY Prop", options: CheckOptions(),
      reporter: reporter
    ) { $0 == "M" ? source : nil }
    XCTAssertEqual(result, 255, output)
    XCTAssertTrue(output.contains("Attempted to check equality of integer 0 with non-integer"),
      output)
  }

  func testSymmetrySetCannotReadCheckerStatistic() {
    let source = """
      ---- MODULE M ----
      EXTENDS TLC, Naturals
      CONSTANT a, b
      VARIABLE x
      Init == x \\in {a, b}
      Next == UNCHANGED x
      Sym == {p \\in Permutations({a, b}) : TLCGet("distinct") = 0}
      ====
      """
    var output = ""
    let reporter = Reporter { output += $0 }
    let result = ModelChecker.run(
      module: "M", config: "INIT Init\nNEXT Next\nCONSTANTS a = a b = b\nSYMMETRY Sym",
      options: CheckOptions(), reporter: reporter
    ) { $0 == "M" ? source : StandardModules.read($0) }
    XCTAssertEqual(result, 255, output)
    XCTAssertTrue(output.contains("TLCGet(distinct) was undefined."), output)
  }

  func testSymmetryCompositionRejectsDifferentModelValueTypes() {
    let source = """
      ---- MODULE M ----
      EXTENDS TLC, Naturals, FiniteSets
      CONSTANTS A1, A2, U1, U2, C1, C2
      VARIABLE x
      Perms == {(A1 :> U1 @@ U1 :> A1 @@ A2 :> U2 @@ U2 :> A2),
                (C1 :> U1 @@ U1 :> C1 @@ C2 :> U2 @@ U2 :> C2)}
      Sym == Perms
      Init == x = 0
      Next == UNCHANGED x
      ====
      """
    var output = ""
    let reporter = Reporter { output += $0 }
    let config = """
      CONSTANTS
      A1 = a_1
      A2 = a_2
      U1 = u1
      U2 = u2
      C1 = c_1
      C2 = c_2
      INIT Init
      NEXT Next
      SYMMETRY Sym
      """
    let result = ModelChecker.run(
      module: "M", config: config, options: CheckOptions(), reporter: reporter
    ) { $0 == "M" ? source : StandardModules.read($0) }
    XCTAssertEqual(result, 255, output)
    XCTAssertTrue(
      output.contains("Attempted to check equality of the differently-typed model values"),
      output)
  }

  func testProofStepAtRequiresBinaryInfix() {
    let source = """
      ---- MODULE M ----
      THEOREM T == TRUE
      <1>1. 1 = 1 OBVIOUS
      <1>2. @ /\\ TRUE /\\ TRUE OBVIOUS
      <1> QED
      VARIABLE x
      Init == x = 0
      Next == x' = x
      ====
      """
    var output = ""
    let reporter = Reporter { output += $0 }
    let result = ModelChecker.run(
      module: "M", config: "INIT Init\nNEXT Next", options: CheckOptions(), reporter: reporter
    ) { $0 == "M" ? source : nil }
    XCTAssertEqual(result, 150, output)
    XCTAssertTrue(output.contains("@ used where its meaning is not defined."), output)
  }

  func testConfigTableOverridesModuleBuiltin() {
    let source = """
      ---- MODULE M ----
      EXTENDS Naturals, FiniteSets, TLC
      VARIABLE x
      ASSUME PrintT(<<Cardinality({1}), Cardinality({1, 2})>>)
      Init == x = 0
      Next == x' = x
      ====
      """
    var output = ""
    let reporter = Reporter { output += $0 }
    let result = ModelChecker.run(
      module: "M", config: "CONSTANT Cardinality({1}) = [FiniteSets] 7\nINIT Init\nNEXT Next",
      options: CheckOptions(), reporter: reporter
    ) { $0 == "M" ? source : StandardModules.read($0) }
    XCTAssertEqual(result, 10, output)
    XCTAssertTrue(output.contains("which is undefined."), output)
  }

  func testInstanceAcceptsUnusedOperatorArgument() {
    let main = """
      ---- MODULE Main ----
      EXTENDS Naturals
      VARIABLE x
      RECURSIVE R(_)
      R(n) == 0
      G(n) == R(n)
      H(K(_)) == G(K(1))
      F(a) == H(LAMBDA b : a')
      I == INSTANCE Pure WITH c <- 1, Op <- F
      Init == x = 0
      Next == x' = x
      ====
      """
    let pure = """
      ---- MODULE Pure ----
      EXTENDS Naturals
      CONSTANT c, Op(_)
      Use == Op(c) + c
      ====
      """
    var output = ""
    let reporter = Reporter { output += $0 }
    let result = ModelChecker.run(
      module: "Main", config: "INIT Init\nNEXT Next", options: CheckOptions(),
      reporter: reporter
    ) { $0 == "Main" ? main : $0 == "Pure" ? pure : nil }
    XCTAssertEqual(result, 0, output)
  }

  func testDuplicateNamedInstanceIsWarning() {
    let source = """
      ---- MODULE M ----
      J == INSTANCE Naturals
      J == INSTANCE Naturals
      VARIABLE x
      Init == x = 0
      Next == x' = x
      ====
      """
    var output = ""
    let reporter = Reporter { output += $0 }
    let result = ModelChecker.run(
      module: "M", config: "INIT Init\nNEXT Next", options: CheckOptions(), reporter: reporter
    ) { $0 == "M" ? source : nil }
    XCTAssertEqual(result, 0, output)
    XCTAssertTrue(output.contains("Multiple declarations or definitions for symbol J."), output)
  }

  func testTheoremInsidePropertyBodyIsAccepted() {
    let source = """
      ---- MODULE M ----
      EXTENDS Naturals
      VARIABLE x
      THEOREM T == TRUE
      Init == x = 0
      Next == x' = x
      Prop == [](x = x /\\ ~(~T))
      ====
      """
    var output = ""
    let reporter = Reporter { output += $0 }
    let result = ModelChecker.run(
      module: "M", config: "INIT Init\nNEXT Next\nPROPERTY Prop", options: CheckOptions(),
      reporter: reporter
    ) { $0 == "M" ? source : nil }
    XCTAssertEqual(result, 0, output)
  }

  func testOperatorArgumentConjunctIsTriviallyFalse() {
    let source = """
      ---- MODULE M ----
      EXTENDS Naturals
      VARIABLE x
      Init == x = 0
      Next == x' = (x + 1) % 2
      H(Op(_)) == Op(x)
      Spec == Init /\\ [][Next]_x /\\ H(LAMBDA p : p = 0 /\\ FALSE)
      ====
      """
    var output = ""
    let reporter = Reporter { output += $0 }
    let result = ModelChecker.run(
      module: "M", config: "SPECIFICATION Spec", options: CheckOptions(), reporter: reporter
    ) { $0 == "M" ? source : nil }
    XCTAssertEqual(result, 151, output)
    XCTAssertTrue(output.contains("The spec is trivially false because FALSE is false."), output)
  }

}
