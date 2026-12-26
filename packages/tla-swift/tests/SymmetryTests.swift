import XCTest
@testable import TLA

final class SymmetryTests: XCTestCase {
  private func model(_ name: String) -> Value { .model(ModelValue(name)) }

  private func tuple(_ values: Value...) -> Value { .tuple(TupleValue(values)) }

  private func function(_ pairs: [(Value, Value)]) -> Value {
    let value = FunctionValue(
      domain: pairs.map { $0.0 }, values: pairs.map { $0.1 }, isNormalized: false)
    try! value.normalize()
    return .function(value)
  }

  private func set(_ values: [Value]) -> Value {
    let value = EnumeratedSet(values, isNormalized: false)
    try! value.normalize()
    return .set(value)
  }

  private func state(_ values: [Value?]) -> State {
    let state = State(count: values.count)
    for (index, value) in values.enumerated() {
      let symbol = Symbol("x\(index)", .variable, at: .unknown)
      symbol.index = index
      state.assign(value, to: symbol)
    }
    return state
  }

  private func assertSame(
    _ actual: Value, _ expected: Value, file: StaticString = #filePath, line: UInt = #line
  ) throws {
    let same = try actual.isEqual(to: expected)
    XCTAssertTrue(same, "\(actual.printed) != \(expected.printed)", file: file, line: line)
  }

  func testTwoGeneratorsGenerateFiveNonIdentityPermutationsAndSelectTupleRepresentative() throws {
    let a = model("A")
    let b = model("B")
    let c = model("C")
    let swapAB = function([(a, b), (b, a)])
    let swapBC = function([(b, c), (c, b)])
    let identity = function([(a, a), (b, b), (c, c)])
    let group = try SymmetryGroup(symmetrySet: set([identity, swapAB, swapBC]))
    XCTAssertEqual(group.permutations.count, 5)
    let canonical = try group.canonicalValues([tuple(c, a, b)])
    try assertSame(canonical[0]!, tuple(a, b, c))
  }

  func testPermutationRecursesThroughTuplesSetsAndFunctions() throws {
    let a = model("A")
    let b = model("B")
    let c = model("C")
    let group = try SymmetryGroup(symmetrySet: set([function([(a, b), (b, a)])]))
    let input = tuple(
      b,
      set([b, c]),
      function([(a, b), (b, b)])
    )
    let expected = tuple(
      a,
      set([a, c]),
      function([(a, a), (b, a)])
    )
    let canonical = try group.canonicalValues([input])
    try assertSame(canonical[0]!, expected)
  }

  func testPermutationRecursesThroughRecordsAndLazyPowersets() throws {
    let a = model("A")
    let b = model("B")
    let group = try SymmetryGroup(symmetrySet: set([function([(a, b), (b, a)])]))
    let record = Value.record(
      RecordValue(
        names: [InternedString.get("left"), InternedString.get("right")],
        values: [b, tuple(b, a)], isNormalized: false))
    let powerset = Value.powerset(Powerset(set([a])))
    let canonical = try group.canonicalValues([record, powerset])
    let expectedRecord = Value.record(
      RecordValue(
        names: [InternedString.get("left"), InternedString.get("right")],
        values: [a, tuple(a, b)], isNormalized: true))
    try assertSame(canonical[0]!, expectedRecord)
    // The permuted powerset contains {A} and {} before the permutation, so it contains {B} and {}.
    let permuted = canonical[1]!
    XCTAssertTrue(try permuted.contains(Value.emptySet))
    XCTAssertTrue(try permuted.contains(set([b])))
    XCTAssertEqual(try permuted.convertToCachedSet().elements.count, 2)
  }

  func testEmptyAndIdentitySymmetrySetsDoNothing() throws {
    let a = model("A")
    let b = model("B")
    let empty = try SymmetryGroup(symmetrySet: Value.emptySet)
    XCTAssertTrue(empty.permutations.isEmpty)
    let values = try empty.canonicalValues([b, tuple(a, b)])
    XCTAssertEqual(values.count, 2)

    let identity = try SymmetryGroup(
      symmetrySet: set([function([(a, a), (b, b)])]))
    XCTAssertTrue(identity.permutations.isEmpty)
    let unchanged = try identity.canonicalValues([set([b, a])])
    try assertSame(unchanged[0]!, set([b, a]))
  }

  func testNonModelValuesUntouched() throws {
    let a = model("A")
    let b = model("B")
    let group = try SymmetryGroup(symmetrySet: set([function([(a, b), (b, a)])]))
    let input = tuple(b, .integer(7), .string("text"), .bool(true), .interval(Interval(1, 3)))
    let permuted = try group.permutations[0].permute(input)
    try assertSame(
      permuted, tuple(a, .integer(7), .string("text"), .bool(true), .interval(Interval(1, 3))))
  }

  func testCanonicalFingerprintIsStableAcrossOrbit() throws {
    let a = model("A")
    let b = model("B")
    let group = try SymmetryGroup(symmetrySet: set([function([(a, b), (b, a)])]))
    let left = try group.canonicalFingerprint(state([set([b, a]), b]))
    let right = try group.canonicalFingerprint(state([set([a, b]), a]))
    XCTAssertEqual(left, right)
    let originalFingerprint = try state([set([b, a]), b]).getFingerprint()
    let canonicalFingerprint = try group.canonicalFingerprint(state([set([b, a]), b]))
    XCTAssertNotEqual(originalFingerprint, canonicalFingerprint)
  }

  func testCompositionAppliesLeftThenRight() {
    let a = ModelValue("A")
    let b = ModelValue("B")
    let c = ModelValue("C")
    let first = SymmetryPermutation(mapping: [a: b, b: c, c: a])
    let second = SymmetryPermutation(mapping: [a: c, c: a])
    let composed = first.compose(second)
    XCTAssertTrue(composed.mapping[a] == b)
    XCTAssertTrue(composed.mapping[b] == a)
    XCTAssertNil(composed.mapping[c])
  }

  func testRejectsWrongShapes() {
    XCTAssertThrowsError(try SymmetryGroup(symmetrySet: model("A"))) { error in
      XCTAssertEqual(
        (error as? EvaluationError)?.message,
        "The symmetry operator must specify a set of functions.")
    }
    XCTAssertThrowsError(try SymmetryGroup(symmetrySet: set([model("A")]))) { error in
      XCTAssertEqual(
        (error as? EvaluationError)?.message,
        "The symmetry values must be function records.")
    }
    let a = model("A")
    let integerFunction = Value.function(
      FunctionValue(interval: Interval(1, 2), values: [model("B"), model("C")]))
    XCTAssertThrowsError(try SymmetryGroup(symmetrySet: set([integerFunction]))) { error in
      XCTAssertEqual(
        (error as? EvaluationError)?.message,
        "Symmetry function must have model values as domain and range.")
    }
    let badRange = Value.function(
      FunctionValue(domain: [a], values: [.integer(1)], isNormalized: true))
    XCTAssertThrowsError(try SymmetryGroup(symmetrySet: set([badRange]))) { error in
      XCTAssertEqual(
        (error as? EvaluationError)?.message,
        "Symmetry function must have model values as domain and range.")
    }
  }

  private func check(
    _ definitions: String, config: String, status: Int32 = 0,
    file: StaticString = #filePath, line: UInt = #line
  ) -> (Int32, String) {
    let source = """
      ---- MODULE M ----
      EXTENDS Naturals, FiniteSets, TLC
      CONSTANTS A, B, C
      VARIABLE s
      \(definitions)
      ====
      """
    var output = ""
    let reporter = Reporter { output += $0 }
    reporter.isToolMode = true
    let result = ModelChecker.run(module: "M", config: config, options: .init(), reporter: reporter) {
      $0 == "M" ? source : nil
    }
    XCTAssertEqual(result, status, "\(definitions)\n\(output)", file: file, line: line)
    return (result, output)
  }

  private let subsetDefinitions = #"""
    Init == s = {}
    Next == IF Cardinality(s) < 3 THEN \E x \in {A, B, C} : s' = s \cup {x} ELSE UNCHANGED s
    """#

  func testConfiguredSymmetryReducesStatesLikeTLC() {
    let (_, without) = check(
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
    let (_, with) = check(
      definitions, config: "CONSTANTS A = A B = B C = C\nINIT Init\nNEXT Next\nSYMMETRY Sym")
    XCTAssertTrue(
      with.contains("11 states generated, 4 distinct states found, 0 states left on queue."), with)
  }

  func testConfiguredPermutationsSymmetryReducesStatesLikeTLC() {
    let definitions = subsetDefinitions + "\nSym == Permutations({A, B, C})"
    let (_, output) = check(
      definitions, config: "CONSTANTS A = A B = B C = C\nINIT Init\nNEXT Next\nSYMMETRY Sym")
    XCTAssertTrue(
      output.contains("11 states generated, 4 distinct states found, 0 states left on queue."),
      output)
  }

  func testConfiguredSymmetryRejectsInvalidConfigurationsLikeTLC() {
    let constants = "CONSTANTS A = A B = B C = C\nINIT Init\nNEXT Next"
    let (_, missing) = check(
      subsetDefinitions + "\nSym == Permutations({A, B, C})",
      config: constants + "\nSYMMETRY Nope", status: 151)
    XCTAssertTrue(
      missing.contains(
        "The symmetry function Nope specified in the configuration file\nis not defined in the specification."),
      missing)
    let (_, notSet) = check(
      subsetDefinitions + "\nSym == 5", config: constants + "\nSYMMETRY Sym", status: 255)
    XCTAssertTrue(notSet.contains("The symmetry operator must specify a set of functions."), notSet)
    let (_, notFunctions) = check(
      subsetDefinitions + "\nSym == { 1, 2 }", config: constants + "\nSYMMETRY Sym",
      status: 255)
    XCTAssertTrue(
      notFunctions.contains("The symmetry values must be function records."), notFunctions)
    let nonModelDefinitions = #"""
      \#(subsetDefinitions)
      Gen == { [x \in {A, B, C} |-> 1], [x \in {A, B, C} |-> 2] }
      Sym == Gen
      """#
    let (_, nonModel) = check(
      nonModelDefinitions, config: constants + "\nSYMMETRY Sym", status: 255)
    XCTAssertTrue(
      nonModel.contains("Symmetry function must have model values as domain and range."), nonModel)
  }

  func testConfiguredSymmetryRejectsConstantLikeTLC() {
    let source = #"""
      ---- MODULE K ----
      EXTENDS Naturals, FiniteSets, TLC
      CONSTANTS A, B, Sym
      VARIABLE s
      Init == s = {}
      Next == IF Cardinality(s) < 2 THEN \E x \in {A, B} : s' = s \cup {x} ELSE UNCHANGED s
      ====
      """#
    var output = ""
    let reporter = Reporter { output += $0 }
    reporter.isToolMode = true
    let result = ModelChecker.run(
      module: "K",
      config: "CONSTANTS A = A B = B Sym = A\nINIT Init\nNEXT Next\nSYMMETRY Sym",
      options: .init(), reporter: reporter
    ) { $0 == "K" ? source : nil }
    XCTAssertEqual(result, 255, output)
    XCTAssertTrue(
      output.contains("The symmetry function Sym must specify a set of permutations."), output)
  }
}
