import XCTest

@testable import conformance

final class ConformanceShardTests: XCTestCase {
  func testShardSplitsSortedPositions() throws {
    let shard = try XCTUnwrap(Shard("2/3"))
    XCTAssertEqual((0..<8).filter(shard.includes), [1, 4, 7])
    XCTAssertNil(Shard("0/3"))
    XCTAssertNil(Shard("4/3"))
    XCTAssertNil(Shard("1/0"))
    XCTAssertNil(Shard("1/2/3"))
    XCTAssertNil(Shard("a/b"))
  }

  func testShardsCoverEachPositionExactlyOnce() throws {
    for position in 0..<17 {
      let matching = try (1...4).filter { index in
        try XCTUnwrap(Shard("\(index)/4")).includes(position)
      }
      XCTAssertEqual(matching, [position % 4 + 1])
    }
  }
}
