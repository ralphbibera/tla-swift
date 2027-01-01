import Foundation
import XCTest

@testable import TLA

/// Types whose values can hold values of the same type.
final class SilRecursiveTests: XCTestCase {
  private func check(
    _ source: String, calls: Int? = nil
  ) throws -> (result: CheckResult, notes: [String]) {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).swift")
    try source.write(to: file, atomically: true, encoding: .utf8)
    defer { do { try FileManager.default.removeItem(at: file) } catch { XCTFail("\(error)") } }
    let model = try compileSil([file.path], calls: calls)
    var options = CheckOptions(source: .text(model.module), config: .text(model.config))
    options.allowsWideIntegers = true
    options.loadModule = { model.modules[$0] }
    let result = try checkSilSearch(
      options, narrowed: model.narrowed.first, strict: model.strict.first, check: parallelCheck,
      bounded: { _ in })
    return (result, model.notes)
  }

  private let expression = """
    indirect enum Expr: Equatable {
      case number(Int), sum(Expr, Expr), negated(Expr)
      var value: Int {
        switch self {
        case .number(let n): return n
        case let .sum(a, b): return a.value + b.value
        case .negated(let e): return -e.value
        }
      }
      var simple: Expr {
        switch self {
        case .negated(.negated(let e)): return RESULT
        case let .sum(a, b): return .sum(a.simple, b.simple)
        case .negated(let e): return .negated(e.simple)
        default: return self
        }
      }
    }
    /// @always
    func keepsValue(_ e: Expr) -> Bool { e.simple.value == e.value }
    """

  func testRulesTakeTrees() throws {
    let good = try check(expression.replacingOccurrences(of: "RESULT", with: "e.simple"))
    XCTAssertEqual(good.result.status, .success)
    XCTAssertTrue(
      good.notes.contains {
        $0.hasPrefix("NOT COVERED by this result: other values of keepsValue(_:), tried with Expr ")
      }, "\(good.notes)")
    let bad = try check(expression.replacingOccurrences(of: "RESULT", with: ".negated(e)"))
    XCTAssertEqual(bad.result.violation?.name, "keepsValue")
  }

  func testStatesAndArgumentsAreTrees() throws {
    let source = """
      indirect enum Tree {
        case leaf, node(Tree, Int, Tree)
        func has(_ x: Int) -> Bool {
          guard case let .node(l, v, r) = self else { return false }
          return v == x || l.has(x) || r.has(x)
        }
        func adding(_ x: Int) -> Tree {
          guard case let .node(l, v, r) = self else { return .node(.leaf, x, .leaf) }
          return x < v ? .node(l.adding(x), v, r) : .node(SIDE, v, r.adding(x))
        }
        var count: Int { if case let .node(l, _, r) = self { return l.count + 1 + r.count }; return 0 }
      }
      struct Bag {
        private var tree = Tree.leaf
        private(set) var count = 0
        mutating func add(_ x: Int) { if !tree.has(x) { tree = tree.adding(x); count += 1 } }
        var isWhole: Bool { tree.count == count }
      }
      /// @always
      func valid(_ bag: Bag) -> Bool { bag.isWhole }
      """
    XCTAssertEqual(
      try check(source.replacingOccurrences(of: "SIDE", with: "l"), calls: 4).result.status,
      .success)
    XCTAssertEqual(
      try check(source.replacingOccurrences(of: "SIDE", with: ".leaf"), calls: 4).result.violation?
        .name, "valid")
    let argument = """
      enum JSON { case null, list([JSON]), object([String: JSON])
        var depth: Int {
          switch self {
          case .null: return 0
          case .list(let all): return 1 + (all.map(\\.depth).max() ?? 0)
          case .object(let all): return 1 + (all.values.map(\\.depth).max() ?? 0)
          }
        }
      }
      var deepest = 0
      func read(_ json: JSON) { deepest = max(deepest, json.depth) }
      /// @always
      func valid() -> Bool { deepest < LIMIT }
      """
    XCTAssertEqual(
      try check(argument.replacingOccurrences(of: "LIMIT", with: "3")).result.violation?.name,
      "valid")
    XCTAssertEqual(
      try check(argument.replacingOccurrences(of: "LIMIT", with: "4")).result.status, .success)
  }

  func testRecursionWithoutAnEndIsNoPass() throws {
    let source = """
      indirect enum Chain {
        case end, link(Chain)
        var length: Int { switch self { case .end: return END; case .link(let next): return 1 + next.length } }
      }
      /// @always
      func valid(_ chain: Chain) -> Bool { chain.length < 9 }
      """
    XCTAssertEqual(
      try check(source.replacingOccurrences(of: "END", with: "0")).result.status, .success)
    let endless = try check(source.replacingOccurrences(of: "END", with: "length + 1")).result
    XCTAssertEqual(endless.status, .error)
    XCTAssertEqual(endless.failure?.message.contains("StackOverflow"), true)
  }
}
