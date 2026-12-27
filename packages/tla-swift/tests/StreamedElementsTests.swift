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
