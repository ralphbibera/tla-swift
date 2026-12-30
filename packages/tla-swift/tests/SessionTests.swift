import XCTest

@testable import TLA

final class SessionTests: XCTestCase {
  func testModelValueLimitIsLocalToEachCheck() throws {
    _ = resetStringOrder()
    for index in 0..<maximumModelValues { _ = try createModelValue("v\(index)") }
    XCTAssertNoThrow(try createModelValue("v0"))
    XCTAssertThrowsError(try createModelValue("next"))
    _ = resetStringOrder()
    XCTAssertNoThrow(try createModelValue("next"))
  }

  func testResetStringOrderStartsFreshRanking() {
    _ = resetStringOrder()
    let first = rankString(TlaString.get("first"))
    let second = rankString(TlaString.get("second"))
    XCTAssertLessThan(compareStrings(first, second), 0)
    _ = resetStringOrder()
    let reorderedSecond = rankString(TlaString.get("second"))
    let reorderedFirst = rankString(TlaString.get("first"))
    XCTAssertLessThan(compareStrings(reorderedSecond, reorderedFirst), 0)
    XCTAssertTrue(first === TlaString.get("first"))
  }
}
