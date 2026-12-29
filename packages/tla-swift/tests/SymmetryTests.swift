import XCTest

@testable import TLA

final class SymmetryTests: XCTestCase {
  private func model(_ name: String) throws -> Value { .object(try createModelValue(name)) }

  private func tuple(_ values: Value...) -> Value { .object(createTuple(ValueArray(values))) }

  private func function(_ pairs: [(Value, Value)]) throws -> Value {
    .object(try createFunction(pairs))
  }

  private func set(_ values: [Value]) throws -> Value {
    .object(try createSet(ValueArray(values)))
  }

  private func makeSwap(_ a: ModelValue, _ b: ModelValue) -> Images {
    Images([(a.name, b), (b.name, a)])
  }

  private func assertSame(
    _ actual: Value, _ expected: Value, file: StaticString = #filePath, line: UInt = #line
  ) throws {
    let same = try isEqualLikeTlc(actual, expected)
    if !same {
      XCTFail("\(try formatValue(actual)) != \(try formatValue(expected))", file: file, line: line)
    }
  }

  private func runSymmetry(
    _ definitions: String, config: String
  ) throws -> (code: Int32, output: String) {
    let source = """
      ---- MODULE M ----
      EXTENDS Naturals, FiniteSets, TLC
      CONSTANTS A, B, C
      VARIABLE s
      \(definitions)
      ====
      """
    var printed = ""
    var options = CheckOptions(source: .text(source), config: .text(config))
    options.loadModule = { $0 == "M" ? source : nil }
    options.onPrint = { printed += $0 + "\n" }
    options.isTool = true
    do {
      let result = try checkSequentially(options, 0, Clock { 0 })
      var lines: [String] = []
      if !printed.isEmpty { lines.append(printed) }
      if let failure = result.failure { lines.append(failure.message) }
      if let violation = result.violation, let message = violation.message {
        lines.append(message)
      }
      lines.append(
        "\(result.generatedStates) states generated, \(result.distinctStates) distinct states found, \(result.queuedStates) states left on queue."
      )
      let code = Int32(result.failure?.exitCode ?? tlcExitCodes[result.status] ?? ExitStatus.error)
      return (code, lines.joined(separator: "\n"))
    } catch let error as TlaConfigError {
      return (Int32(ExitStatus.configParseError), try error.message)
    } catch let error as TlaError {
      return (Int32(error.assignedExitCode ?? ExitStatus.error), try error.message)
    }
  }

  func testTwoGeneratorsGenerateFiveNonIdentityPermutationsAndSelectTupleRepresentative() throws {
    _ = resetStringOrder()
    let a = try createModelValue("A")
    let b = try createModelValue("B")
    let c = try createModelValue("C")
    let swapAB = makeSwap(a, b)
    let swapBC = makeSwap(b, c)
    let swapAC = makeSwap(a, c)
    let cycleABC = Images([(a.name, b), (b.name, c), (c.name, a)])
    let cycleACB = Images([(a.name, c), (c.name, b), (b.name, a)])
    let permutations = [swapAB, swapBC, swapAC, cycleABC, cycleACB]
    let canonical = try getRepresentative(
      ValueArray([tuple(.object(c), .object(a), .object(b))]), permutations, [0])
    try assertSame(canonical[0], tuple(.object(a), .object(b), .object(c)))
  }

  func testPermutationRecursesThroughTuplesSetsAndFunctions() throws {
    _ = resetStringOrder()
    let a = try createModelValue("A")
    let b = try createModelValue("B")
    let c = try createModelValue("C")
    let swapAB = makeSwap(a, b)
    let input = tuple(
      .object(b),
      try set([.object(b), .object(c)]),
      try function([(.object(a), .object(b)), (.object(b), .object(b))])
    )
    let expected = tuple(
      .object(a),
      try set([.object(a), .object(c)]),
      try function([(.object(a), .object(a)), (.object(b), .object(a))])
    )
    let canonical = try getRepresentative(ValueArray([input]), [swapAB], [0])
    try assertSame(canonical[0], expected)
  }

  func testPermutationRecursesThroughRecordsAndLazyPowersets() throws {
    _ = resetStringOrder()
    let a = try createModelValue("A")
    let b = try createModelValue("B")
    let swapAB = makeSwap(a, b)
    let record = Value.object(
      try createRecord([
        (TlaString.get("left"), .object(b)),
        (TlaString.get("right"), tuple(.object(b), .object(a))),
      ]))
    let powerset = Value.object(SubsetValue(try set([.object(a)]), nil))
    let canonical = try getRepresentative(ValueArray([record, powerset]), [swapAB], [0, 1])
    let expectedRecord = Value.object(
      try createRecord([
        (TlaString.get("left"), .object(a)),
        (TlaString.get("right"), tuple(.object(a), .object(b))),
      ]))
    try assertSame(canonical[0], expectedRecord)
    // The permuted powerset contains {A} and {} before the permutation, so it contains {B} and {}.
    let permuted = canonical[1]
    XCTAssertTrue(try isElementOf(.object(emptySet), permuted))
    XCTAssertTrue(try isElementOf(try set([.object(b)]), permuted))
    XCTAssertEqual(try convertAndCacheSet(permuted).elements.length, 2)
  }

  func testEmptyAndIdentitySymmetrySetsDoNothing() throws {
    _ = resetStringOrder()
    let a = try model("A")
    let b = try model("B")
    let values = try getRepresentative(ValueArray([b, tuple(a, b)]), [], [0, 1])
    XCTAssertEqual(values.length, 2)
    try assertSame(values[0], b)
    let unchanged = try getRepresentative(ValueArray([try set([b, a])]), [Images()], [0])
    try assertSame(unchanged[0], try set([b, a]))
  }

  func testNonModelValuesUntouched() throws {
    _ = resetStringOrder()
    let a = try createModelValue("A")
    let b = try createModelValue("B")
    let swapAB = makeSwap(a, b)
    let input = tuple(
      .object(b), .number(7), .string(TlaString.get("text")), .boolean(true),
      .object(IntervalValue(1, 3)))
    let permuted = try permuteValue(input, swapAB)
    try assertSame(
      permuted,
      tuple(
        .object(a), .number(7), .string(TlaString.get("text")), .boolean(true),
        .object(IntervalValue(1, 3))))
  }

  func testCanonicalFingerprintIsStableAcrossOrbit() throws {
    _ = resetStringOrder()
    let a = try createModelValue("A")
    let b = try createModelValue("B")
    let swapAB = makeSwap(a, b)
    let leftState = ValueArray([try set([.object(b), .object(a)]), .object(b)])
    let rightState = ValueArray([try set([.object(a), .object(b)]), .object(a)])
    let left = try getTlcFingerprint(try getRepresentative(leftState, [swapAB], [0, 1]))
    let right = try getTlcFingerprint(try getRepresentative(rightState, [swapAB], [0, 1]))
    XCTAssertEqual(left, right)
    let originalFingerprint = try getTlcFingerprint(leftState)
    let canonicalFingerprint = try getTlcFingerprint(
      try getRepresentative(leftState, [swapAB], [0, 1]))
    XCTAssertNotEqual(originalFingerprint, canonicalFingerprint)
  }

  func testCompositionAppliesLeftThenRight() throws {
    _ = resetStringOrder()
    let a = try createModelValue("A")
    let b = try createModelValue("B")
    let c = try createModelValue("C")
    let first = Images([(a.name, b), (b.name, c), (c.name, a)])
    let second = Images([(a.name, c), (c.name, a)])
    let movedA = try permuteValue(try permuteValue(.object(a), first), second)
    let movedB = try permuteValue(try permuteValue(.object(b), first), second)
    let movedC = try permuteValue(try permuteValue(.object(c), first), second)
    try assertSame(movedA, .object(b))
    try assertSame(movedB, .object(a))
    try assertSame(movedC, .object(c))
  }

  private func check(
    _ definitions: String, config: String, status: Int32 = 0,
    file: StaticString = #filePath, line: UInt = #line
  ) throws -> (Int32, String) {
    let (result, output) = try runSymmetry(definitions, config: config)
    XCTAssertEqual(result, status, "\(definitions)\n\(output)", file: file, line: line)
    return (result, output)
  }

  private let subsetDefinitions = #"""
    Init == s = {}
    Next == IF Cardinality(s) < 3 THEN \E x \in {A, B, C} : s' = s \cup {x} ELSE UNCHANGED s
    """#

  func testConfiguredSymmetryReducesStatesLikeTLC() throws {
    let (_, without) = try check(
      subsetDefinitions, config: "CONSTANTS A = A B = B C = C\nINIT Init\nNEXT Next")
    XCTAssertTrue(
      without.contains("23 states generated, 8 distinct states found, 0 states left on queue."),
      without)
    let definitions = #"""
      \#(subsetDefinitions)
      SwapAB(x) == IF x = A THEN B ELSE IF x = B THEN A ELSE x
      SwapBC(x) == IF x = B THEN C ELSE IF x = C THEN B ELSE x
      PermSet == { [x \in {A, B, C} |-> SwapAB(x)], [x \in {A, B, C} |-> SwapBC(x)] }
      Sym == PermSet
      """#
    let (_, with) = try check(
      definitions, config: "CONSTANTS A = A B = B C = C\nINIT Init\nNEXT Next\nSYMMETRY Sym")
    XCTAssertTrue(
      with.contains("11 states generated, 4 distinct states found, 0 states left on queue."), with)
  }

  func testConfiguredPermutationsSymmetryReducesStatesLikeTLC() throws {
    let definitions = subsetDefinitions + "\nSym == Permutations({A, B, C})"
    let (_, output) = try check(
      definitions, config: "CONSTANTS A = A B = B C = C\nINIT Init\nNEXT Next\nSYMMETRY Sym")
    XCTAssertTrue(
      output.contains("11 states generated, 4 distinct states found, 0 states left on queue."),
      output)
  }

  func testConfiguredSymmetryRejectsInvalidConfigurationsLikeTLC() throws {
    let constants = "CONSTANTS A = A B = B C = C\nINIT Init\nNEXT Next"
    let (_, missing) = try check(
      subsetDefinitions + "\nSym == Permutations({A, B, C})",
      config: constants + "\nSYMMETRY Nope", status: 151)
    XCTAssertTrue(
      missing.contains(
        "The symmetry function Nope specified in the configuration file\nis not defined in the specification."
      ),
      missing)
    let (_, notSet) = try check(
      subsetDefinitions + "\nSym == 5", config: constants + "\nSYMMETRY Sym", status: 255)
    XCTAssertTrue(notSet.contains("The symmetry operator must specify a set of functions."), notSet)
    let (_, notFunctions) = try check(
      subsetDefinitions + "\nSym == { 1, 2 }", config: constants + "\nSYMMETRY Sym",
      status: 255)
    XCTAssertTrue(
      notFunctions.contains("The symmetry values must be function records."), notFunctions)
    let nonModelDefinitions = #"""
      \#(subsetDefinitions)
      Gen == { [x \in {A, B, C} |-> 1], [x \in {A, B, C} |-> 2] }
      Sym == Gen
      """#
    let (_, nonModel) = try check(
      nonModelDefinitions, config: constants + "\nSYMMETRY Sym", status: 255)
    XCTAssertTrue(
      nonModel.contains("Symmetry function must have model values as domain and range."), nonModel)
  }

  func testConfiguredSymmetryRejectsNonFunctionSetShapesLikeTLC() throws {
    let constants = "CONSTANTS A = A B = B C = C\nINIT Init\nNEXT Next"
    let (_, notSet) = try check(
      subsetDefinitions + "\nSym == A", config: constants + "\nSYMMETRY Sym", status: 255)
    XCTAssertTrue(notSet.contains("The symmetry operator must specify a set of functions."), notSet)
    let (_, nonModelElem) = try check(
      subsetDefinitions + "\nSym == { A }", config: constants + "\nSYMMETRY Sym", status: 255)
    XCTAssertTrue(
      nonModelElem.contains("The symmetry values must be function records."), nonModelElem)
    let (_, intDomain) = try check(
      subsetDefinitions + "\nSym == { [i \\in 1..2 |-> B] }",
      config: constants + "\nSYMMETRY Sym", status: 255)
    XCTAssertTrue(
      intDomain.contains("Symmetry function must have model values as domain and range."), intDomain
    )
    let (_, intRange) = try check(
      subsetDefinitions + "\nSym == { [x \\in {A} |-> 1] }",
      config: constants + "\nSYMMETRY Sym", status: 255)
    XCTAssertTrue(
      intRange.contains("Symmetry function must have model values as domain and range."), intRange)
  }

  func testConfiguredSymmetryRejectsConstantLikeTLC() throws {
    let source = #"""
      ---- MODULE K ----
      EXTENDS Naturals, FiniteSets, TLC
      CONSTANTS A, B, Sym
      VARIABLE s
      Init == s = {}
      Next == IF Cardinality(s) < 2 THEN \E x \in {A, B} : s' = s \cup {x} ELSE UNCHANGED s
      ====
      """#
    var options = CheckOptions(
      source: .text(source),
      config: .text("CONSTANTS A = A B = B Sym = A\nINIT Init\nNEXT Next\nSYMMETRY Sym"))
    options.loadModule = { $0 == "K" ? source : nil }
    options.isTool = true
    do {
      let result = try checkSequentially(options, 0, Clock { 0 })
      let code = Int32(result.failure?.exitCode ?? tlcExitCodes[result.status] ?? ExitStatus.error)
      XCTAssertEqual(code, 255)
      XCTAssertTrue(
        (result.failure?.message ?? "").contains(
          "The symmetry function Sym must specify a set of permutations."))
    } catch let error as TlaError {
      XCTAssertEqual(Int32(error.assignedExitCode ?? ExitStatus.error), 255)
      XCTAssertTrue(
        try error.message.contains("The symmetry function Sym must specify a set of permutations."))
    }
  }
}
