import Foundation
import XCTest

@testable import TLA

/// A rule that changes the state would hide what it should find.
final class SilRuleWriteTests: XCTestCase {
  private func check(_ source: String) throws -> CheckResult {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).swift")
    try source.write(to: file, atomically: true, encoding: .utf8)
    defer { do { try FileManager.default.removeItem(at: file) } catch { XCTFail("\(error)") } }
    let model = try compileSil([file.path], calls: 3)
    var options = CheckOptions(source: .text(model.module), config: .text(model.config))
    options.allowsWideIntegers = true
    options.loadModule = { model.modules[$0] }
    return try checkSilSearch(
      options, model: model, check: parallelCheck, bounded: { _ in })
  }

  private func assertRefused(_ source: String, _ name: String, line: UInt = #line) {
    XCTAssertThrowsError(try check(source), source, line: line) {
      XCTAssertTrue(
        "\($0)".contains("may only read the state") && "\($0)".contains(name), "\($0)", line: line)
    }
  }

  private let counter = """
    nonisolated(unsafe) var count = 0
    func up() { if count < 2 { count += 1 } }
    private func reset() { count = 0 }
    private func clear(_ n: inout Int) { n = 0 }
    enum Shared { nonisolated(unsafe) static var hits = 0 }
    struct Tool {
      func reset() { count = 0 }
      var value: Int { get { count = 0; return 1 } nonmutating set { count = newValue } }
    }

    """

  func testARuleThatChangesAGlobalIsRefused() {
    for body in [
      "count = 0; return true", "reset(); return true", "clear(&count); return true",
      "[1].forEach { _ in count = 0 }; return true", "Tool().reset(); return true",
      "return Tool().value == 1", "Tool().value = 3; return true",
      "defer { count = 0 }; return count < 9", "swap(&count, &Shared.hits); return true",
      "let set = { count = 0 }; set(); return true",
    ] {
      assertRefused(
        counter + "/// @always\nfunc small() -> Bool { \(body) }", "small() changes count")
    }
    assertRefused(
      counter + "/// @always\nfunc small() -> Bool { Shared.hits += 1; return true }", "hits")
  }

  func testAChangeThatTheRuleReachesIndirectlyIsRefused() {
    for (declared, body) in [
      (
        "class Base { func zero() {} }\nfinal class Head: Base { override func zero() { count = 0 } }\nprivate let base: Base = Head()",
        "base.zero(); return true"
      ),
      ("private final class Drop { deinit { count = 0 } }", "_ = Drop(); return true"),
      (
        "protocol Zeroing { func zero() }\nprivate struct Kind: Zeroing { func zero() { count = 0 } }\nprivate let any: any Zeroing = Kind()",
        "any.zero(); return true"
      ),
      (
        "private struct Same: Equatable { static func == (a: Same, b: Same) -> Bool { count = 0; return true } }",
        "return Same() == Same()"
      ),
      ("private func zero(_ n: Int = { count = 0; return 1 }()) -> Bool { true }", "return zero()"),
    ] {
      assertRefused(
        counter + "\(declared)\n/// @always\nfunc small() -> Bool { \(body) }",
        "small() changes count")
    }
  }

  func testARuleThatChangesAnElementOrTheStepIsRefused() {
    assertRefused(
      """
      final class Item { var isDone = false }
      let items = [Item()]
      func finish() { items[0].isDone = true }
      /// @always
      func done() -> Bool { items.allSatisfy { $0.isDone = true; return $0.isDone } }
      """, "done() changes Item.isDone")
    assertRefused(
      counter + "/// @always\nfunc grows(before: (count: Int)) -> Bool { count += 1; return true }",
      "changes count")
  }

  func testARuleThatChangesAnObjectBehindAnotherTypeIsRefused() {
    assertRefused(
      """
      protocol Zeroing: AnyObject { func zero() }
      final class Item: Zeroing { private(set) var n = 0; func zero() { n = 0 }; func up() { n = 1 } }
      private let item = Item()
      private let other: any Zeroing = item
      func go() { item.up() }
      /// @always
      func low() -> Bool { other.zero(); return true }
      """, "low() changes Item.n")
    assertRefused(
      """
      class Base { func zero() {} }
      final class Head: Base { var n = 0; override func zero() { n = 0 } }
      private let head = Head()
      private let base: Base = head
      func go() { if head.n < 2 { head.n += 1 } }
      /// @always
      func low() -> Bool { base.zero(); return true }
      """, "low() changes Head.n")
  }

  func testEveryKindOfRuleIsRefused() {
    let rule = "func low() -> Bool { count = 0; return true }"
    let good = "\n/// @always\nfunc fine() -> Bool { count < 9 }"
    for tag in ["constraint", "eventually", "alwaysEventually", "eventuallyAlways"] {
      assertRefused(counter + "/// @\(tag)\n\(rule)\(good)", "low() changes count")
    }
    assertRefused(
      counter + "/// @view\nfunc low() -> Int { count = 0; return 1 }\(good)", "low() changes count"
    )
    assertRefused(
      counter + "/// @leadsTo low\nfunc first() -> Bool { count == 1 }\n\(rule)",
      "low() changes count")
    assertRefused(
      counter
        + "/// @contract up\nfunc low(before: (count: Int)) -> Bool { count = 0; return before.count >= 0 }",
      "changes count")
    assertRefused(
      counter
        + "func double(_ n: Int) -> Int { n * 2 }\n/// @always\nfunc low(_ n: Int) -> Bool { count = 0; return double(n) == n + n }",
      "changes count")
  }

  private let till = """
    final class Till {
      fileprivate(set) var cash = 0
      init() {}
      init(copying other: Till) { cash = other.cash }
      func add() { if cash < 2 { cash += 1 } }
      func empty() { cash = 0 }
    }

    """

  func testARuleThatChangesAnObjectIsRefused() throws {
    for body in [
      "till.cash = 0; return true", "till.empty(); return true",
      "[till].forEach { $0.empty() }; return true",
    ] {
      assertRefused(till + "/// @always\nfunc low(_ till: Till) -> Bool { \(body) }", "Till.cash")
    }
    assertRefused(
      till + """
        let shared = Till()
        func sell() { shared.add() }
        /// @always
        func low() -> Bool { shared.empty(); return true }
        """, "low() changes Till.cash")
    assertRefused(
      till + """
        struct Shop { private let till = Till(); private(set) var n = 0; init() {}
          mutating func sell() { n += 1; till.add() }
          func empty() { till.empty() } }
        /// @always
        func low(_ shop: Shop) -> Bool { shop.empty(); return true }
        """, "changes Till.cash")
  }

  func testARuleThatMayChangeEitherObjectIsComparedInEachState() throws {
    let copy =
      till + """
        /// @always
        func low(_ till: Till) -> Bool {
          let copy = Till(copying: till)
          TARGET.add()
          return copy.cash >= till.cash
        }
        """
    XCTAssertEqual(
      try check(copy.replacingOccurrences(of: "TARGET", with: "copy")).status, .success)
    let result = try check(copy.replacingOccurrences(of: "TARGET", with: "till"))
    XCTAssertNotEqual(result.status, .success)
    XCTAssertTrue(
      result.failure?.message.contains("may only read the state, and low(_:) changes a Till")
        == true,
      result.failure?.message ?? "")
  }

  func testARuleMayFillWhatItMade() throws {
    for body in [
      "var n = count; n += 1; clear(&n); return n == 0",
      "var all: [Int] = []; for i in 0..<3 { all.append(i) }; return all.count == 3",
      "var sum = 0; [1, 2].forEach { sum += $0 }; return sum == 3",
      "let bag = Bag(); bag.n = count; return bag.n == count",
    ] {
      XCTAssertEqual(
        try check(
          counter + "final class Bag { var n = 0 }\n/// @always\nfunc low() -> Bool { \(body) }"
        ).status, .success, body)
    }
    let value = """
      struct Count { private(set) var n = 0; init() {}; mutating func up() { if n < 2 { n += 1 } } }
      /// @always
      func low(_ count: Count) -> Bool { var next = count; next.up(); return next.n >= count.n }
      """
    XCTAssertEqual(try check(value).status, .success)
    let lazy = """
      final class Page {
        private(set) var n = 0
        private(set) lazy var limit: Int = 3
        init() {}
        func up() { if n < 2 { n += 1 } }
      }
      /// @always
      func low(_ page: Page) -> Bool { page.n < page.limit }
      """
    XCTAssertEqual(try check(lazy).status, .success)
  }

  func testARuleThatDropsAnObjectWhoseDeinitWritesIsRefused() {
    for (declared, made) in [
      ("final class Bag { deinit { count += 1 } }", "Bag()"),
      ("final class Bag<T> { deinit { count += 1 } }", "Bag<Int>()"),
      ("struct Shop<T> { final class Bag { deinit { count += 1 } } }", "Shop<Int>.Bag()"),
      ("class Base { deinit { count += 1 } }\nfinal class Bag<T>: Base {}", "Bag<Int>()"),
    ] {
      assertRefused(
        counter + declared
          + "\n/// @always\nfunc small() -> Bool { _ = \(made); return count < 9 }",
        "small() changes count")
    }
  }

  func testALoopInvariantThatChangesTheStateIsRefused() throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).swift")
    try """
    nonisolated(unsafe) var seen = 0
    func sum(_ n: Int) -> Int { var i = 0; while i < n { i += 1 }; return i }
    /// @loopInvariant sum
    func inside(_ i: Int, _ n: Int) -> Bool { seen = 0; return i >= 0 }
    /// @contract sum
    func isNatural(_ n: Int, _ result: Int) -> Bool { result >= 0 }
    """.write(to: file, atomically: true, encoding: .utf8)
    defer { do { try FileManager.default.removeItem(at: file) } catch { XCTFail("\(error)") } }
    XCTAssertThrowsError(try makeSilProof([file.path], name: "Sum")) {
      XCTAssertTrue("\($0)".contains("inside(_:_:) changes seen"), "\($0)")
    }
  }
}
