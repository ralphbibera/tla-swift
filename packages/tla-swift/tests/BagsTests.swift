import XCTest
@testable import TLA

final class BagsTests: XCTestCase {
  private func bag(_ pairs: [(Int32, Int32)], isNormalized: Bool = true) -> Value {
    function(pairs.map { (Value.integer($0.0), Value.integer($0.1)) }, isNormalized: isNormalized)
  }

  private func function(_ pairs: [(Value, Value)], isNormalized: Bool = true) -> Value {
    .function(
      FunctionValue(
        domain: pairs.map { $0.0 }, values: pairs.map { $0.1 }, isNormalized: isNormalized))
  }

  private func apply(_ name: String, _ arguments: [Value]) throws -> Value {
    guard let builtin = Bags.builtin(named: name) else {
      XCTFail("Missing Bags operator \(name)")
      return .bool(false)
    }
    return try builtin(BuiltinArguments(arguments))
  }

  private func assertValue(
    _ actual: Value, _ expected: Value, file: StaticString = #filePath, line: UInt = #line
  ) throws {
    let isEqual = try actual.isEqual(to: expected)
    XCTAssertTrue(isEqual, "\(actual.printed) != \(expected.printed)", file: file, line: line)
  }

  private func caught(
    _ expression: @autoclosure () throws -> Value, file: StaticString = #filePath,
    line: UInt = #line
  ) -> EvaluationError? {
    do {
      _ = try expression()
      XCTFail("Expected an error", file: file, line: line)
      return nil
    } catch let error as EvaluationError {
      return error
    } catch {
      XCTFail("Unexpected error \(error)", file: file, line: line)
      return nil
    }
  }

  private func constantOperator(_ result: Value) -> Value {
    let parameter = Symbol("x", .parameter, at: .unknown)
    let definition = OperatorDefinition(
      name: "Map", parameters: [parameter], body: Expression(.name, at: .unknown),
      location: .unknown, module: "Test", isLocal: false)
    definition.builtin = { _ in result }
    return .operation(
      OperatorValue(
        definition: definition,
        closure: Closure(
          Evaluator(), Expression(.name, at: .unknown), nil, nil, nil, [])))
  }

  func testEmptyBagAndEmptyCases() throws {
    let empty = try apply("EmptyBag", [])
    try assertValue(empty, Bags.emptyBag)
    try assertValue(try apply("SetToBag", [.emptySet]), empty)
    try assertValue(try apply("BagUnion", [.emptySet]), empty)
    try assertValue(try apply("BagToSet", [empty]), .emptySet)
    try assertValue(try apply("IsABag", [empty]), .bool(true))
    try assertValue(try apply("BagCardinality", [empty]), .integer(0))
    try assertValue(try apply("BagIn", [.integer(1), empty]), .bool(false))
    try assertValue(try apply("CopiesIn", [.integer(1), empty]), .integer(0))
    try assertValue(try apply("\\oplus", [empty, empty]), empty)
    try assertValue(try apply("\\ominus", [empty, empty]), empty)

    let only = bag([(1, 2)])
    let set = Value.set(EnumeratedSet([only], isNormalized: true))
    try assertValue(try apply("BagUnion", [set]), only)
  }

  func testMultiplicitiesAndCardinality() throws {
    let left = bag([(1, 2), (2, 1)])
    let right = bag([(1, 3), (3, 1)])
    let sum = try apply("\\oplus", [left, right])
    let expected = bag([(1, 5), (2, 1), (3, 1)])
    try assertValue(sum, expected)
    try assertValue(try apply("CopiesIn", [.integer(1), sum]), .integer(5))
    try assertValue(try apply("CopiesIn", [.integer(2), sum]), .integer(1))
    try assertValue(try apply("CopiesIn", [.integer(4), sum]), .integer(0))
    try assertValue(try apply("BagIn", [.integer(1), sum]), .bool(true))
    try assertValue(try apply("BagIn", [.integer(4), sum]), .bool(false))
    try assertValue(try apply("BagCardinality", [sum]), .integer(7))

    let difference = try apply("\\ominus", [left, right])
    try assertValue(difference, bag([(2, 1)]))
    try assertValue(try apply("\\ominus", [left, left]), Bags.emptyBag)
    try assertValue(try apply("\\ominus", [left, bag([(1, 5)])]), bag([(2, 1)]))
    try assertValue(try apply("\\ominus", [Bags.emptyBag, left]), Bags.emptyBag)
  }

  func testBagUnionAddsCountsAndDeduplicatesTheSet() throws {
    let one = bag([(1, 2)])
    let two = bag([(1, 3), (2, 4)])
    let sumSet = Value.set(EnumeratedSet([one, two], isNormalized: false))
    try assertValue(try apply("BagUnion", [sumSet]), bag([(1, 5), (2, 4)]))

    let duplicateSet = Value.set(EnumeratedSet([one, one], isNormalized: false))
    try assertValue(try apply("BagUnion", [duplicateSet]), one)

    let singleNonBag = Value.set(EnumeratedSet([.integer(1)], isNormalized: true))
    try assertValue(try apply("BagUnion", [singleNonBag]), .integer(1))
  }

  func testBagToSetAndSetToBagNormalizeDomains() throws {
    let unsorted = bag([(3, 1), (1, 1), (2, 1)], isNormalized: false)
    let sortedSet = Value.set(
      EnumeratedSet([.integer(1), .integer(2), .integer(3)], isNormalized: true))
    try assertValue(try apply("BagToSet", [unsorted]), sortedSet)

    let repeatedSet = Value.set(
      EnumeratedSet([.integer(3), .integer(1), .integer(2), .integer(2)], isNormalized: false))
    try assertValue(try apply("SetToBag", [repeatedSet]), bag([(1, 1), (2, 1), (3, 1)]))

    let tuple: Value = .tuple(TupleValue([.integer(7), .integer(8)]))
    try assertValue(try apply("BagToSet", [tuple]), .interval(Interval(1, 2)))
  }

  func testBagSubsetRelationUsesMultiplicity() throws {
    let small = bag([(1, 1), (2, 1)])
    let large = bag([(1, 2), (2, 1), (3, 4)])
    try assertValue(try apply("\\sqsubseteq", [small, large]), .bool(true))
    try assertValue(try apply("\\sqsubseteq", [large, small]), .bool(false))
    try assertValue(try apply("\\sqsubseteq", [large, large]), .bool(true))
    try assertValue(try apply("\\sqsubseteq", [Bags.emptyBag, large]), .bool(true))
    try assertValue(try apply("\\sqsubseteq", [small, Bags.emptyBag]), .bool(false))
  }

  func testBagOfAllFoldsCounts() throws {
    let source = bag([(1, 2), (2, 3)])
    let allTrue = constantOperator(.bool(true))
    let folded = try apply("BagOfAll", [allTrue, source])
    let expected = function([(.bool(true), .integer(5))])
    try assertValue(folded, expected)

    let identity = constantOperator(.integer(1))
    let identityValue = try apply("BagOfAll", [identity, source])
    try assertValue(identityValue, function([(.integer(1), .integer(5))]))

    try assertValue(try apply("BagOfAll", [allTrue, Bags.emptyBag]), Bags.emptyBag)
  }

  func testIsABagRejectsNonBags() throws {
    let valid = bag([(1, 2)])
    let zero = function([(.integer(1), .integer(0))])
    let negative = function([(.integer(1), .integer(-1))])
    let nonInteger = function([(.integer(1), .string("many"))])
    try assertValue(try apply("IsABag", [valid]), .bool(true))
    try assertValue(try apply("IsABag", [zero]), .bool(false))
    try assertValue(try apply("IsABag", [negative]), .bool(false))
    try assertValue(try apply("IsABag", [nonInteger]), .bool(false))
    try assertValue(try apply("IsABag", [.integer(1)]), .bool(false))
    try assertValue(try apply("IsABag", [.bool(true)]), .bool(false))
  }

  func testBagInAndCopiesInValidateOnlyTheMatchedCount() throws {
    let odd = function([(.integer(1), .string("many"))])
    try assertValue(try apply("BagIn", [.integer(2), odd]), .bool(false))
    try assertValue(try apply("CopiesIn", [.integer(2), odd]), .integer(0))

    let bagInError = caught(try apply("BagIn", [.integer(1), odd]))
    XCTAssertEqual(bagInError?.code, Code.moduleArgumentError)
    XCTAssertEqual(bagInError?.parameters?[0], "second")
    XCTAssertEqual(bagInError?.parameters?[1], "BagIn")
    XCTAssertEqual(bagInError?.parameters?[2], "bag")

    let copiesError = caught(try apply("CopiesIn", [.integer(1), odd]))
    XCTAssertEqual(copiesError?.code, Code.moduleArgumentError)
    XCTAssertEqual(copiesError?.parameters?[1], "CopiesIn")
  }

  func testWrongValueErrors() throws {
    let cardinalityError = caught(try apply("BagCardinality", [.integer(1)]))
    XCTAssertEqual(cardinalityError?.code, Code.moduleApplyingToWrongValue)
    XCTAssertEqual(cardinalityError?.parameters?[0], "BagCardinality")
    XCTAssertEqual(cardinalityError?.parameters?[1], "a function with a finite domain")

    let invalidBagError = caught(try apply("BagCardinality", [bag([(1, 0)])]))
    XCTAssertEqual(invalidBagError?.code, Code.moduleApplyingToWrongValue)
    XCTAssertEqual(invalidBagError?.parameters?[1], "a bag")

    let toSetError = caught(try apply("BagToSet", [.integer(1)]))
    XCTAssertEqual(toSetError?.code, Code.moduleApplyingToWrongValue)
    XCTAssertEqual(toSetError?.parameters?[0], "BagToSet")

    let fromSetError = caught(try apply("SetToBag", [.integer(1)]))
    XCTAssertEqual(fromSetError?.code, Code.moduleApplyingToWrongValue)
    XCTAssertEqual(fromSetError?.parameters?[0], "BagToSet")

    let subsetError = caught(try apply("\\sqsubseteq", [.integer(1), bag([(1, 1)])]))
    XCTAssertEqual(subsetError?.code, Code.moduleApplyingToWrongValue)
    XCTAssertEqual(subsetError?.parameters?[0], "\\sqsubseteq")
  }

  func testBagOperatorArgumentErrors() throws {
    let positive = bag([(1, 1)])
    let notABag = bag([(1, 0)])

    let cupError = caught(try apply("\\oplus", [notABag, positive]))
    XCTAssertEqual(cupError?.code, Code.moduleArgumentError)
    XCTAssertEqual(cupError?.parameters?[0], "first")
    XCTAssertEqual(cupError?.parameters?[1], "(+)")
    XCTAssertEqual(cupError?.parameters?[2], "bag")

    let cupSecondError = caught(try apply("\\oplus", [positive, .integer(1)]))
    XCTAssertEqual(cupSecondError?.code, Code.moduleArgumentError)
    XCTAssertEqual(cupSecondError?.parameters?[0], "second")

    let diffError = caught(try apply("\\ominus", [.integer(1), positive]))
    XCTAssertEqual(diffError?.code, Code.moduleArgumentError)
    XCTAssertEqual(diffError?.parameters?[0], "first")
    XCTAssertEqual(diffError?.parameters?[1], "(-)")

    let diffSecondError = caught(try apply("\\ominus", [positive, .integer(1)]))
    XCTAssertEqual(diffSecondError?.code, Code.moduleArgumentError)
    XCTAssertEqual(diffSecondError?.parameters?[0], "second")

    let unionError = caught(
      try apply(
        "BagUnion",
        [Value.set(EnumeratedSet([.integer(1), .integer(2)], isNormalized: true))]))
    XCTAssertEqual(unionError?.code, Code.moduleBagUnion1)

    let bagOfAllSecondError = caught(
      try apply("BagOfAll", [constantOperator(.bool(true)), .integer(1)]))
    XCTAssertEqual(bagOfAllSecondError?.code, Code.moduleArgumentError)
    XCTAssertEqual(bagOfAllSecondError?.parameters?[0], "second")
    XCTAssertEqual(bagOfAllSecondError?.parameters?[1], "BagOfAll")

    let bagOfAllFirstError = caught(
      try apply("BagOfAll", [.integer(1), positive]))
    XCTAssertEqual(bagOfAllFirstError?.code, Code.moduleArgumentErrorAn)
  }

  func testBagDiffValidatesCountsOnlyWhenKeysMatch() throws {
    let left = bag([(1, 1)])
    let unmatchedOddRight = function([(.integer(2), .string("many"))])
    try assertValue(try apply("\\ominus", [left, unmatchedOddRight]), left)

    let matchedOddRight = function([(.integer(1), .string("many"))])
    let error = caught(try apply("\\ominus", [left, matchedOddRight]))
    XCTAssertEqual(error?.code, Code.moduleArgumentError)
    XCTAssertEqual(error?.parameters?[0], "second")
  }

  func testOverflowErrors() throws {
    let large = bag([(1, Int32.max)])
    let one = bag([(1, 1)])
    let cupError = caught(try apply("\\oplus", [large, one]))
    XCTAssertEqual(cupError?.code, Code.moduleOverflow)
    XCTAssertEqual(cupError?.parameters?[0], "\(Int32.max)+1")

    let cardinalityError = caught(try apply("BagCardinality", [bag([(1, Int32.max), (2, Int32.max)])]))
    XCTAssertEqual(cardinalityError?.code, Code.moduleOverflow)

    let negative = bag([(1, Int32.min)])
    let diffError = caught(try apply("\\ominus", [negative, one]))
    XCTAssertEqual(diffError?.code, Code.moduleOverflow)
    XCTAssertEqual(diffError?.parameters?[0], "\(Int32.min)-1")
  }


  func testIsABagOfFunctionOverInfiniteSetReportsCardinalityError() {
    var output = ""
    let source = """
      ---- MODULE BagsInfiniteFunction ----
      EXTENDS Bags, TLC, Naturals
      Test == IsABag([n \\in Nat |-> 1])
      ASSUME Test
      ====
      """
    let result = ModelChecker.run(
      module: "BagsInfiniteFunction", config: "", options: .init(),
      reporter: Reporter { output += $0 }
    ) { name in name == "BagsInfiniteFunction" ? source : nil }
    XCTAssertEqual(result, 10, output)
    XCTAssertTrue(
      output.contains("Attempted to compute the number of elements in the overridden value Nat."),
      output)
  }

  func testBuiltinsInstallOnTheBagsModuleOnly() {
    let names = [
      "EmptyBag", "IsABag", "BagCardinality", "BagIn", "CopiesIn", "\\oplus", "\\ominus",
      "BagUnion", "\\sqsubseteq", "BagOfAll", "BagToSet", "SetToBag",
    ]
    let module = Module(name: "Bags")
    for name in names {
      let symbol = Symbol(name, .definition, arity: 2, at: .unknown)
      let definition = OperatorDefinition(
        name: name, parameters: [], body: Expression(.name, at: .unknown), location: .unknown,
        module: "Bags", isLocal: false)
      symbol.definition = definition
      module.definitions.append(symbol)
    }
    let foreign = Symbol("BagIn", .definition, arity: 2, at: .unknown)
    let foreignDefinition = OperatorDefinition(
      name: "BagIn", parameters: [], body: Expression(.name, at: .unknown), location: .unknown,
      module: "Other", isLocal: false)
    foreign.definition = foreignDefinition
    module.definitions.append(foreign)

    Bags.addBuiltins(to: module)
    for symbol in module.definitions where symbol.definition?.module == "Bags" {
      XCTAssertNotNil(Bags.builtin(named: symbol.name))
      XCTAssertNotNil(symbol.definition?.builtin)
    }
    XCTAssertNil(foreignDefinition.builtin)

    let other = Module(name: "Other")
    Bags.addBuiltins(to: other)
    XCTAssertTrue(other.definitions.isEmpty)
  }
}
