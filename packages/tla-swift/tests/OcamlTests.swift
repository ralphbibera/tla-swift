import XCTest

@testable import TLA

final class OcamlTests: XCTestCase {
  func testNumbersAndBigInts() {
    XCTAssertLessThan(compareValues(OcamlCompareValue.number(1), .number(2)), 0)
    XCTAssertEqual(compareValues(OcamlCompareValue.number(3), .number(3)), 0)
    XCTAssertGreaterThan(compareValues(OcamlCompareValue.number(4), .number(2)), 0)
    XCTAssertLessThan(
      compareValues(.bigint(SmtBigInteger("1")), .bigint(SmtBigInteger("2000000000000"))), 0)
    XCTAssertEqual(compareValues(OcamlCompareValue.number(1), .bigint(SmtBigInteger("1"))), 0)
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
