import XCTest

@testable import TLA

final class JavaHashTests: XCTestCase {
  private let names = [
    "a", "b", "c", "x", "y", "z", "Foo", "Bar", "Baz", "CONSTANT", "VARIABLE", "Init", "Next",
    "Spec", "state", "action", "temporal", "levels", "hashtable", "Module1",
  ]

  func testHashCodes() {
    XCTAssertEqual(getJavaHashCode(TlaString.get("Foo")), 70822)
    XCTAssertEqual(getJavaHashCode(TlaString.get("Bar")), 66547)
    XCTAssertEqual(getJavaHashCode(TlaString.get("x")), 120)
    XCTAssertEqual(getJavaHashCode(TlaString.get("Hashtable")), -1_962_536_096)
    XCTAssertEqual(getJavaHashCode(TlaString.get("")), 0)
    XCTAssertEqual(getLongHash(0x1234_5678_90ab_cdef), -2_103_469_161)
    XCTAssertEqual(getLongHash(-1), 0)
    XCTAssertEqual(getHashMapCapacity(20), 32)
    XCTAssertEqual(getHashMapCapacity(11), 16)
    XCTAssertEqual(getHashMapCapacity(12), 16)
  }

  func testHashtableOrder() {
    XCTAssertEqual(
      getHashtableOrder(names),
      [
        "Bar", "Foo", "temporal", "CONSTANT", "state", "levels", "VARIABLE", "z", "y", "x",
        "hashtable", "Spec", "action", "Module1", "Next", "c", "b", "a", "Baz", "Init",
      ])
  }

  func testHashMapOrder() {
    let order = getHashMapOrder(names, { getJavaHashCode(TlaString.get($0)) })
    let buckets = Dictionary(
      grouping: names, by: { getHashMapBucket(getJavaHashCode(TlaString.get($0)), 32) })
    var expected: [String] = []
    for bucket in 0..<32 {
      for name in names where buckets[bucket]?.contains(name) == true { expected.append(name) }
    }
    XCTAssertEqual(order, expected)
  }
}
