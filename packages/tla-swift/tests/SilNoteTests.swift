import Foundation
import XCTest

@testable import TLA

/// What the checker says about the part of a program that it checked.
final class SilNoteTests: XCTestCase {
  private func compile(_ text: String) throws -> SilModel {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID())")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { do { try FileManager.default.removeItem(at: folder) } catch { XCTFail("\(error)") } }
    let file = folder.appendingPathComponent("Source.swift")
    try text.write(to: file, atomically: true, encoding: .utf8)
    return try compileSil([file.path], calls: 4)
  }

  private func check(_ text: String) throws -> CheckResult {
    let model = try compile(text)
    var options = CheckOptions(source: .text(model.module), config: .text(model.config))
    options.allowsWideIntegers = true
    options.loadModule = { model.modules[$0] }
    return try parallelCheck(options)
  }

  func testSkippedFunctionsAreCounted() throws {
    let source = """
      struct Count {
        private(set) var n = 0
        init() {}
        mutating func up() { if n < 3 { n += 1 } }
        func isLarge(_ than: Int) -> Bool { n > than }
        LATER
      }
      /// @always
      func ok(_ c: Count) -> Bool { c.n < 4 }
      """
    let notes = try compile(
      source.replacingOccurrences(
        of: "LATER",
        with: "mutating func add<T>(_ t: T) where T: Sequence, T.Element == Int { n = 9 }")
    ).notes
    XCTAssertEqual(
      Array(notes.dropFirst(3)),
      [
        "NOT COVERED by this result: Count.add<A>(_:) is generic in a way that is not translated yet",
        "not called because nothing in them can crash: Count.isLarge(_:)",
        "tla-swift calls 2 of the 3 functions that can make or change Count: the lines above say why it calls none of the others",
        "search: every order of up to 4 calls",
      ])
    let whole = try compile(source.replacingOccurrences(of: "LATER", with: "")).notes
    XCTAssertFalse(whole.contains { $0.contains("NOT COVERED") || $0.contains("calls 2") })
  }

  func testMethodsOfAGlobalObjectAreCalled() throws {
    let notes = try compile(
      """
      final class Ledger {
        private(set) var total = 0
        func add() { if total < 3 { total += 1 } }
        func drop() { total -= 1 }
      }
      let ledger = Ledger()
      func sell() { ledger.add() }
      /// @always
      func ok() -> Bool { ledger.total >= 0 }
      """
    ).notes
    XCTAssertTrue(
      notes.contains("actions: sell(), Ledger.add() on ledger, Ledger.drop() on ledger"),
      "\(notes)")
    XCTAssertFalse(notes.contains { $0.contains("NOT COVERED") }, "\(notes)")
  }

  func testConstraintIsNotListedAsARule() throws {
    let global = """
      var n = 0
      func up() { n += 1 }
      /// @constraint
      func small() -> Bool { n < 3 }
      """
    let notes = try compile(global + "\n/// @always\nfunc low() -> Bool { n < 5 }").notes
    XCTAssertTrue(notes.contains("rules: low"), "\(notes)")
    XCTAssertTrue(
      notes.contains(
        "constraint: small. The search stops in states where it is false, which can hide a violation"
      ), "\(notes)")
    XCTAssertTrue(
      try compile(global).notes.contains { $0.hasPrefix("rules: none, so only a crash") })
  }

  func testSearchLineDoesNotPromiseEveryState() throws {
    let notes = try compile(
      """
      var n = 0
      func up() { n += 1 }
      /// @always
      func ok() -> Bool { n >= 0 }
      """
    ).notes
    XCTAssertEqual(
      notes.last,
      "search: all reachable states, or every order of up to 4 calls if there are more than 10000")
  }

  func testLazyPropertyIsChecked() throws {
    let source = """
      struct Total {
        private(set) var n = 0
        private lazy var first: Int = n + 1
        init() {}
        mutating func go() { if n < 3 { n = first + n } }
      }
      /// @always
      func ok(_ t: Total) -> Bool { t.n <= LIMIT }
      """
    XCTAssertEqual(
      try check(source.replacingOccurrences(of: "LIMIT", with: "3")).status, .success)
    XCTAssertEqual(
      try check(source.replacingOccurrences(of: "LIMIT", with: "2")).violation?.trace.count, 4)
  }

  func testRuleInAPlainCommentIsRefused() throws {
    for comment in ["// @always", "/** @always */", "/*\n * @always\n */", "//// @always"] {
      let source = """
        var n = 0
        func up() { if n < 5 { n += 1 } }
        \(comment)
        func small() -> Bool { n < 3 }
        /// @always
        func fine() -> Bool { n >= 0 }
        """
      let line = comment.hasPrefix("/*\n") ? 4 : 3
      XCTAssertThrowsError(try compile(source), comment) {
        XCTAssertEqual(
          "\($0)",
          "Source.swift:\(line): @always works only in a comment that starts with ///, so this rule would not be checked"
        )
      }
    }
    let prose = """
      var n = 0
      // @always keep this small
      func up() { if n < 5 { n += 1 } }
      /// @always
      // The rule can have a comment.
      func fine() -> Bool { n < 5 }
      """
    XCTAssertEqual(try check(prose).violation?.name, "fine")
  }

  func testWhetherAnObjectIsSharedIsNotCovered() throws {
    let source = """
      final class Storage { var n = 0 }
      var storage = Storage()
      var counts = ["a": 1]
      private(set) var got = 0
      func use() { CODE }
      /// @always
      func isZero() -> Bool { got == 0 }
      """
    let line =
      "NOT COVERED by this result: what the code does when isKnownUniquelyReferenced or isUniqueReference returns true, because the checker takes each object as shared"
    let asking = try compile(
      source.replacingOccurrences(
        of: "CODE", with: "got = isKnownUniquelyReferenced(&storage) ? 1 : 0")
    ).notes
    XCTAssertTrue(asking.contains(line), "\(asking)")
    let pointer = try compile(
      source.replacingOccurrences(
        of: "var n = 0 }", with: "var n = 0 }\nfinal class Buffer: ManagedBuffer<Int, Int> {}"
      )
      .replacingOccurrences(
        of: "CODE",
        with:
          "var p = ManagedBufferPointer<Int, Int>(unsafeBufferObject: Buffer.create(minimumCapacity: 1) { _ in 0 }); if p.isUniqueReference() { got = 1 }"
      )
    ).notes
    XCTAssertTrue(pointer.contains(line), "\(pointer)")
    // A dictionary asks for its own storage, and does the same with each answer.
    let plain = try compile(source.replacingOccurrences(of: "CODE", with: "counts[\"b\"] = 2"))
      .notes
    XCTAssertFalse(plain.contains(line), "\(plain)")
  }
}
