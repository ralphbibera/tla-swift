import XCTest
@testable import TLA

final class ChiSquareTests: XCTestCase {
  func testEqualCountsAreNotRejected() throws {
    XCTAssertFalse(try ChiSquare.isChiSquareRejected([10, 10, 10], [10, 10, 10], 0.05))
  }
  func testSlightDifferenceIsNotRejected() throws {
    XCTAssertFalse(try ChiSquare.isChiSquareRejected([100, 100, 100], [102, 99, 99], 0.05))
  }
  func testLargeDifferenceIsRejected() throws {
    XCTAssertTrue(try ChiSquare.isChiSquareRejected([10, 10, 10], [30, 0, 0], 0.05))
  }
  func testInvalidAlphaIsRejected() {
    XCTAssertThrowsError(try ChiSquare.isChiSquareRejected([10, 10], [10, 10], 0))
    XCTAssertThrowsError(try ChiSquare.isChiSquareRejected([10, 10], [10, 10], 0.6))
  }
}
