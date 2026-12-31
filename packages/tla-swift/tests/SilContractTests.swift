import Foundation
import XCTest

@testable import TLA

final class SilContractTests: XCTestCase {
  private func compile(_ text: String, isDeadlockChecked: Bool = false) throws -> SilModel {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).swift")
    try text.write(to: file, atomically: true, encoding: .utf8)
    defer { do { try FileManager.default.removeItem(at: file) } catch { XCTFail("\(error)") } }
    return try compileSil([file.path], calls: 3, isDeadlockChecked: isDeadlockChecked)
  }

  private func check(_ model: SilModel) throws -> CheckResult {
    var options = CheckOptions(source: .text(model.module), config: .text(model.config))
    options.allowsWideIntegers = true
    options.loadModule = { $0 == silLibraryModuleName ? silLibraryModule : nil }
    return try checkSilSearch(options, check: parallelCheck, bounded: { _ in })
  }

  private func check(_ text: String) throws -> CheckResult { try check(compile(text)) }

  /// The last state that a failed check shows, on one line.
  private func lastState(_ result: CheckResult) throws -> String {
    try formatState(XCTUnwrap(result.violation?.trace.last?.state))
      .split(whereSeparator: \.isNewline).joined(separator: " ")
  }

  private func assertRefused(
    _ text: String, _ reason: String, isDeadlockChecked: Bool = false, line: UInt = #line
  ) {
    XCTAssertThrowsError(try check(compile(text, isDeadlockChecked: isDeadlockChecked)), line: line)
    { error in
      XCTAssertTrue(describeError(error).contains(reason), describeError(error), line: line)
    }
  }

  private func describeError(_ error: any Error) -> String {
    guard let failure = error as? TlaError else { return "\(error)" }
    do { return try failure.message } catch { return "\(error)" }
  }

  private let biggest = """
    func biggest(_ a: Int, _ b: Int) -> Int { a > b ? a : a }
    /// @always
    func right(_ a: Int, _ b: Int) -> Bool { biggest(a, b) >= b }
    """

  func testLawWithoutState() throws {
    let wrong = try check(biggest)
    XCTAssertEqual(wrong.violation?.name, "right")
    XCTAssertEqual(try lastState(wrong), "tried = [right |-> [a |-> -3, b |-> -2]]")
    let model = try compile(biggest.replacingOccurrences(of: "a : a", with: "a : b"))
    let right = try check(model)
    XCTAssertEqual(right.status, .success)
    XCTAssertEqual(right.distinctStates, 50)
    XCTAssertTrue(model.notes.contains("tried: right with a: -3...3; b: -3...3"), "\(model.notes)")
    XCTAssertTrue(model.notes.contains("state: none, because no rule reads any"))
  }

  func testLawThatCrashesFails() throws {
    let source = """
      func pick(_ index: Int) -> Int { [1, 2, 3][index] }
      /// @always
      /// @range(0...3)
      func small(_ index: Int) -> Bool { pick(index) < 9 }
      """
    let result = try check(source)
    XCTAssertEqual(result.status, .error)
    XCTAssertTrue(result.failure?.message.contains("Index out of range") == true)
    XCTAssertEqual(
      try check(source.replacingOccurrences(of: "0...3", with: "0...2")).status, .success)
  }

  func testLawThatBreaksAPreconditionFails() throws {
    let source = """
      func half(_ n: Int) -> Int { precondition(n >= 0); return n / 2 }
      /// @always
      func small(_ n: Int) -> Bool { half(n) < 9 }
      """
    XCTAssertEqual(try check(source).status, .error)
  }

  func testLawThatNeverSpeaksIsRefused() {
    let guarded = biggest.replacingOccurrences(
      of: "{ biggest(a, b)", with: "{ guard a > 100 else { return true }; return biggest(a, b)")
    assertRefused(guarded, "right returns true early for everything it was tried with")
    assertRefused(
      biggest.replacingOccurrences(
        of: "{ biggest(a, b)", with: "{ a < 100 || b < 9 || biggest(a, b)"),
      "right returns true early for everything it was tried with")
  }

  func testLawSpeaksWhenItCouldRefuse() throws {
    let source = """
      func isSmall(_ n: Int) -> Bool { n < 9 }
      /// @always
      func each(_ all: [Int]) -> Bool {
        for one in all { guard isSmall(one) else { return false } }
        return true
      }
      """
    XCTAssertEqual(try check(source).status, .success)
    let wrong = source.replacingOccurrences(of: "n < 9", with: "n < 2")
    XCTAssertEqual(try check(wrong).violation?.name, "each")
  }

  func testLawAboutStructsEnumsAndConstants() throws {
    let source = """
      enum Side { case left, right }
      struct Point { let x: Int; let side: Side }
      let width = 4
      func mirror(_ p: Point) -> Point {
        Point(x: width - p.x, side: p.side == .left ? .right : .left)
      }
      /// @always
      func twice(_ p: Point) -> Bool { mirror(mirror(p)).x == p.x }
      """
    XCTAssertEqual(try check(source).status, .success)
    let wrong = try check(source.replacingOccurrences(of: "width - p.x", with: "width + p.x"))
    XCTAssertEqual(wrong.violation?.name, "twice")
  }

  func testLawBesideState() throws {
    let source = """
      struct Counter {
        private(set) var n = 0
        init() {}
        mutating func up() { if n < 2 { n += 1 } }
      }
      func double(_ x: Int) -> Int { x + x }
      /// @always
      func fine(_ counter: Counter) -> Bool { counter.n <= 2 }
      /// @always
      /// @range(4...7)
      func even(_ x: Int) -> Bool { double(x) != 14 }
      """
    let wrong = try check(source)
    XCTAssertEqual(wrong.violation?.name, "even")
    XCTAssertEqual(
      try lastState(wrong), "/\\ state = [n |-> 0] /\\ tried = [even |-> [x |-> 7]]")
    let right = source.replacingOccurrences(of: "4...7", with: "4...6")
    XCTAssertEqual(try check(right).distinctStates, 3)
    XCTAssertEqual(
      try check(right.replacingOccurrences(of: "counter.n <= 2", with: "counter.n < 2"))
        .violation?.name, "fine")
    assertRefused(right, "-checkDeadlock is not translated yet", isDeadlockChecked: true)
  }

  func testLawBesideGlobalState() throws {
    let source = """
      var n = 0
      func up() { if n < 2 { n += 1 } }
      func double(_ x: Int) -> Int { x + x }
      /// @always
      func fine() -> Bool { n <= 2 }
      /// @always
      func even(_ x: Int) -> Bool { double(x) % 2 == 0 }
      """
    XCTAssertEqual(try check(source).distinctStates, 3)
    XCTAssertEqual(
      try check(source.replacingOccurrences(of: "x + x", with: "x")).violation?.name, "even")
  }

  func testLawRefusals() {
    let throwing = biggest.replacingOccurrences(of: "-> Bool", with: "throws -> Bool")
    assertRefused(throwing, "must not be async, throw or take inout parameters")
    assertRefused(
      """
      /// @always
      func fine(_ change: (Int) -> Int, _ n: Int) -> Bool { change(n) < 9 }
      """, "fine(_:_:) takes a (Int) -> Int")
  }
}
