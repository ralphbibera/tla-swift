import XCTest

@testable import TLA

final class RandomizationTests: XCTestCase {
  private func makeSet(_ values: [Value]) throws -> Value {
    .object(try createSet(ValueArray(values)))
  }

  private func integerElements(_ value: Value) -> [Int] {
    guard case .object(let object) = value, object.kind == .set else { return [] }
    let items = object.asSet.writtenElements ?? object.asSet.elements
    return items.compactMap {
      if case .number(let number) = $0 { return number }
      return nil
    }
  }

  private func assertError(
    _ expression: @autoclosure () throws -> Value,
    code: Int?,
    containing text: String,
    file: StaticString = #filePath,
    line: UInt = #line
  ) {
    XCTAssertThrowsError(try expression(), file: file, line: line) { error in
      guard let error = error as? TlaEvaluationError else {
        XCTFail("expected TlaEvaluationError, got \(error)", file: file, line: line)
        return
      }
      let message = (try? error.message) ?? ""
      if let code {
        XCTAssertEqual(getCodedMessage(message)?.code, code, message, file: file, line: line)
      } else {
        XCTAssertNil(getCodedMessage(message), message, file: file, line: line)
      }
      XCTAssertTrue(message.contains(text), message, file: file, line: line)
    }
  }

  private func runSubset(_ picks: Value, _ set: Value, seed: Int) throws -> Value {
    .object(try drawRandomSubset(picks, set, createRuntime(true, seed)))
  }

  private func runSetOfSubsets(
    _ picks: Value, _ size: Value, _ set: Value, seed: Int
  ) throws -> Value {
    .object(try getRandomSetOfSubsets(ValueArray([picks, size, set]), createRuntime(true, seed)))
  }

  func testJavaRandomMatchesReferenceSequence() {
    let random = JavaRandom(0)
    XCTAssertEqual(random.nextDouble(), 0.730967787376657, accuracy: 1e-15)
    XCTAssertEqual(random.nextInt(10), 9)

    random.setSeed(42)
    XCTAssertEqual(random.nextInt(5), 0)
    XCTAssertEqual(nextPrime(random), 1_278_131)
  }

  func testRandomSubsetMatchesTlcLcgSequence() throws {
    let set = try makeSet([.number(1), .number(2), .number(3), .number(4), .number(5)])
    let result = try runSubset(.number(3), set, seed: 42)
    XCTAssertEqual(integerElements(result), [3, 5, 4])

    let full = try runSubset(.number(5), set, seed: 42)
    XCTAssertEqual(integerElements(full), [3, 5, 4, 2, 1])
  }

  func testRandomSubsetEdgesAndDeterminism() throws {
    let set = try makeSet([.number(1), .number(2), .number(3), .number(4)])
    let emptyCount = try runSubset(.number(0), set, seed: 7)
    XCTAssertTrue(try isEqualLikeTlc(emptyCount, .object(emptySet)))
    XCTAssertEqual(integerElements(emptyCount), [])

    let fromEmpty = try runSubset(.number(2), .object(emptySet), seed: 7)
    XCTAssertTrue(try isEqualLikeTlc(fromEmpty, .object(emptySet)))

    let first = try runSubset(.number(4), set, seed: 7)
    XCTAssertEqual(integerElements(first).sorted(), [1, 2, 3, 4])
    let second = try runSubset(.number(4), set, seed: 7)
    XCTAssertEqual(integerElements(first), integerElements(second))
  }

  func testRandomSubsetErrors() throws {
    let set = try makeSet([.number(1), .number(2), .number(3)])
    assertError(
      try self.runSubset(.boolean(true), set, seed: 1),
      code: 2169, containing: "RandomSubset")
    assertError(
      try self.runSubset(.number(-1), set, seed: 1),
      code: 2169, containing: "nonnegative integer")
    assertError(
      try self.runSubset(.number(2), .object(InfiniteSetValue(.nat)), seed: 1),
      code: 2169, containing: "a finite set")
  }

  func testRandomSetOfSubsetsMatchesReference() throws {
    let set = try makeSet([.number(1), .number(2), .number(3), .number(4)])
    let result = try runSetOfSubsets(.number(3), .number(2), set, seed: 7)
    let expected = try makeSet([
      try makeSet([.number(3)]),
      try makeSet([.number(2), .number(3)]),
      try makeSet([.number(1)]),
    ])
    XCTAssertTrue(try isEqualLikeTlc(result, expected))

    let more = try runSetOfSubsets(.number(4), .number(2), set, seed: 7)
    let expectedMore = try makeSet([
      try makeSet([.number(3)]),
      try makeSet([.number(2), .number(3)]),
      try makeSet([.number(1)]),
      try makeSet([.number(2), .number(3), .number(4)]),
    ])
    XCTAssertTrue(try isEqualLikeTlc(more, expectedMore))
  }

  func testRandomSetOfSubsetsEdges() throws {
    let set = try makeSet([.number(1), .number(2), .number(3), .number(4)])
    let emptyPicks = try runSetOfSubsets(.number(0), .number(2), set, seed: 7)
    XCTAssertTrue(try isEqualLikeTlc(emptyPicks, .object(emptySet)))

    let zeroProbability = try runSetOfSubsets(.number(3), .number(0), set, seed: 7)
    XCTAssertTrue(try isEqualLikeTlc(zeroProbability, try makeSet([.object(emptySet)])))

    let duplicates = try runSetOfSubsets(.number(8), .number(0), set, seed: 7)
    XCTAssertTrue(try isEqualLikeTlc(duplicates, try makeSet([.object(emptySet)])))

    let emptyBase = try runSetOfSubsets(.number(1), .number(0), .object(emptySet), seed: 7)
    XCTAssertTrue(try isEqualLikeTlc(emptyBase, try makeSet([.object(emptySet)])))

    let maxPicks = try runSetOfSubsets(.number(16), .number(1), set, seed: 7)
    guard case .object(let maxObject) = maxPicks, maxObject.kind == .set else {
      return XCTFail("expected a set")
    }
    XCTAssertLessThanOrEqual(maxObject.asSet.elements.length, 16)
  }

  func testRandomSetOfSubsetsErrors() throws {
    let set = try makeSet([.number(1), .number(2), .number(3), .number(4)])
    assertError(
      try self.runSetOfSubsets(.number(-1), .number(2), set, seed: 1),
      code: 2169, containing: "nonnegative integer")
    assertError(
      try self.runSetOfSubsets(.number(1), .number(-1), set, seed: 1),
      code: 2169, containing: "nonnegative integer")
    assertError(
      try self.runSetOfSubsets(.number(1), .number(5), set, seed: 1),
      code: 2169, containing: "0..Cardinality(S)")
    assertError(
      try self.runSetOfSubsets(.number(17), .number(1), set, seed: 1),
      code: 2169, containing: "2^4")
    assertError(
      try self.runSetOfSubsets(.number(1), .number(0), .object(InfiniteSetValue(.nat)), seed: 1),
      code: 2169, containing: "finite set")
  }

  func testRandomElementMatchesReference() throws {
    let interval = Value.object(IntervalValue(1, 1000))
    XCTAssertTrue(
      try isEqualLikeTlc(try getRandomElement(interval, JavaRandom(7)), .number(731)))

    let set = try makeSet([.number(10), .number(20), .number(30)])
    XCTAssertTrue(
      try isEqualLikeTlc(try getRandomElement(set, JavaRandom(11)), .number(30)))

    assertError(
      try getRandomElement(.number(5), JavaRandom(1)),
      code: 2176, containing: "RandomElement")
    assertError(
      try getRandomElement(.object(emptySet), JavaRandom(1)),
      code: nil, containing: "Index 0 out of bounds for length 0")
    assertError(
      try getRandomElement(.object(IntervalValue(1, 0)), JavaRandom(1)),
      code: nil, containing: "out-of-bounds element from the interval value")
  }

  func testRandomElementCartesianProducts() throws {
    let functionSet = try createFunctionSet(
      .object(IntervalValue(1, 2)),
      try makeSet([.number(3), .number(4)]),
      nil)
    let function = try getRandomElement(.object(functionSet), JavaRandom(3))
    let expectedFunction = Value.object(
      createSortedFunction(
        ValueArray([.number(1), .number(2)]),
        ValueArray([.number(4), .number(3)])))
    XCTAssertTrue(try isEqualLikeTlc(function, expectedFunction))

    let tupleSet = try createProductSet(
      ValueArray([
        try makeSet([.number(1), .number(2)]),
        try makeSet([.number(3), .number(4), .number(5)]),
      ]),
      nil)
    let tuple = try getRandomElement(.object(tupleSet), JavaRandom(3))
    XCTAssertTrue(
      try isEqualLikeTlc(tuple, .object(createTuple(ValueArray([.number(2), .number(3)])))))

    let first = rankString(TlaString.get("a"))
    let second = rankString(TlaString.get("b"))
    let recordSet = try createRecordSet(
      [first, second],
      ValueArray([
        try makeSet([.number(1), .number(2)]),
        try makeSet([.number(10), .number(20)]),
      ]),
      nil)
    let record = try getRandomElement(.object(recordSet), JavaRandom(3))
    let expectedRecord = Value.object(
      try createTlcRecord([(first, .number(2)), (second, .number(10))]))
    XCTAssertTrue(try isEqualLikeTlc(record, expectedRecord))
  }

  func testRandomElementRepeatsDrawsForEachRequest() throws {
    let set = try makeSet([.number(1), .number(2), .number(3), .number(4), .number(5)])
    let random = JavaRandom(3)
    var picks: [Int] = []
    for _ in 0..<4 {
      let value = try getRandomElement(set, random)
      guard case .number(let number) = value else {
        return XCTFail("expected an integer")
      }
      picks.append(number)
    }
    XCTAssertEqual(picks, [4, 1, 1, 4])
  }

  func testStandardModulesDispatchSeededRandomization() throws {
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
      var options = CheckOptions(source: .text(source), config: .text("INIT Init\nNEXT Next"))
      options.seed = seed
      options.onPrint = { output += $0 }
      let result = try checkSequentially(options, 0, Clock { 0 })
      XCTAssertEqual(result.status, .success, output)
      XCTAssertTrue(output.contains("<<{1, 3, 5}, {{2}, {1, 2}}, 591>>"), output)
    }

    var other = ""
    let source42 = """
      ---- MODULE Seed42 ----
      EXTENDS Integers, Randomization, TLC
      VARIABLE x
      Init == x = 0
      Next == UNCHANGED x
      ASSUME PrintT(RandomSubset(3, 1..5))
      ====
      """
    var options = CheckOptions(source: .text(source42), config: .text("INIT Init\nNEXT Next"))
    options.seed = 42
    options.onPrint = { other += $0 }
    let result = try checkSequentially(options, 0, Clock { 0 })
    XCTAssertEqual(result.status, .success, other)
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
    let outerRuntime = createRuntime(true, 0)
    let outerRandom = try outerRuntime.getRandom()
    var options = CheckOptions(source: .text(outerSource), config: .text(""))
    options.onPrint = { output += $0 }
    options.loadModule = { _ in nil }
    let first = try getRandomElement(.object(IntervalValue(1, 1000)), outerRandom)
    let result = try checkSequentially(options, 0, Clock { 0 })
    XCTAssertEqual(result.status, .success, output)
    var innerOutput = ""
    var innerOptions = CheckOptions(
      source: .text(innerSource), config: .text("INIT Init\nNEXT Next"))
    innerOptions.seed = 0
    innerOptions.onPrint = { innerOutput += $0 }
    let inner = try checkSequentially(innerOptions, 0, Clock { 0 })
    XCTAssertEqual(inner.status, .success, innerOutput)
    XCTAssertTrue(innerOutput.contains("731"), innerOutput)
    let second = try getRandomElement(.object(IntervalValue(1, 1000)), outerRandom)
    outerPicks = [first, second]
    let reference = JavaRandom(0)
    let expected = try [
      getRandomElement(.object(IntervalValue(1, 1000)), reference),
      getRandomElement(.object(IntervalValue(1, 1000)), reference),
    ]
    XCTAssertEqual(outerPicks.count, 2)
    for (actual, expectedValue) in zip(outerPicks, expected) {
      XCTAssertTrue(try isEqualLikeTlc(actual, expectedValue))
    }
  }
}
