import Foundation
import XCTest

@testable import TLA

final class SilInheritanceTests: XCTestCase {
  private func check(_ source: String) throws -> (result: CheckResult, notes: [String]) {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).swift")
    try source.write(to: file, atomically: true, encoding: .utf8)
    defer { do { try FileManager.default.removeItem(at: file) } catch { XCTFail("\(error)") } }
    var found: (result: CheckResult, notes: [String])?
    for one in try compileSilGroups([file.path], calls: 4) {
      var options = CheckOptions(source: .text(one.module), config: .text(one.config))
      options.allowsWideIntegers = true
      options.loadModule = { one.modules[$0] }
      var last = one
      let result = try checkSilSearch(
        options, narrowed: one.narrowed.first, strict: one.strict.first, check: parallelCheck,
        isRestarting: { next, _ in last = next },
        bounded: { _ in })
      if result.status != .success { return (result, last.notes) }
      found = found ?? (result, last.notes)
    }
    return try XCTUnwrap(found)
  }

  private func violates(_ source: String, line: UInt = #line) throws {
    XCTAssertEqual(try check(source).result.violation?.name, "valid", line: line)
  }

  private func passes(_ source: String, line: UInt = #line) throws {
    XCTAssertEqual(try check(source).result.status, .success, line: line)
  }

  private let account = """
    class Account {
      fileprivate(set) var cents = 2
      var limit: Int { 0 }
      func pay() { if cents > limit { take() } }
      func take() { cents -= 1 }
    }
    class Credit: Account {
      private(set) var fees = 0
      override var limit: Int { -1 }
      override func take() { super.take(); if cents < 0 { fees += 1 } }
      func waive() { fees = 0 }
    }
    final class Frozen: Account { override func take() {} }

    """

  func testEachClassRunsItsOwnOverride() throws {
    let rule = "/// @always\nfunc valid(_ a: STATE) -> Bool { RULE }"
    func program(_ state: String, _ condition: String) -> String {
      let pay = account.replacingOccurrences(
        of: "  func take() { cents", with: "  fileprivate func take() { cents"
      )
      .replacingOccurrences(of: "override func take", with: "override fileprivate func take")
      return pay
        + rule.replacingOccurrences(of: "STATE", with: state)
        .replacingOccurrences(of: "RULE", with: condition)
    }
    try passes(program("Account", "a.cents >= a.limit"))
    try violates(program("Account", "a.cents >= 0"))
    try passes(program("Credit", "a.cents >= -1 && a.fees < 2"))
    try violates(program("Credit", "a.fees < 1"))
    try passes(program("Frozen", "a.cents == 2"))
  }

  func testMethodsOfASubclassAreCalledOnItsObjects() throws {
    let source = """
      class Lamp { fileprivate(set) var level = 0; func press() { level = 1 } }
      final class Dimmer: Lamp { override func press() { level = 2 }; func dim() { level = 3 } }

      """
    let state = "/// @always\nfunc valid(_ l: Lamp) -> Bool { l.level != 3 }"
    try violates(source + state)
    try passes(source + state.replacingOccurrences(of: "3", with: "4"))
    let held = """
      struct Room { let lamp: Lamp = Dimmer(); var isOpen = false; mutating func open() { isOpen = true } }
      /// @always
      func valid(_ r: Room) -> Bool { r.lamp.level != LEVEL }
      """
    let global =
      "let lamp: Lamp = Dimmer()\n/// @always\nfunc valid() -> Bool { lamp.level != LEVEL }"
    for text in [held, global] {
      try violates(source + text.replacingOccurrences(of: "LEVEL", with: "3"))
      try violates(source + text.replacingOccurrences(of: "LEVEL", with: "2"))
      try passes(source + text.replacingOccurrences(of: "LEVEL", with: "1"))
    }
  }

  func testFunctionsTakeObjectsOfRelatedClasses() throws {
    let source = """
      class Base { fileprivate(set) var n = 0 }
      class Child: Base { fileprivate(set) var m = 0 }
      func a(_ base: Base) { base.n = 1 }
      func b(_ child: Child) { child.m = 1 }
      /// @always
      func valid(_ base: Base) -> Bool { base.n == 0 || (base as? Child)?.m != 1 }
      """
    try violates(source)
    try passes(source.replacingOccurrences(of: "base.n = 1", with: "base.n = 0"))
    try violates(
      source.replacingOccurrences(
        of: "valid(_ base: Base) -> Bool { base.n == 0",
        with: "valid(_ base: Child) -> Bool { base.n == 0"))
  }

  func testTwoMethodsWithOneNameInSilAreRefused() throws {
    let source = """
      class Base { var n = 0; func add(a: Int) -> Int { a }; func add(b: Int) -> Int { b + 1 } }
      final class Child: Base { override func add(a: Int) -> Int { a + 5 } }
      var total = 0
      func step() { let all: [Base] = [Base(), Child()]; for one in all { total = one.add(a: 0) } }
      /// @always
      func valid() -> Bool { total != 5 }
      """
    let reason = "SIL doesn't say which is called"
    XCTAssertEqual(try check(source).result.failure?.message.contains(reason), true)
    try violates(
      source.replacingOccurrences(of: "add(b: Int) -> Int { b", with: "add(b: Bool) -> Int { 0"))
  }

  func testSaysWhatItDoesNotTry() throws {
    let source = """
      final class Box { var value = 0 }
      class Base { private(set) var n: Int; init(n: Int) { self.n = 0 }; convenience init(twice: Int) { self.init(n: 0) }; func reset() { n = 0 } }
      class Child: Base { let box = Box(); deinit { print("done") } }
      func replace(_ base: inout Base) { base = Base(n: 0) }
      func list(_ all: [Base]) {}
      /// @always
      func valid(_ base: Base) -> Bool { base.n == 0 }
      """
    let run = try check(source)
    XCTAssertEqual(run.result.status, .success)
    let start = "NOT COVERED by this result: "
    for text in [
      "what Child.deinit does, because the checker never runs a deinit",
      "Child.init(twice:), which it inherits from Base",
      "replace(_:) can replace an object that has a superclass or subclasses",
      "list(_:) takes a type that holds the state: Array<Base>",
      "code outside that calls a method of the Box in Child.box",
    ] {
      XCTAssertTrue(
        run.notes.contains(start + text), "\(text)\n\(run.notes.joined(separator: "\n"))")
    }
  }

  func testAsyncOverridesRunOnTheirOwnObjects() throws {
    let source = """
      @MainActor class Base {
        fileprivate(set) var n = 0
        func up() async { let old = n; await Task.yield(); n = old == 0 ? 1 : 0 }
      }
      final class Child: Base { override func up() async { await super.up(); n = 10 } }
      /// @always
      @MainActor func valid(_ base: Base) -> Bool { base is Child || base.n < 10 }
      """
    try passes(source)
    try violates(source.replacingOccurrences(of: "base is Child || ", with: ""))
  }
}
