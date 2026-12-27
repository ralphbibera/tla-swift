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
