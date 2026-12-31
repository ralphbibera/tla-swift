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
    func stuck() -> Never { while true {} }
    func hangLater(_ x: Int) -> Int { if x < 0 { stuck() }; return x }
    func say(_ x: Int) -> Int { if x < 0 { print(x); fatalError("no") }; return x }
    func asserted(_ x: Int) -> Int { assert(x >= 0); return x }
    func rare(_ x: Int) -> Int { x > 5000 && x < 5010 && x % 9 == 4 ? 1 : 0 }
    func never(_ x: Int) -> Int { 0 }
    enum Step { case idle, pay(Int), done(id: Int, ok: Bool) }
    struct Bill: Error { var cost: Int? }
    struct Queue { var items: [Int]; var name: Int? }
    func last(_ a: [Int]) -> Int? { a.last }
    func lastByIndex(_ a: [Int]) -> Int? { a.isEmpty ? nil : a[a.count - 1] }
    func firstOf(_ a: [Int]) -> Int? { a.first }
    func plus(_ a: [Int], _ n: Int) -> [Int] { a + [n] }
    func appended(_ a: [Int], _ n: Int) -> [Int] { var b = a; b.append(n); return b }
    func prepended(_ a: [Int], _ n: Int) -> [Int] { [n] + a }
    func allPositive(_ a: [Int]) -> Bool { a.allSatisfy { $0 > 0 } }
    func noneLow(_ a: [Int]) -> Bool { !a.contains { $0 <= 0 } }
    func noneNegative(_ a: [Int]) -> Bool { !a.contains { $0 < 0 } }
    func at(_ a: [Int], _ i: Int) -> Int { a[i] }
    func atChecked(_ a: [Int], _ i: Int) -> Int { precondition(i >= 0 && i < a.count); return a[i] }
    func raiseItem(_ q: Queue, _ i: Int) -> Queue { var r = q; r.items[i] += 1; r.name = nil; return r }
    func raiseCopy(_ q: Queue, _ i: Int) -> Queue { var c = q.items; c[i] = c[i] + 1; return Queue(items: c, name: nil) }
    func raiseKeep(_ q: Queue, _ i: Int) -> Queue { var c = q.items; c[i] = c[i] + 1; return Queue(items: c, name: q.name) }
    func putTwo(_ a: [Int], _ i: Int, _ j: Int) -> [Int] { var b = a; b[i] = 1; b[j] = 2; return b }
    func putOther(_ a: [Int], _ i: Int, _ j: Int) -> [Int] { var b = a; b[j] = 2; if i != j { b[i] = 1 }; return b }
    func putSwapped(_ a: [Int], _ i: Int, _ j: Int) -> [Int] { var b = a; b[j] = 2; b[i] = 1; return b }
    func orZero(_ x: Int?) -> Int { x ?? 0 }
    func orZeroLong(_ x: Int?) -> Int { if let x { return x }; return 0 }
    func forced(_ x: Int?) -> Int { x! }
    func forcedLong(_ x: Int?) -> Int { guard let x else { fatalError() }; return x }
    func finish(_ s: Step) -> Step { if case .pay(let n) = s { return .done(id: n, ok: true) }; return s }
    func finishAll(_ s: Step) -> Step { switch s { case .pay(let n): .done(id: n, ok: true); default: s } }
    func finishMost(_ s: Step) -> Step { switch s { case .pay(let n): .done(id: n, ok: n != 99); default: s } }
    func bill(_ x: Int?) throws -> Int { if let x, x <= 9 { return x }; throw Bill(cost: x) }
    func billLong(_ x: Int?) throws -> Int { guard let x else { throw Bill(cost: nil) }; if x > 9 { throw Bill(cost: x) }; return x }
    func billNil(_ x: Int?) throws -> Int { if let x, x <= 9 { return x }; throw Bill(cost: nil) }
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
      ("pick", "pickOrCrash"), ("orZero", "forced"), ("finish", "finishMost"),
      ("bill", "billNil"), ("last", "firstOf"), ("plus", "prepended"),
      ("allPositive", "noneNegative"), ("raiseItem", "raiseKeep"), ("putTwo", "putSwapped"),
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
      ("orZero", "orZeroLong"), ("forced", "forcedLong"), ("finish", "finishAll"),
      ("bill", "billLong"), ("last", "lastByIndex"), ("plus", "appended"),
      ("allPositive", "noneLow"), ("at", "atChecked"), ("raiseItem", "raiseCopy"),
      ("putTwo", "putOther"),
    ] {
      XCTAssertEqual(try compare(left, right), 0, "\(left) \(right)")
    }
  }

  /// A comparison that can't see everything a function does must not call two functions the same.
  func testWhatItCanNotTell() throws {
    for (left, right) in [
      ("crashOrPick", "quit"), ("crashOrPick", "hang"), ("crashOrPick", "hangLater"),
      ("crashOrPick", "say"),
      ("crashOrPick", "asserted"), ("below", "double"),
    ] {
      XCTAssertEqual(try compare(left, right), 75, "\(left) \(right)")
    }
  }
}
