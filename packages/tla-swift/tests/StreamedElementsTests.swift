import XCTest

@testable import TLA

final class StreamedElementsTests: XCTestCase {
  private func set(_ elements: [Value]) throws -> Value {
    .object(try createEnumeratedSet(ValueArray(elements)))
  }

  private func pairSet(_ op: SetOperator, _ left: Value, _ right: Value) throws -> Value {
    .object(try createSetOperation(op, left, right, nil))
  }

  func testUnionVisitsLeftBeforeRight() throws {
    _ = resetStringOrder()
    let value = try pairSet(.cup, try set([.number(1), .number(2)]), try set([.number(3)]))
    var visited: [Value] = []
    _ = try someStreamedElement(value) { element in
      visited.append(element)
      return visited.count == 2
    }
    XCTAssertEqual(try visited.map { try formatValue($0) }, ["1", "2"])
  }

  func testUnionStopsBeforeNormalizingTheNextOperand() throws {
    _ = resetStringOrder()
    let mixed = try set([.number(2), .string(TlaString.get("a"))])
    let value = try pairSet(.cup, try set([.number(1)]), mixed)
    XCTAssertThrowsError(try someStreamedElement(value) { _ in true }) { error in
      XCTAssertTrue(
        ((error as? TlaEvaluationError).map { try? $0.message } ?? nil)?
          .contains("Attempted to compare string") == true)
    }
  }

  func testUnionNormalizesAFailingFirstOperand() throws {
    _ = resetStringOrder()
    let mixed = try set([.number(2), .string(TlaString.get("a"))])
    let value = try pairSet(.cup, mixed, try set([.number(1)]))
    XCTAssertThrowsError(try someStreamedElement(value) { _ in true }) { error in
      XCTAssertTrue(
        ((error as? TlaEvaluationError).map { try? $0.message } ?? nil)?
          .contains("Attempted to compare string") == true)
    }
  }

  func testUnionVisitsTheFailingElementWhenTheVisitorContinues() throws {
    _ = resetStringOrder()
    let mixed = try set([.number(2), .string(TlaString.get("a"))])
    let value = try pairSet(.cup, try set([.number(1)]), mixed)
    var visited: [Value] = []
    XCTAssertThrowsError(
      try someStreamedElement(value) { element in
        visited.append(element)
        return false
      }
    ) { error in
      XCTAssertTrue(
        ((error as? TlaEvaluationError).map { try? $0.message } ?? nil)?
          .contains("Attempted to compare string") == true)
    }
    XCTAssertTrue(visited.isEmpty)
  }

  func testIntersectionDrawsFromTheEnumerableOperand() throws {
    _ = resetStringOrder()
    let naturalNumbers = Value.object(InfiniteSetValue(.nat))
    let value = try pairSet(.cap, naturalNumbers, try set([.number(2), .number(1)]))
    var visited: [Value] = []
    _ = try someStreamedElement(value) { element in
      visited.append(element)
      return true
    }
    XCTAssertEqual(try visited.map { try formatValue($0) }, ["1"])
  }

  func testDifferenceRequiresAnEnumerableLeftOperand() throws {
    _ = resetStringOrder()
    let naturalNumbers = Value.object(InfiniteSetValue(.nat))
    let value = try pairSet(.minus, naturalNumbers, try set([.number(1)]))
    XCTAssertThrowsError(try someStreamedElement(value) { _ in false }) { error in
      XCTAssertTrue(
        ((error as? TlaEvaluationError).map { try? $0.message } ?? nil)?
          .contains("Attempted to enumerate S \\ T") == true)
    }
  }

  func testUnionOfUnionVisitsElementsInOrder() throws {
    _ = resetStringOrder()
    let inner = try pairSet(.cup, try set([.number(1)]), try set([.number(2)]))
    let value = try pairSet(.cup, inner, try set([.number(3)]))
    var visited: [Value] = []
    _ = try someStreamedElement(value) { element in
      visited.append(element)
      return false
    }
    XCTAssertEqual(try visited.map { try formatValue($0) }, ["1", "2", "3"])
  }
}

extension StreamedElementsTests {
  func testSubsetsStreamInSizeOrderAndStopEarly() throws {
    _ = resetStringOrder()
    let value = Value.object(SubsetValue(try set([.number(1), .number(2)]), nil))
    var visited: [Value] = []
    _ = try someStreamedElement(value) { element in
      visited.append(element)
      return visited.count == 3
    }
    XCTAssertEqual(try visited.map { try formatValue($0) }, ["{}", "{1}", "{2}"])
  }

  func testProductStreamsWithTheLastComponentVaryingFastest() throws {
    _ = resetStringOrder()
    let value = Value.object(
      try createProductSet(
        ValueArray([try set([.number(1), .number(2)]), try set([.number(3), .number(4)])]), nil))
    var visited: [Value] = []
    _ = try someStreamedElement(value) { element in
      visited.append(element)
      return visited.count == 2
    }
    XCTAssertEqual(try visited.map { try formatValue($0) }, ["<<1, 3>>", "<<1, 4>>"])
  }

  func testStreamingProductsIsUnboundedWhileBoundedCollectionThrowsOnTheEleventh() throws {
    _ = resetStringOrder()
    let saved = setBound
    setBound = 10
    defer { setBound = saved }
    let value = Value.object(
      FunctionSetValue(.object(IntervalValue(1, 2)), .object(IntervalValue(1, 4)), false, nil))
    XCTAssertEqual(try getStreamedElements(value).length, 16)
    XCTAssertEqual(
      try someOpenedElement(value, nil, { _ in false }, ValueArray()), false)
    let largeInterval = Value.object(IntervalValue(1, 11))
    XCTAssertThrowsError(try someOpenedElement(largeInterval, nil, { _ in false }, ValueArray())) {
      error in
      XCTAssertEqual(
        (error as? TlaEvaluationError).map { try? $0.message } ?? nil,
        getSetBoundMessage())
    }
  }

  func testRecordSetStreamsInFieldOrder() throws {
    _ = resetStringOrder()
    let names = [TlaString.get("a"), TlaString.get("b")]
    let value = Value.object(
      try createRecordSet(
        names, ValueArray([try set([.number(1)]), try set([.number(2)])]), nil))
    var visited: [Value] = []
    _ = try someStreamedElement(value) { element in
      visited.append(element)
      return false
    }
    XCTAssertEqual(try visited.map { try formatValue($0) }, ["[a |-> 1, b |-> 2]"])
  }
}

extension StreamedElementsTests {
  private func runSpec(_ body: String, maxSetSize: Int? = nil) -> (code: Int32, output: String) {
    var printed = ""
    let source = """
      ---- MODULE StreamingSetTest ----
      EXTENDS Integers, Naturals, Sequences, FiniteSets, TLC
      VARIABLE x
      Init == x = 0
      Next == UNCHANGED x
      \(body)
      ====
      """
    var options = CheckOptions(source: .text(source), config: .text("INIT Init\nNEXT Next"))
    options.loadModule = { $0 == "StreamingSetTest" ? source : nil }
    options.onPrint = { printed += $0 + "\n" }
    if let maxSetSize { options.maxSetSize = maxSetSize }
    do {
      let result = try checkSequentially(options, 0, Clock { 0 })
      let code = Int32(result.failure?.exitCode ?? tlcExitCodes[result.status] ?? ExitStatus.error)
      let output = [result.failure?.message ?? result.violation?.message ?? "", printed].joined(
        separator: "\n")
      return (code, output)
    } catch {
      return (255, "\(error)\n\(printed)")
    }
  }

  func testFunctionConstructionStreamsItsProductDomainPastTheBound() {
    let result = runSpec(
      "ASSUME [f \\in [1..2 -> 1..4] |-> 1] = [f \\in [1..2 -> 1..4] |-> 1]", maxSetSize: 10)
    XCTAssertEqual(result.code, 0, result.output)
  }

  func testSubsetEqOpensTheUnionSubsetBase() {
    let result = runSpec(
      "ASSUME ((1..2) \\cup SUBSET (0..2147483647)) \\subseteq {}", maxSetSize: 10)
    XCTAssertNotEqual(result.code, 0, result.output)
    XCTAssertTrue(
      result.output.contains("Size of interval value exceeds the maximum representable size"),
      result.output)
  }
}

extension StreamedElementsTests {
  func testChoiceStreamsALargePowerSetWithoutEnumeratingIt() {
    let first = runSpec("ASSUME (CHOOSE s \\in SUBSET (1..30) : TRUE) = {}")
    XCTAssertEqual(first.code, 0, first.output)
    let singleton = runSpec("ASSUME (CHOOSE s \\in SUBSET (1..30) : s # {}) = {1}")
    XCTAssertEqual(singleton.code, 0, singleton.output)
  }

  func testQuantifierStreamsALargePowerSet() {
    let result = runSpec("ASSUME \\E s \\in SUBSET (1..30) : s = {}")
    XCTAssertEqual(result.code, 0, result.output)
  }
}

extension StreamedElementsTests {
  func testFunctionSetWithEmptyDomainYieldsOneFunction() throws {
    _ = resetStringOrder()
    let value = Value.object(
      FunctionSetValue(.object(emptySet), try set([.number(0), .number(1)]), false, nil))
    XCTAssertEqual(try getStreamedElements(value).items.map { try formatValue($0) }, ["<<>>"])
  }
}

extension StreamedElementsTests {
  func testIntervalIsSizedOnlyWhenItIsUsed() {
    let result = runSpec("ASSUME ~(0..2147483647)")
    XCTAssertNotEqual(result.code, 0, result.output)
    XCTAssertTrue(
      result.output.contains("Attempted to apply the operator ~ to a non-boolean"), result.output)
  }

  func testFunctionConstructorSortsKeysCollectedFromAUnion() {
    let result = runSpec(
      "ASSUME PrintT([b \\in ({3} \\cup {1}) |-> 1]) # 0")
    XCTAssertTrue(result.output.contains("(1 :> 1 @@ 3 :> 1)"), result.output)
  }
}

extension StreamedElementsTests {
  func testTimestampsTypedModelProductFingerprintThrows() throws {
    _ = resetStringOrder()
    let left = Value.object(
      try createEnumeratedSet(
        ValueArray([.object(try createModelValue("a_2")), .object(try createModelValue("d_2"))])))
    let product = Value.object(try createProductSet(ValueArray([left, left]), nil))
    XCTAssertThrowsError(try getValueFingerprint(product)) { error in
      XCTAssertTrue(
        ((error as? TlaEvaluationError).map { try? $0.message } ?? nil)?
          .contains("differently-typed model values") == true)
    }
  }
}

extension StreamedElementsTests {
  func testCombineFunctionBoundsItsDomain() {
    let result = runSpec(
      "ASSUME ([i \\in 1 .. 10 |-> 0] @@ (11 :> 0))[1] = 0", maxSetSize: 10)
    XCTAssertNotEqual(result.code, 0, result.output)
    XCTAssertTrue(
      result.output.contains("Attempted to construct a set with too many elements (>10)."),
      result.output)
  }

  func testRandomElementNormalizesItsComponents() {
    let result = runSpec(
      "ASSUME RandomElement([{} -> {0, FALSE}]) = <<>>")
    XCTAssertNotEqual(result.code, 0, result.output)
    XCTAssertTrue(
      result.output.contains("Attempted to compare boolean FALSE with non-boolean"), result.output)
  }
}

extension StreamedElementsTests {
  func testIntersectionSizesAnIntervalOperand() {
    let result = runSpec("ASSUME (-1 .. 2147483647) \\cap (-1 .. 0) = {}")
    XCTAssertNotEqual(result.code, 0, result.output)
    XCTAssertTrue(
      result.output.contains(
        "Size of interval value exceeds the maximum representable size (32bits): -1..2147483647."),
      result.output)
  }

  func testUniformQuantifierVisitsALargeIntervalOnce() {
    let result = runSpec("ASSUME \\A y \\in 7 .. 2147483647 : 1 = 1")
    XCTAssertEqual(result.code, 0, result.output)
  }

  func testDomainOfLargeIntervalFunctionDoesNotEnumerateIt() {
    let result = runSpec("ASSUME DOMAIN [y \\in 1 .. 2147483647 |-> y] = 1 .. 2147483647")
    XCTAssertEqual(result.code, 0, result.output)
  }
}

extension StreamedElementsTests {
  func testUniformQuantifierChecksTupleBindersOnSmallSets() {
    let result = runSpec("ASSUME \\A <<a, b>> \\in {1} : TRUE")
    XCTAssertNotEqual(result.code, 0, result.output)
    XCTAssertTrue(
      result.output.contains("Argument mismatch in operator application"), result.output)
  }
}

extension StreamedElementsTests {
  func testUnionWithNonSetDoesNotProbeEmptiness() {
    let result = runSpec("ASSUME (1 \\cup {2}) = {1, 2}")
    XCTAssertNotEqual(result.code, 0, result.output)
    XCTAssertFalse(result.output.contains("Shouldn't call isEmpty"), result.output)
  }
}

extension StreamedElementsTests {
  func testLargeIntervalUnionStillReportsTheSetBound() {
    let result = runSpec("ASSUME (1 .. 2 \\cup 3 .. 2147483647) = {}")
    XCTAssertNotEqual(result.code, 0, result.output)
    XCTAssertTrue(
      result.output.contains("Attempted to construct a set with too many elements"), result.output)
  }

  func testExceptEvaluatesSmallFunctionFieldsEagerly() {
    let result = runSpec(
      "ASSUME ([[a |-> [y \\in 1..2 |-> y], b |-> TRUE] EXCEPT !.a = @ + 1]).a = 1")
    XCTAssertNotEqual(result.code, 0, result.output)
    XCTAssertTrue(result.output.contains("FcnRcdValue"), result.output)
  }
}

extension StreamedElementsTests {
  func testSetUnionWithALargeIntervalReportsTheSetBound() {
    let result = runSpec("ASSUME ({1} \\cup 1 .. 2147483647) = {}")
    XCTAssertNotEqual(result.code, 0, result.output)
    XCTAssertTrue(
      result.output.contains("Attempted to construct a set with too many elements"), result.output)
  }
}
