import XCTest
@testable import TLA

final class OcamlTests: XCTestCase {
  func testNumbersAndBigInts() {
    XCTAssertLessThan(compareValues(.number(1), .number(2)), 0)
    XCTAssertEqual(compareValues(.number(3), .number(3)), 0)
    XCTAssertGreaterThan(compareValues(.number(4), .number(2)), 0)
    XCTAssertLessThan(compareValues(.bigint(1), .bigint(2_000_000_000_000)), 0)
    XCTAssertEqual(compareValues(.number(1), .bigint(1)), 0)
  }

  func testNamesUseUTF16Order() {
    XCTAssertEqual(compareValues(.string("a"), .string("b")), -1)
    XCTAssertEqual(compareValues(.string("alpha"), .string("alphabet")), -3)
    XCTAssertEqual(compareValues(.string("Z"), .string("a")), -1)
  }

  func testArraysCompareElementsAndLengths() {
    XCTAssertEqual(
      compareValues(.array([.number(1), .string("a")]), .array([.number(1), .string("a")])), 0)
    XCTAssertLessThan(
      compareValues(.array([.number(1), .string("a")]), .array([.number(1), .string("b")])), 0)
    XCTAssertLessThan(
      compareValues(.array([.number(1)]), .array([.number(1), .number(2)])), 0)
    XCTAssertGreaterThan(
      compareValues(.array([.number(1), .number(2)]), .array([.number(1)])), 0)
  }
}
