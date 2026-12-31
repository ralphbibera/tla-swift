import Foundation
import XCTest

@testable import TLA

final class SilSameTests: XCTestCase {
  private let source = """
    import Foundation
    enum Bad: Error { case low, high }
    struct Other: Error {}
    enum Color { case red, blue }
    struct Flags { var on: Bool; var color: Color; var count: Int }
    func both(_ x: Flags) -> Bool { x.on && x.color == .red }
    func bothSwapped(_ x: Flags) -> Bool { x.color == .red && x.on }
    func raise(_ x: Flags) -> Flags { Flags(on: !x.on, color: x.color, count: x.count + 1) }
    func raiseInPlace(_ x: Flags) -> Flags { var y = x; y.count += 1; y.on.toggle(); return y }
    func below(_ x: Int) -> Bool { x < 1000000 }
    func belowOrAt(_ x: Int) -> Bool { x <= 1000000 }
    func guarded(_ x: Int) -> Bool { precondition(x != 0); return x < 1000000 }
    func double(_ x: Int) -> Int { x + x }
    func doubleByTwo(_ x: Int) -> Int { 2 * x }
    func doubleWrapping(_ x: Int) -> Int { x &+ x }
    func pick(_ x: Int) throws -> Int { if x < 0 { throw Bad.low }; return x }
    func pickGuarded(_ x: Int) throws -> Int { guard x >= 0 else { throw Bad.low }; return x }
    func pickHigh(_ x: Int) throws -> Int { guard x >= 0 else { throw Bad.high }; return x }
    func pickOther(_ x: Int) throws -> Int { guard x >= 0 else { throw Other() }; return x }
    func pickTyped(_ x: Int) throws(Bad) -> Int { if x < 0 { throw .low }; return x }
    func pickOrCrash(_ x: Int) -> Int { try! pick(x) }
    func crashOrPick(_ x: Int) -> Int { precondition(x >= 0); return x }
    func quit(_ x: Int) -> Int { if x < 0 { exit(1) }; return x }
    func hang(_ x: Int) -> Int { if x < 0 { while true {} }; return x }
    func say(_ x: Int) -> Int { if x < 0 { print(x); fatalError("no") }; return x }
    func asserted(_ x: Int) -> Int { assert(x >= 0); return x }
    func rare(_ x: Int) -> Int { x > 5000 && x < 5010 && x % 9 == 4 ? 1 : 0 }
    func never(_ x: Int) -> Int { 0 }
    """

  private func compare(_ left: String, _ right: String) throws -> Int {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(
      UUID().uuidString + ".swift")
    defer { do { try FileManager.default.removeItem(at: file) } catch { XCTFail("\(error)") } }
    try Data(source.utf8).write(to: file)
    return runSame(["\(file.path):\(left)", "\(file.path):\(right)"])
  }

  func testDifferences() throws {
    for (left, right) in [
      ("below", "belowOrAt"), ("below", "guarded"), ("pick", "pickHigh"), ("pick", "pickOther"),
      // Only a sum near the limits of Int tells these apart.
      ("double", "doubleWrapping"),
      ("pick", "pickOrCrash"),
    ] {
      XCTAssertEqual(try compare(left, right), 12, "\(left) \(right)")
    }
    XCTAssertEqual(try compare("missing", "below"), 255)
  }

  func testProofsForEveryInput() throws {
    try requireSolver()
    for (left, right) in [
      ("both", "bothSwapped"), ("raise", "raiseInPlace"), ("double", "doubleByTwo"),
      ("pick", "pickGuarded"), ("pickOrCrash", "crashOrPick"), ("pickTyped", "pickTyped"),
    ] {
      XCTAssertEqual(try compare(left, right), 0, "\(left) \(right)")
    }
  }

  /// A comparison that can't see everything a function does must not call two functions the same.
  func testWhatItCanNotTell() throws {
    for (left, right) in [
      ("crashOrPick", "quit"), ("crashOrPick", "hang"), ("crashOrPick", "say"),
      ("crashOrPick", "asserted"), ("rare", "never"), ("below", "double"),
    ] {
      XCTAssertEqual(try compare(left, right), 75, "\(left) \(right)")
    }
  }
}
