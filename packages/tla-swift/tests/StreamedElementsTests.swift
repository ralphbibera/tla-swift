import XCTest

@testable import TLA

final class StreamedElementsTests: XCTestCase {
  private func withSession<T>(_ body: () throws -> T) rethrows -> T {
    try CheckSession.$current.withValue(CheckSession(reporter: Reporter { _ in })) {
      try body()
    }
  }

  private func set(_ elements: [Value]) -> Value {
    .set(EnumeratedSet(elements, isNormalized: false))
  }

  func testUnionVisitsLeftBeforeRight() throws {
    try withSession {
      let value = Value.union(PairSet(set([.integer(1), .integer(2)]), set([.integer(3)])))
      var visited: [Value] = []
      _ = try StreamedElements.forEach(value) { element in
        visited.append(element)
        return visited.count == 2
      }
      XCTAssertEqual(visited.map(\.description), ["1", "2"])
    }
  }

  func testUnionStopsBeforeNormalizingTheNextOperand() throws {
    try withSession {
      let mixed = set([.integer(2), .string("a")])
      let value = Value.union(PairSet(set([.integer(1)]), mixed))
      var visited: [Value] = []
      _ = try StreamedElements.forEach(value) { element in
        visited.append(element)
        return true
      }
      XCTAssertEqual(visited.map(\.description), ["1"])
    }
  }

  func testUnionNormalizesAFailingFirstOperand() throws {
    try withSession {
      let mixed = set([.integer(2), .string("a")])
      let value = Value.union(PairSet(mixed, set([.integer(1)])))
      XCTAssertThrowsError(try StreamedElements.forEach(value) { _ in true }) { error in
        XCTAssertTrue(
          (error as? EvaluationError)?.message.contains("Attempted to compare string") == true)
      }
    }
  }

  func testUnionVisitsTheFailingElementWhenTheVisitorContinues() throws {
    try withSession {
      let mixed = set([.integer(2), .string("a")])
      let value = Value.union(PairSet(set([.integer(1)]), mixed))
      var visited: [Value] = []
      XCTAssertThrowsError(
        try StreamedElements.forEach(value) { element in
          visited.append(element)
          return false
        }
      ) { error in
        XCTAssertTrue(
          (error as? EvaluationError)?.message.contains("Attempted to compare string") == true)
      }
      XCTAssertEqual(visited.map(\.description), ["1"])
    }
  }

  func testIntersectionDrawsFromTheEnumerableOperand() throws {
    try withSession {
      let naturalNumbers = Value.infinite(InfiniteSet(.naturals))
      let value = Value.intersection(PairSet(naturalNumbers, set([.integer(2), .integer(1)])))
      var visited: [Value] = []
      _ = try StreamedElements.forEach(value) { element in
        visited.append(element)
        return true
      }
      XCTAssertEqual(visited.map(\.description), ["1"])
    }
  }

  func testDifferenceRequiresAnEnumerableLeftOperand() throws {
    try withSession {
      let naturalNumbers = Value.infinite(InfiniteSet(.naturals))
      let value = Value.difference(PairSet(naturalNumbers, set([.integer(1)])))
      XCTAssertThrowsError(try StreamedElements.forEach(value) { _ in false }) { error in
        XCTAssertTrue(
          (error as? EvaluationError)?.message.contains("Attempted to enumerate S \\ T") == true)
      }
    }
  }

  func testUnionOfUnionVisitsElementsInOrder() throws {
    try withSession {
      let inner = Value.union(PairSet(set([.integer(1)]), set([.integer(2)])))
      let value = Value.union(PairSet(inner, set([.integer(3)])))
      var visited: [Value] = []
      _ = try StreamedElements.forEach(value) { element in
        visited.append(element)
        return false
      }
      XCTAssertEqual(visited.map(\.description), ["1", "2", "3"])
    }
  }
}

extension StreamedElementsTests {
  func testSubsetsStreamInSizeOrderAndStopEarly() throws {
    try withSession {
      let value = Value.powerset(Powerset(set([.integer(1), .integer(2)])))
      var visited: [Value] = []
      _ = try StreamedElements.forEach(value) { element in
        visited.append(element)
        return visited.count == 3
      }
      XCTAssertEqual(visited.map(\.description), ["{}", "{1}", "{2}"])
    }
  }

  func testProductStreamsWithTheLastComponentVaryingFastest() throws {
    try withSession {
      let value = Value.tupleSet(
        TupleSet([set([.integer(1), .integer(2)]), set([.integer(3), .integer(4)])]))
      var visited: [Value] = []
      _ = try StreamedElements.forEach(value) { element in
        visited.append(element)
        return visited.count == 2
      }
      XCTAssertEqual(visited.map(\.description), ["<<1, 3>>", "<<1, 4>>"])
    }
  }

  func testStreamingProductsIsUnboundedWhileBoundedCollectionThrowsOnTheEleventh() throws {
    try withSession {
      let saved = SetBound.value
      SetBound.value = 10
      defer { SetBound.value = saved }
      let value = Value.functionSet(
        FunctionSet(domain: .interval(Interval(1, 2)), range: .interval(Interval(1, 4))))
      XCTAssertEqual(try StreamedElements.collect(value).count, 16)
      XCTAssertThrowsError(try StreamedElements.collectBounded(value)) { error in
        XCTAssertEqual((error as? EvaluationError)?.message, SetBound.message)
      }
    }
  }

  func testRecordSetStreamsInFieldOrder() throws {
    try withSession {
      let names = [InternedString.get("a"), InternedString.get("b")]
      let value = Value.recordSet(
        RecordSet(names: names, values: [set([.integer(1)]), set([.integer(2)])]))
      var visited: [Value] = []
      _ = try StreamedElements.forEach(value) { element in
        visited.append(element)
        return false
      }
      XCTAssertEqual(visited.map(\.description), ["[a |-> 1, b |-> 2]"])
    }
  }
}

extension StreamedElementsTests {
  private func runSpec(_ body: String, maxSetSize: Int? = nil) -> (code: Int32, output: String) {
    var output = ""
    let source = """
      ---- MODULE StreamingSetTest ----
      EXTENDS Integers, Naturals, Sequences, FiniteSets, TLC
      VARIABLE x
      Init == x = 0
      Next == UNCHANGED x
      \(body)
      ====
      """
    var options = CheckOptions()
    if let maxSetSize { options.maxSetSize = Int32(maxSetSize) }
    let result = ModelChecker.run(
      module: "StreamingSetTest", config: "INIT Init\nNEXT Next", options: options,
      reporter: Reporter { output += $0 }
    ) { $0 == "StreamingSetTest" ? source : nil }
    return (result, output)
  }

  func testFunctionConstructionStreamsItsProductDomainPastTheBound() {
    let result = runSpec("ASSUME [f \\in [1..2 -> 1..4] |-> 1] = [f \\in [1..2 -> 1..4] |-> 1]", maxSetSize: 10)
    XCTAssertEqual(result.code, 0, result.output)
  }

  func testSubsetEqOpensTheUnionSubsetBase() {
    let result = runSpec("ASSUME ((1..2) \\cup SUBSET (0..2147483647)) \\subseteq {}", maxSetSize: 10)
    XCTAssertNotEqual(result.code, 0, result.output)
    XCTAssertTrue(result.output.contains("Size of interval value exceeds the maximum representable size"), result.output)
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
    try withSession {
      let value = Value.functionSet(
        FunctionSet(domain: .emptySet, range: set([.integer(0), .integer(1)])))
      XCTAssertEqual(try StreamedElements.collect(value).map(\.description), ["<<>>"])
    }
  }
}

extension StreamedElementsTests {
  func testIntervalIsSizedOnlyWhenItIsUsed() {
    let result = runSpec("ASSUME ~(0..2147483647)")
    XCTAssertNotEqual(result.code, 0, result.output)
    XCTAssertTrue(result.output.contains("Attempted to apply the operator ~ to a non-boolean"), result.output)
  }

  func testFunctionConstructorSortsKeysCollectedFromAUnion() {
    let result = runSpec(
      "ASSUME PrintT([b \\in ({3} \\cup {1}) |-> 1]) # 0")
    XCTAssertTrue(result.output.contains("(1 :> 1 @@ 3 :> 1)"), result.output)
  }
}

extension StreamedElementsTests {
  func testTimestampsTypedModelProductFingerprintThrows() throws {
    _ = try CheckSession.$current.withValue(CheckSession(reporter: Reporter { _ in })) {
      let left = Value.set(EnumeratedSet([.model(ModelValue("a_2")), .model(ModelValue("d_2"))], isNormalized: false))
      let product = Value.tupleSet(TupleSet([left, left]))
      XCTAssertThrowsError(try FP64.valueFingerprint(product)) { error in
        XCTAssertTrue((error as? EvaluationError)?.message.contains("differently-typed model values") == true)
      }
    }
  }
}

extension StreamedElementsTests {
  func testCombineFunctionBoundsItsDomain() {
    let result = runSpec(
      "ASSUME ([i \\in 1 .. 10 |-> 0] @@ (11 :> 0))[1] = 0", maxSetSize: 10)
    XCTAssertNotEqual(result.code, 0, result.output)
    XCTAssertTrue(result.output.contains("Attempted to construct a set with too many elements (>10)."), result.output)
  }

  func testRandomElementNormalizesItsComponents() {
    let result = runSpec(
      "ASSUME RandomElement([{} -> {0, FALSE}]) = <<>>")
    XCTAssertNotEqual(result.code, 0, result.output)
    XCTAssertTrue(result.output.contains("Attempted to compare boolean FALSE with non-boolean"), result.output)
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
    XCTAssertTrue(result.output.contains("Argument mismatch in operator application"), result.output)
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
    XCTAssertTrue(result.output.contains("Attempted to construct a set with too many elements"), result.output)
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
    XCTAssertTrue(result.output.contains("Attempted to construct a set with too many elements"), result.output)
  }
}
