import XCTest
@testable import TLA

final class RandomizationTests: XCTestCase {
  private func makeSet(_ values: [Value]) -> Value {
    .set(EnumeratedSet(values, isNormalized: true))
  }

  private func integerElements(_ value: Value) -> [Int32] {
    guard case .set(let set) = value else { return [] }
    return set.elements.compactMap {
      if case .integer(let number) = $0 { return number }
      return nil
    }
  }

  private func assertError(
    _ expression: @autoclosure () throws -> Value,
    code: Int,
    containing text: String,
    file: StaticString = #filePath,
    line: UInt = #line
  ) {
    XCTAssertThrowsError(try expression(), file: file, line: line) { error in
      guard let error = error as? EvaluationError else {
        XCTFail("expected EvaluationError, got \(error)", file: file, line: line)
        return
      }
      XCTAssertEqual(error.code, code, file: file, line: line)
      XCTAssertTrue(error.message.contains(text), error.message, file: file, line: line)
    }
  }

  func testJavaRandomMatchesReferenceSequence() {
    var random = Randomization.JavaRandom(seed: 0)
    XCTAssertEqual(random.nextDouble(), 0.730967787376657, accuracy: 1e-15)
    XCTAssertEqual(random.nextInt(10), 9)

    random.setSeed(42)
    XCTAssertEqual(random.nextInt(5), 0)
    XCTAssertEqual(random.nextPrime(), 1278131)
  }

  func testRandomSubsetMatchesTlcLcgSequence() throws {
    let set = makeSet([.integer(1), .integer(2), .integer(3), .integer(4), .integer(5)])
    let random = Randomization(seed: 42)
    let result = try random.randomSubset(.integer(3), set)
    XCTAssertEqual(integerElements(result), [3, 5, 4])

    let fullRandom = Randomization(seed: 42)
    let full = try fullRandom.randomSubset(.integer(5), set)
    XCTAssertEqual(integerElements(full), [3, 5, 4, 2, 1])
  }

  func testRandomSubsetEdgesAndDeterminism() throws {
    let set = makeSet([.integer(1), .integer(2), .integer(3), .integer(4)])
    let emptyCount = try Randomization(seed: 7).randomSubset(.integer(0), set)
    XCTAssertTrue(try emptyCount.isEqual(to: .emptySet))
    XCTAssertEqual(integerElements(emptyCount), [])

    let fromEmpty = try Randomization(seed: 7).randomSubset(
      .integer(2), .set(EnumeratedSet([], isNormalized: true)))
    XCTAssertTrue(try fromEmpty.isEqual(to: .emptySet))

    let first = try Randomization(seed: 7).randomSubset(.integer(4), set)
    XCTAssertEqual(integerElements(first).sorted(), [1, 2, 3, 4])
    let second = try Randomization(seed: 7).randomSubset(.integer(4), set)
    XCTAssertEqual(integerElements(first), integerElements(second))
  }

  func testRandomSubsetErrors() {
    let set = makeSet([.integer(1), .integer(2), .integer(3)])
    let random = Randomization(seed: 1)
    assertError(
      try random.randomSubset(.bool(true), set),
      code: Code.moduleArgumentError, containing: "RandomSubset")
    assertError(
      try random.randomSubset(.integer(-1), set),
      code: Code.moduleArgumentError, containing: "nonnegative integer")
    assertError(
      try random.randomSubset(.integer(2), .infinite(InfiniteSet(.naturals))),
      code: Code.moduleArgumentError, containing: "a finite set")
  }

  func testRandomSetOfSubsetsMatchesReference() throws {
    let set = makeSet([.integer(1), .integer(2), .integer(3), .integer(4)])
    let random = Randomization(seed: 7)
    let result = try random.randomSetOfSubsets(.integer(3), .integer(2), set)
    let expected = Value.set(EnumeratedSet([
      makeSet([.integer(3)]),
      makeSet([.integer(2), .integer(3)]),
      makeSet([.integer(1)]),
    ], isNormalized: false))
    XCTAssertTrue(try result.isEqual(to: expected))

    let more = try Randomization(seed: 7).randomSetOfSubsets(.integer(4), .integer(2), set)
    let expectedMore = Value.set(EnumeratedSet([
      makeSet([.integer(3)]),
      makeSet([.integer(2), .integer(3)]),
      makeSet([.integer(1)]),
      makeSet([.integer(2), .integer(3), .integer(4)]),
    ], isNormalized: false))
    XCTAssertTrue(try more.isEqual(to: expectedMore))
  }

  func testRandomSetOfSubsetsEdges() throws {
    let set = makeSet([.integer(1), .integer(2), .integer(3), .integer(4)])
    let emptyPicks = try Randomization(seed: 7).randomSetOfSubsets(
      .integer(0), .integer(2), set)
    XCTAssertTrue(try emptyPicks.isEqual(to: .emptySet))

    let zeroProbability = try Randomization(seed: 7).randomSetOfSubsets(
      .integer(3), .integer(0), set)
    XCTAssertTrue(try zeroProbability.isEqual(to: makeSet([.emptySet])))

    let duplicates = try Randomization(seed: 7).randomSetOfSubsets(
      .integer(8), .integer(0), set)
    XCTAssertTrue(try duplicates.isEqual(to: makeSet([.emptySet])))

    let emptyBase = try Randomization(seed: 7).randomSetOfSubsets(
      .integer(1), .integer(0), .set(EnumeratedSet([], isNormalized: true)))
    XCTAssertTrue(try emptyBase.isEqual(to: makeSet([.emptySet])))

    let maxPicks = try Randomization(seed: 7).randomSetOfSubsets(
      .integer(16), .integer(1), set)
    guard case .set(let maxSet) = maxPicks else {
      return XCTFail("expected a set")
    }
    XCTAssertLessThanOrEqual(maxSet.elements.count, 16)
  }

  func testRandomSetOfSubsetsErrors() {
    let set = makeSet([.integer(1), .integer(2), .integer(3), .integer(4)])
    let random = Randomization(seed: 1)
    assertError(
      try random.randomSetOfSubsets(.integer(-1), .integer(2), set),
      code: Code.moduleArgumentError, containing: "nonnegative integer")
    assertError(
      try random.randomSetOfSubsets(.integer(1), .integer(-1), set),
      code: Code.moduleArgumentError, containing: "nonnegative integer")
    assertError(
      try random.randomSetOfSubsets(.integer(1), .integer(5), set),
      code: Code.moduleArgumentError, containing: "0..Cardinality(S)")
    assertError(
      try random.randomSetOfSubsets(.integer(17), .integer(1), set),
      code: Code.moduleArgumentError, containing: "2^4")
    assertError(
      try random.randomSetOfSubsets(
        .integer(1), .integer(0), .infinite(InfiniteSet(.naturals))),
      code: Code.moduleArgumentError, containing: "finite set")
  }

  func testRandomElementMatchesReference() throws {
    let interval = Value.interval(Interval(1, 1000))
    XCTAssertTrue(
      try Randomization(seed: 7).randomElement(interval).isEqual(to: .integer(731)))

    let set = makeSet([.integer(10), .integer(20), .integer(30)])
    XCTAssertTrue(
      try Randomization(seed: 11).randomElement(set).isEqual(to: .integer(30)))

    assertError(
      try Randomization(seed: 1).randomElement(.integer(5)),
      code: Code.moduleApplyingToWrongValue, containing: "RandomElement")
    assertError(
      try Randomization(seed: 1).randomElement(.emptySet),
      code: Code.general, containing: "Index 0 out of bounds for length 0")
    assertError(
      try Randomization(seed: 1).randomElement(.interval(Interval(1, 0))),
      code: Code.general, containing: "out-of-bounds element from the interval value")
  }

  func testRandomElementCartesianProducts() throws {
    let functionSet = FunctionSet(
      domain: .interval(Interval(1, 2)),
      range: makeSet([.integer(3), .integer(4)]))
    let function = try Randomization(seed: 3).randomElement(.functionSet(functionSet))
    let expectedFunction = Value.function(
      FunctionValue(
        domain: [.integer(1), .integer(2)],
        values: [.integer(4), .integer(3)],
        isNormalized: true))
    XCTAssertTrue(try function.isEqual(to: expectedFunction))

    let tupleSet = TupleSet([makeSet([.integer(1), .integer(2)]), makeSet([.integer(3), .integer(4), .integer(5)])])
    let tuple = try Randomization(seed: 3).randomElement(.tupleSet(tupleSet))
    XCTAssertTrue(
      try tuple.isEqual(to: .tuple(TupleValue([.integer(2), .integer(3)]))))

    let first = InternedString.get("a")
    let second = InternedString.get("b")
    let recordSet = RecordSet(
      names: [first, second],
      values: [makeSet([.integer(1), .integer(2)]), makeSet([.integer(10), .integer(20)])])
    let record = try Randomization(seed: 3).randomElement(.recordSet(recordSet))
    let expectedRecord = Value.record(
      RecordValue(
        names: [first, second],
        values: [.integer(2), .integer(10)],
        isNormalized: true))
    XCTAssertTrue(try record.isEqual(to: expectedRecord))
  }

  func testRandomElementRepeatsDrawsForEachRequest() throws {
    let set = makeSet([.integer(1), .integer(2), .integer(3), .integer(4), .integer(5)])
    let random = Randomization(seed: 3)
    var picks: [Int32] = []
    for _ in 0..<4 {
      let value = try random.randomElement(set)
      guard case .integer(let number) = value else {
        return XCTFail("expected an integer")
      }
      picks.append(number)
    }
    XCTAssertEqual(picks, [4, 1, 1, 4])
  }

  func testStandardModulesDispatchSeededRandomization() {
    let source = """
      ---- MODULE Seeds ----
      EXTENDS Integers, FiniteSets, Randomization, TLC, Sequences
      VARIABLE x
      Init == x = 0
      Next == UNCHANGED x
      ASSUME PrintT(<<RandomSubset(3, 1..5), RandomSetOfSubsets(3, 2, 1..4), RandomElement(1..1000)>>)
      ====
      """
    for seed: Int64 in [7, 7] {
      var output = ""
      var options = CheckOptions()
      options.seed = seed
      let result = ModelChecker.run(
        module: "Seeds", config: "INIT Init\nNEXT Next", options: options,
        reporter: Reporter { output += $0 }
      ) { $0 == "Seeds" ? source : nil }
      XCTAssertEqual(result, 0, output)
      XCTAssertTrue(output.contains("<<{1, 3, 5}, {{2}, {1, 2}}, 591>>"), output)
    }

    var other = ""
    var options = CheckOptions()
    options.seed = 42
    let source42 = """
      ---- MODULE Seed42 ----
      EXTENDS Integers, Randomization, TLC
      VARIABLE x
      Init == x = 0
      Next == UNCHANGED x
      ASSUME PrintT(RandomSubset(3, 1..5))
      ====
      """
    let result = ModelChecker.run(
      module: "Seed42", config: "INIT Init\nNEXT Next", options: options,
      reporter: Reporter { other += $0 }
    ) { $0 == "Seed42" ? source42 : nil }
    XCTAssertEqual(result, 0, other)
    XCTAssertTrue(other.contains("{3, 4, 5}"), other)
  }

  func testNestedChecksKeepIndependentRandomStreams() throws {
    var output = ""
    var outerPicks: [Value] = []
    let outerSource = "---- MODULE Outer ----\nASSUME TRUE\n===="
    let innerSource = """
      ---- MODULE Inner ----
      EXTENDS Integers, TLC
      VARIABLE x
      Init == x = 0
      Next == UNCHANGED x
      ASSUME PrintT(RandomElement(1..1000))
      ====
      """
    let result = ModelChecker.run(
      module: "Outer", config: "", options: .init(),
      reporter: Reporter { output += $0 }
    ) { name in
      guard name == "Outer" else { return nil }
      let session = CheckSession.current
      let first = try? session.randomization.randomElement(.interval(Interval(1, 1000)))
      var innerOutput = ""
      let inner = ModelChecker.run(
        module: "Inner", config: "INIT Init\nNEXT Next", options: .init(),
        reporter: Reporter { innerOutput += $0 }
      ) { $0 == "Inner" ? innerSource : nil }
      XCTAssertEqual(inner, 0, innerOutput)
      XCTAssertTrue(innerOutput.contains("731"), innerOutput)
      let second = try? session.randomization.randomElement(.interval(Interval(1, 1000)))
      outerPicks = [first, second].compactMap { $0 }
      return outerSource
    }
    XCTAssertEqual(result, 0, output)
    let reference = Randomization(seed: 0)
    let expected = try [
      reference.randomElement(.interval(Interval(1, 1000))),
      reference.randomElement(.interval(Interval(1, 1000))),
    ]
    XCTAssertEqual(outerPicks.count, 2)
    for (actual, expectedValue) in zip(outerPicks, expected) {
      XCTAssertTrue(try actual.isEqual(to: expectedValue))
    }
  }
}
