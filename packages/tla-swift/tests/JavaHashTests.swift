import XCTest
@testable import TLA

final class JavaHashTests: XCTestCase {
  private let names = [
    "a", "b", "c", "x", "y", "z", "Foo", "Bar", "Baz", "CONSTANT", "VARIABLE", "Init", "Next",
    "Spec", "state", "action", "temporal", "levels", "hashtable", "Module1",
  ]

  func testHashCodes() {
    XCTAssertEqual(getJavaHashCode("Foo"), 70822)
    XCTAssertEqual(getJavaHashCode("Bar"), 66547)
    XCTAssertEqual(getJavaHashCode("x"), 120)
    XCTAssertEqual(getJavaHashCode("Hashtable"), -1962536096)
    XCTAssertEqual(getJavaHashCode(""), 0)
    XCTAssertEqual(getLongHash(0x1234567890abcdef), -2103469161)
    XCTAssertEqual(getLongHash(-1), 0)
    XCTAssertEqual(getHashMapCapacity(20), 32)
    XCTAssertEqual(getHashMapCapacity(11), 16)
    XCTAssertEqual(getHashMapCapacity(12), 16)
  }

  func testHashtableOrder() {
    let table = JavaHashtable<String>()
    for name in names { table.put(name, name) }
    XCTAssertEqual(
      table.values,
      [
        "Bar", "Foo", "temporal", "CONSTANT", "state", "levels", "VARIABLE", "z", "y", "x",
        "hashtable", "Spec", "action", "Module1", "Next", "c", "b", "a", "Baz", "Init",
      ])
  }

  func testHashMapOrder() {
    let order = getHashMapOrder(names, { getJavaHashCode($0) })
    let buckets = Dictionary(grouping: names, by: { getHashMapBucket(getJavaHashCode($0), 32) })
    var expected: [String] = []
    for bucket in 0..<32 {
      for name in names where buckets[bucket]?.contains(name) == true { expected.append(name) }
    }
    XCTAssertEqual(order, expected)
  }
}
