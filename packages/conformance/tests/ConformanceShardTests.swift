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

  func testFixtureIncludesComeOnlyFromHeader() throws {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appendingPathComponent("Case.tla")
    try """
    (*---
    description: test
    outcome: success
    includes:
      - Included.tla
      - Included.tla
    ---*)
    ---- MODULE Case ----
    ====
    (*--- recorded
    all:
      exit: 0
    ---*)
    """.write(to: file, atomically: true, encoding: .utf8)
    try "---- MODULE Included ----\n====\n".write(
      to: directory.appendingPathComponent("Included.tla"), atomically: true, encoding: .utf8)
    try "---- MODULE Ignored ----\n====\n".write(
      to: directory.appendingPathComponent("Ignored.tla"), atomically: true, encoding: .utf8)
    let replay = try XCTUnwrap(replays(in: file).first)
    XCTAssertEqual(replay.includes, ["Included.tla"])
  }
}
