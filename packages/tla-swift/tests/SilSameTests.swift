import Foundation
import XCTest

@testable import TLA

final class SilSameTests: XCTestCase {
  func testComparison() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { do { try FileManager.default.removeItem(at: directory) } catch { XCTFail("\(error)") } }
    let first = directory.appendingPathComponent("a.swift")
    let second = directory.appendingPathComponent("b.swift")
    let source = """
      enum Color { case red, blue }
      struct Flags { let on: Bool; let color: Color }
      func f(_ x: Flags) -> Bool { x.on && x.color == .red }
      func below(_ x: Int) -> Bool { x < 1000000 }
      func guarded(_ x: Int) -> Bool { precondition(x != 0); return x < 1000000 }
      """
    try Data(source.utf8).write(to: first)
    try Data(
      source.replacingOccurrences(of: "x.on && x.color == .red", with: "x.color == .red && x.on")
        .replacingOccurrences(of: "< 1000000", with: "<= 1000000").utf8
    ).write(to: second)
    XCTAssertEqual(runSame(["\(first.path):f", "\(second.path):f"]), 0)
    XCTAssertEqual(runSame(["\(first.path):below", "\(second.path):below"]), 12)
    XCTAssertEqual(runSame(["\(first.path):below", "\(first.path):guarded"]), 12)
    XCTAssertEqual(runSame(["\(first.path):below", "\(first.path):below"]), 75)
    XCTAssertEqual(runSame(["\(first.path):missing", "\(first.path):below"]), 255)
  }
}
