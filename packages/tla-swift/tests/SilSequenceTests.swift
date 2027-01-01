import Foundation
import XCTest

@testable import TLA

/// Arrays and sets that take their elements from a sequence of the program.
final class SilSequenceTests: XCTestCase {
  private func check(_ source: String) throws -> CheckResult {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).swift")
    try source.write(to: file, atomically: true, encoding: .utf8)
    defer { do { try FileManager.default.removeItem(at: file) } catch { XCTFail("\(error)") } }
    let model = try compileSil([file.path], calls: 3)
    var options = CheckOptions(source: .text(model.module), config: .text(model.config))
    options.allowsWideIntegers = true
    options.loadModule = { model.modules[$0] }
    return try checkSilSearch(
      options, model: model, check: parallelCheck,
      bounded: { _ in })
  }

  private let pages = """
    struct Pages: Sequence, IteratorProtocol {
      var left: Int
      mutating func next() -> Int? {
        guard left > END else { return nil }
        left -= 1
        return left
      }
    }
    struct Book {
      private(set) var read: [Int] = []
      mutating func turn(_ all: Bool) { if read.count < 4 { read += Pages(left: all ? 2 : 1) } }
      mutating func restart() { read = Array(Pages(left: 2)) }
    }
    /// @always
    func valid(_ book: Book) -> Bool { book.read.allSatisfy { $0 >= 0 } }
    """

  func testTakesEveryElement() throws {
    XCTAssertEqual(
      try check(pages.replacingOccurrences(of: "END", with: "0")).status, .success)
    XCTAssertEqual(
      try check(pages.replacingOccurrences(of: "END", with: "-1")).violation?.name, "valid")
  }

  func testAnIteratorThatIsAnObjectIsUsedUp() throws {
    let source = """
      final class Queue: Sequence, IteratorProtocol {
        private var left = 2
        func next() -> Int? { if left == 0 { return nil }; left -= 1; return left }
      }
      var count = 0
      func step() { let queue = Queue(); count = Array(queue).count * 10 + Array(queue).count }
      /// @always
      func valid() -> Bool { count != 20 }
      """
    XCTAssertEqual(try check(source).violation?.name, "valid")
  }

  func testRefusesSequencesThatSwiftTreatsInOtherWays() throws {
    func assertRefused(_ type: String, _ reason: String, line: UInt = #line) throws {
      let source =
        type
        + "\nvar count = 0\nfunc step() { count = Array(Items()).count }\n/// @always\nfunc valid() -> Bool { count < 99 }"
      do {
        let message = try check(source).failure?.message ?? "no failure"
        XCTAssertTrue(message.contains(reason), message, line: line)
      } catch let error as SilError {
        XCTAssertTrue(error.description.contains(reason), error.description, line: line)
      }
    }
    try assertRefused(
      "struct Items: Sequence, IteratorProtocol { var underestimatedCount: Int { 5 }; func next() -> Int? { nil } }",
      "the elements of Items are not translated yet")
    try assertRefused(
      "struct Items: Collection { var startIndex: Int { 0 }; var endIndex: Int { 4 }; func index(after i: Int) -> Int { i + 2 }; subscript(i: Int) -> Int { i } }",
      "index(after:) doesn't count up")
    try assertRefused(
      "struct Items: Sequence, IteratorProtocol { func next() -> Int? { 1 } }", "StackOverflow")
  }

  func testReadsPartsOfAReversedArray() throws {
    func count(_ value: String) throws -> CheckResult {
      try check(
        """
        var count = 0
        func step() { let all = [3, 1, 2]; let back = all.reversed(); count = \(value) }
        /// @always
        func valid() -> Bool { count != 21 }
        """)
    }
    func assertGives21(_ value: String, line: UInt = #line) throws {
      XCTAssertEqual(try count(value).violation?.name, "valid", value, line: line)
    }
    try assertGives21("back.prefix(2).reduce(0) { $0 * 10 + $1 }")
    try assertGives21("back.dropLast().reduce(0) { $0 * 10 + $1 }")
    try assertGives21("back.dropFirst().count * 10 + back.suffix(2).first!")
    try assertGives21("back[back.startIndex] * 10 + back[back.index(after: back.startIndex)]")
    try assertGives21(
      "back[back.index(back.startIndex, offsetBy: 2)] * 7 + back.distance(from: back.endIndex, to: back.startIndex) + 3"
    )
    try assertGives21("back.firstIndex(of: 1)!.base + 19")
    try assertGives21(
      "back.index(back.startIndex, offsetBy: 4, limitedBy: back.endIndex) == nil ? 21 : 0")
    try assertGives21(
      "back.index(back.startIndex, offsetBy: 3, limitedBy: back.endIndex) == back.endIndex ? 21 : 0"
    )
    try assertGives21("back.reversed().reduce(0) { $0 * 10 + $1 } - 291")
    try assertGives21("back.elementsEqual([2, 1, 3]) ? 21 : 0")
    try assertGives21(
      "{ var all = 0; for item in (1..<3).reversed() { all = all * 10 + item }; return all }()")
    XCTAssertEqual(
      try count("back[back.endIndex]").failure?.message.contains("Index out of range"), true)
  }

  func testReadsViewsAsSwiftLaysThemOut() throws {
    func assertHolds(_ condition: String, line: UInt = #line) throws {
      let result = try check(
        """
        var found = 0
        func step() { let all = [3, 1, 2], at = 1; found = (\(condition)) ? 1 : 2 }
        /// @always
        func isMissing() -> Bool { found != 1 }
        /// @always
        func holds() -> Bool { found != 2 }
        """)
      XCTAssertEqual(
        result.violation?.name, "isMissing", result.failure?.message ?? condition, line: line)
    }
    try assertHolds("all.enumerated().underestimatedCount <= 3")
    try assertHolds(
      "all.reversed().enumerated().map { $0.offset * 10 + $0.element } == [2, 11, 23]")
    try assertHolds(
      "{ var sum = 0; for (one, two) in zip(all, all.dropFirst()) { sum += one * two }; return sum }() == 5"
    )
    try assertHolds(
      "{ var sum = 0; for (one, two) in zip(all, all.indices) { sum += one * two }; return sum }() == 5"
    )
    try assertHolds("all[at...].elementsEqual([1, 2]) && all.indices.starts(with: [0, 1])")
    try assertHolds("Array(all.reversed().prefix(2)) == [2, 1]")
  }

  func testJoinsSlices() throws {
    for (value, expected) in [
      ("all[at...] + all[..<at]", "[1, 2, 3]"), ("all[at...] + [7]", "[1, 2, 7]"),
      ("[7] + all[at...]", "[7, 1, 2]"), ("all[at...] + all.reversed()", "[1, 2, 2, 1, 3]"),
      ("all + all[2...] + [9]", "[3, 1, 2, 2, 9]"),
    ] {
      let source = """
        var all = [3, 1, 2]
        func turn() { let at = 1; all = Array(\(value)) }
        func grow() {
          var part = all[1...]
          part += all[..<1]
          part.append(8)
          part.append(contentsOf: all[..<1])
          all = part.startIndex == 1 ? Array(part) : []
        }
        /// @always
        func isUnturned() -> Bool { all != \(expected) }
        /// @always
        func isSmall() -> Bool { all != [1, 2, 3, 8, 3] }
        """
      let result = try check(source)
      XCTAssertEqual(result.violation?.name, "isUnturned", result.failure?.message ?? value)
      let grown = try check(
        source.replacingOccurrences(of: "func turn()", with: "private func turn()"))
      XCTAssertEqual(grown.violation?.name, "isSmall", grown.failure?.message ?? value)
    }
  }

  func testNamesAFieldThatTheModelLeavesOut() throws {
    let module = """
      ---- MODULE Program ----
      VARIABLE x
      Init == x = <<1>>
      Next == x' = x._base
      ====
      """
    let options = CheckOptions(source: .text(module), config: .text("INIT Init\nNEXT Next\n"))
    let result = try checkSilSearch(options, check: parallelCheck, bounded: { _ in })
    let message = result.failure?.message ?? "no failure"
    XCTAssertTrue(
      message.contains(
        "tla-swift can't model what a call reached: code of the library uses _base, a stored field that the model leaves out"
      ), message)
    XCTAssertEqual(result.failure?.exitCode, 255)
  }
}
