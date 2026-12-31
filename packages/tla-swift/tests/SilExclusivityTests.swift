import Foundation
import XCTest

@testable import TLA

/// Each program was compiled and run with Swift 6.4.2, without optimization and with it, to see
/// whether it stops.
final class SilExclusivityTests: XCTestCase {
  /// The functions that are refused because two accesses overlap, with the reason of each.
  private func refused(_ text: String) throws -> [String] {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).swift")
    try text.write(to: file, atomically: true, encoding: .utf8)
    defer { do { try FileManager.default.removeItem(at: file) } catch { XCTFail("\(error)") } }
    let mark = ", which Swift can stop at"
    return try compileSil([file.path], calls: 1).notes.filter { $0.contains(mark) }.map {
      $0.replacingOccurrences(of: "NOT COVERED by this result: ", with: "")
        .replacingOccurrences(of: mark, with: "")
    }.sorted()
  }

  func testPropertiesOfAClass() throws {
    let notes = try refused(
      """
      protocol Size { func size() -> Int }
      struct Point {
        var x = 1
        mutating func set(_ f: () -> Int) { x = f() }
      }
      class Shelf: Size {
        private(set) var items = [3, 1, 2]
        private(set) var other = [9]
        private(set) var counts = ["a": 1]
        private(set) var point = Point()
        private(set) var n = 1
        init() {}
        func size() -> Int { items.count }
        private func hold(_ x: inout Int, _ f: () -> Int) { x = f() }
        private func sorting(_ f: () -> Bool) { items.sort { f() && $0 < $1 } }

        func badSort() { items.sort { self.items.count > 0 && $0 < $1 } }
        func badMethod() { items.sort { self.size() > 0 && $0 < $1 } }
        func badProtocol() { let s: any Size = self; items.sort { s.size() > 0 && $0 < $1 } }
        func badBuffer() { items.withUnsafeMutableBufferPointer { $0[0] = self.items.count } }
        func badPointer() { withUnsafeMutablePointer(to: &n) { $0.pointee = self.n + 1 } }
        func badMerge() { counts.merge(["a": 2]) { a, b in self.counts.count + a + b } }
        func badDefault() { counts["b", default: counts.count] += 1 }
        func badMutating() { point.set { self.point.x + 1 } }
        func badInout() { hold(&n) { self.n + 1 } }
        func badElement() { hold(&items[0]) { self.items.count } }
        func badHeld() { sorting { self.items.count > 0 } }

        func goodSort() { items.sort { self.other.count > 0 && $0 < $1 } }
        func goodSorted() { items = items.sorted { self.items.count > 0 && $0 < $1 } }
        func goodMap() { items = items.map { $0 + self.items.count } }
        func goodBuffer() { items.withUnsafeBufferPointer { n = $0.count + self.items.count } }
        func goodDefault() { counts["b", default: n] += 1 }
        func goodMutating() { point.set { self.n + 1 } }
        func goodInout() { hold(&n) { self.items.count } }
        func goodCompound() { n += n; items[0] += items.count }
        func goodHeld() { sorting { self.other.count > 0 } }
      }
      /// @always
      func ok(_ shelf: Shelf) -> Bool { shelf.n < 1000 }
      """)
    XCTAssertEqual(
      Set(notes.map { $0.prefix { $0 != "(" } }),
      Set(
        [
          "Sort", "Method", "Protocol", "Buffer", "Pointer", "Merge", "Default", "Mutating",
          "Inout",
          "Element", "Held",
        ].map { "Shelf.bad\($0)" }), notes.joined(separator: "\n"))
  }

  func testTheReasonSaysWhatOverlaps() throws {
    XCTAssertEqual(
      try refused(
        """
        final class Shelf {
          private(set) var items = [3, 1, 2]
          private(set) var n = 1
          init() {}
          private func hold(_ x: inout Int, _ f: () -> Int) { x = f() }
          private func sorting(_ f: () -> Bool) { items.sort { f() && $0 < $1 } }
          func a() { items.sort { self.items.count > 0 && $0 < $1 } }
          func b() { hold(&n) { self.n + 1 } }
          func c() { sorting { self.items.count > 0 } }
          func d() { n = 2 }
        }
        /// @always
        func ok(_ shelf: Shelf) -> Bool { shelf.n < 1000 }
        """),
      [
        "Shelf.a(): items is used directly while MutableCollection<>.sort(by:) changes it",
        "Shelf.b(): Shelf.hold(_:_:) is given n by address and also uses it directly",
        "Shelf.c(): items is used by a closure that Shelf.sorting(_:) runs while it accesses items",
      ])
  }

  func testGlobalsAndCapturedVariables() throws {
    let notes = try refused(
      """
      var items = [3, 1, 2]
      var total = 0
      private func hold(_ x: inout Int, _ f: () -> Void) { f(); x += 1 }
      private func less(_ a: Int, _ b: Int) -> Bool { items.count > 0 && a < b }
      func badGlobal() { items.sort { less($0, $1) } }
      func badCaptured() {
        var n = 0
        let set = { n = 5 }
        let also: () -> Void = set
        hold(&n) { also() }
        total = n
      }
      func goodGlobal() { items.sort { total < 9 && $0 < $1 } }
      func goodCaptured() {
        var n = 0
        var m = 0
        let set = { m = 5 }
        let also: () -> Void = set
        hold(&n) { also() }
        total = n + m
      }
      /// @always
      func ok() -> Bool { total < 99 }
      """)
    XCTAssertEqual(
      notes,
      [
        "badCaptured(): hold(_:_:) is given n by address and also uses it directly",
        "badGlobal(): items is used directly while MutableCollection<>.sort(by:) changes it",
      ])
  }

  func testStateOfAnActor() throws {
    let notes = try refused(
      """
      actor Store {
        private(set) var items = [3, 1, 2]
        private(set) var other = [1]
        init() {}
        func bad() { items.sort { items.count > 0 && $0 < $1 } }
        func good() { items.sort { other.count > 0 && $0 < $1 } }
      }
      /// @always
      func ok(_ store: Store) -> Bool { true }
      """)
    XCTAssertEqual(notes, ["Store.bad(): items is lent by its accessor and also used directly"])
  }

  func testPropertiesWithAnObserver() throws {
    let notes = try refused(
      """
      final class Shelf {
        private(set) var items = [3, 1] { didSet { changes += items.count } }
        private(set) var changes = 0
        init() {}
        func bad() { items.sort { self.items.count > 0 && $0 < $1 } }
        func good() { items.sort { self.changes < 99 && $0 < $1 } }
      }
      /// @always
      func ok(_ shelf: Shelf) -> Bool { shelf.changes < 99 }
      """)
    XCTAssertEqual(notes, ["Shelf.bad(): items is lent by its accessor and also used directly"])
  }
}
