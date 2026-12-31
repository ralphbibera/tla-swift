import Foundation
import XCTest

@testable import TLA

final class SilArgumentTests: XCTestCase {
  private func check(_ text: String) throws -> (result: CheckResult, notes: [String]) {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).swift")
    try text.write(to: file, atomically: true, encoding: .utf8)
    defer { do { try FileManager.default.removeItem(at: file) } catch { XCTFail("\(error)") } }
    let model = try compileSil([file.path], calls: 3)
    var options = CheckOptions(source: .text(model.module), config: .text(model.config))
    options.allowsWideIntegers = true
    options.loadModule = { model.modules[$0] }
    let start = "NOT COVERED by this result: "
    return (
      try parallelCheck(options),
      model.notes.filter { $0.hasPrefix(start) }.map { String($0.dropFirst(start.count)) }
    )
  }

  private func check(
    _ body: String, rule: String
  ) throws -> (result: CheckResult, notes: [String]) {
    try check("var n = 0\n\(body)\n/// @always\nfunc ok() -> Bool { \(rule) }\n")
  }

  func testEachKindOfClosureIsTried() throws {
    for (body, wrong) in [
      ("func f(_ g: () -> Int) { n = g() }", "n != 3"),
      ("func f(_ g: @autoclosure () -> Bool) { n = g() ? 1 : 0 }", "n != 1"),
      ("func f(_ g: (Int) -> Bool) { if g(3), !g(2) { n = 1 } }", "n != 1"),
      ("func f(_ g: (Int, String) -> Int) { n = g(0, \"a\") - g(2, \"\") }", "n != 3"),
      ("func f(_ g: (String?) -> Int?) { if g(nil) == nil, g(\"a\") != nil { n = 1 } }", "n != 1"),
      ("func f(_ g: ((Int) -> Int)?) { n = g?(1) ?? 9 }", "n != 9"),
      ("func f(_ g: ((Int) -> Int)?) { n = g?(1) ?? 9 }", "n != 3"),
      ("func f(_ g: ((Int) -> Int)?) { if let g { n = [1].map(g)[0] } }", "n != 3"),
      ("func f(_ g: (Int) throws -> Void) { do { try g(1) } catch { n = 1 } }", "n != 1"),
      ("func f(_ g: (inout Int) throws -> Void) rethrows { try g(&n) }", "n != -3"),
      ("func f(_ g: (Int) -> Int) { n = [1, 2].map { g($0) + 1 }.reduce(0, +) }", "n != 8"),
    ] {
      XCTAssertEqual(try check(body, rule: wrong).result.violation?.name, "ok", body)
      XCTAssertEqual(try check(body, rule: "n > -20").result.status, .success, body)
    }
  }

  func testAClosureGivesTheSameResultForTheSameArgument() throws {
    let source = "func f(_ g: (Int) -> Int) { n = g(1) == g(1) ? 0 : 1 }"
    XCTAssertEqual(try check(source, rule: "n == 0").result.status, .success)
  }

  func testTheClosuresThatAreTriedAreNamed() throws {
    let result = try check(
      """
      func whole(_ g: (Int) -> Bool) { if g(1) { n = 1 } }
      func some(_ g: (Int, Int) throws -> Int) rethrows { n = try g(1, 2) }
      func none(_ g: () -> Void) { g() }
      func change(_ g: (inout Int) -> Void) { g(&n) }
      """, rule: "true")
    XCTAssertEqual(
      result.notes,
      [
        "other values of whole(_:), tried with (Int) -> Bool as closures that are tables of their first argument and change nothing",
        "other values of some(_:), tried with (Int, Int) throws -> Int as closures that always return the same value or are tables of their first argument with rows for -1, 0 and 2 and results from -1, 0 and 2, and change nothing, or throw",
        "other values of none(_:), tried with () -> () as closures that change nothing",
        "other values of change(_:), tried with (inout Int) -> () as closures that always set the same value or are tables of the old value of their argument with rows for -1, 0 and 2 and results from -1, 0 and 2, and change nothing else",
      ])
  }

  func testClosuresThatNoTableStandsForAreRefusedByName() throws {
    let result = try check(
      """
      func step() { n = 1 }
      func wait(_ g: (Int) async -> Int) { n = 2 }
      func both(_ g: (inout Int) -> Bool) { if g(&n) { n = 2 } }
      func all(_ g: [(Int) -> Int]) { n = g.count }
      func sort(_ g: (Int, Int) -> Bool) { n = [2, 1].sorted(by: g)[0] }
      """, rule: "n < 2")
    XCTAssertEqual(result.result.status, .success)
    XCTAssertEqual(
      result.notes,
      [
        "both(_:) takes a closure of type (inout Int) -> Bool, and it changes an argument and takes or returns something else",
        "sort(_:): an order that code outside passes in is not translated yet",
        "wait(_:) takes a @async (Int) -> Int, and tla-swift doesn't know which values to try",
        "all(_:) takes a Array<(Int) -> Int>, and tla-swift doesn't know which values to try: a closure inside Array is not translated yet",
      ])
  }

  func testAStoredClosureIsCalledLater() throws {
    let source = """
      final class Button {
        private var onTap: ((Int) throws -> Int)?
        private(set) var taps = 0
        private(set) var isTapping = false
        init() {}
        func watch(_ action: @escaping (Int) throws -> Int) { onTap = action }
        func tap() throws { START; taps = try onTap?(taps) ?? 0; isTapping = false }
      }
      /// @always
      func ok(_ button: Button) -> Bool { !button.isTapping }
      """
    let broken = source.replacingOccurrences(of: "START", with: "isTapping = true")
    let correct = source.replacingOccurrences(
      of: "START", with: "isTapping = true; defer { isTapping = false }")
    XCTAssertEqual(try check(broken).result.violation?.trace.count, 3)
    XCTAssertEqual(try check(correct).result.status, .success)
  }
}
