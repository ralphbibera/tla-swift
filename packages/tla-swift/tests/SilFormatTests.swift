import Foundation
import XCTest

@testable import TLA

final class SilFormatTests: XCTestCase {
  private func check(_ source: String) throws -> CheckResult {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).swift")
    try ("import Foundation\n" + source).write(to: file, atomically: true, encoding: .utf8)
    defer { do { try FileManager.default.removeItem(at: file) } catch { XCTFail("\(error)") } }
    let model = try compileSil([file.path], calls: 2)
    var options = CheckOptions(source: .text(model.module), config: .text(model.config))
    options.allowsWideIntegers = true
    options.loadModule = { model.modules[$0] }
    return try checkSilSearch(options, model: model, check: parallelCheck, bounded: { _ in })
  }

  func testFormatsAsFoundationDoes() throws {
    let source = """
      struct Timer {
        private(set) var seconds = 59
        mutating func tick() { seconds += 1 }
        var text: String { String(format: "FORMAT", seconds / 60, seconds % 60) }
      }
      /// @always
      func valid(_ timer: Timer) -> Bool { timer.text.count == 4 }
      """
    XCTAssertEqual(
      try check(source.replacingOccurrences(of: "FORMAT", with: "%d:%02d")).status, .success)
    XCTAssertEqual(
      try check(source.replacingOccurrences(of: "FORMAT", with: "%d:%2d")).status, .success)
    XCTAssertEqual(
      try check(source.replacingOccurrences(of: "FORMAT", with: "%d:%d")).violation?.name, "valid")
    for (call, expected) in [
      ("\"%.2f|%5.1f\", 2.675, Float(0.1)", String(format: "%.2f|%5.1f", 2.675, Float(0.1))),
      (
        "\"%x %d %lu\", -1, Int8(-3), UInt.max", String(format: "%x %d %lu", -1, Int8(-3), UInt.max)
      ),
    ] {
      let text = """
        var text = ""
        func step() { text = String(format: \(call)) }
        /// @always
        func valid() -> Bool { text != "\(expected)" }
        """
      XCTAssertEqual(try check(text).violation?.name, "valid", call)
    }
  }

  func testRefusesWhatCDoesNotDefine() throws {
    for (call, reason) in [
      ("\"%d %d\", 1", "fewer arguments than it has formats"),
      ("\"%f\", 1", "%f and an argument of another type"),
      ("\"%d\", 1.5", "%d and an argument of another type"),
      ("\"%ld\", Int32(1)", "%ld and a number of fewer than 64 bits"),
      ("\"%.1f\", Double.nan", "a NaN"), ("\"%1$d\", 1", "%1$"), ("\"%c\", 65", "%c"),
      ("\"%*d\", 4, 1", "%*"), ("\"50%\", 1", "with %"),
    ] {
      let result = try check(
        """
        var text = ""
        func step() { text = String(format: \(call)) }
        /// @always
        func valid() -> Bool { text != "-" }
        """)
      let message = result.failure?.message ?? "no failure"
      XCTAssertTrue(message.contains(reason), "\(call): \(message)")
    }
  }
}
