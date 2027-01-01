import Foundation
import XCTest

@testable import TLA

/// Key paths that lead through objects and optionals.
final class SilKeyPathTests: XCTestCase {
  private func check(_ condition: String, calls: Int = 2) throws -> CheckResult {
    let source = """
      final class Tab {
        let id: Int
        var note: Note?
        var group: Group
        var twice: Int { id * 2 }
        init(_ id: Int, _ note: Note?, _ group: Group) { self.id = id; self.note = note; self.group = group }
      }
      struct Note { var size: Int; var tab: Tab?; var isLong: Bool { size > 2 } }
      class Group { var n: Int; var sizes: [Int] = [4]; var isBig: Bool { n > 1 }; init(_ n: Int) { self.n = n } }
      final class Team: Group { override var isBig: Bool { true } }
      var found = 0
      func step() {
        let one = Tab(1, nil, Group(1)), two = Tab(2, Note(size: 3, tab: one), Team(0))
        let tabs = [two, one]
        found = (\(condition)) ? 1 : 2
      }
      /// @always
      func isMissing() -> Bool { found != 1 }
      /// @always
      func holds() -> Bool { found != 2 }
      """
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).swift")
    try source.write(to: file, atomically: true, encoding: .utf8)
    defer { do { try FileManager.default.removeItem(at: file) } catch { XCTFail("\(error)") } }
    let model = try compileSil([file.path], calls: calls)
    var options = CheckOptions(source: .text(model.module), config: .text(model.config))
    options.allowsWideIntegers = true
    options.loadModule = { model.modules[$0] }
    return try checkSilSearch(options, model: model, check: parallelCheck, bounded: { _ in })
  }

  private func assertHolds(_ conditions: String..., line: UInt = #line) throws {
    let condition = conditions.joined(separator: " && ")
    let result = try check(condition)
    XCTAssertEqual(
      result.violation?.name, "isMissing", result.failure?.message ?? condition, line: line)
  }

  func testReadsPropertiesOfObjects() throws {
    try assertHolds(
      #"tabs.map(\.id) == [2, 1]"#, #"tabs.map(\.twice).max() == 4"#,
      #"tabs.map(\.group.n) == [0, 1]"#, #"tabs.map(\.group.sizes.count) == [1, 1]"#,
      #"tabs.map(\.self).count == 2"#)
    try assertHolds(
      #"tabs.filter(\.group.isBig).count == 1"#, #"tabs.contains(where: \.group.isBig)"#,
      #"!tabs.allSatisfy(\.group.isBig)"#, #"tabs.first(where: \.group.isBig)?.id == 2"#)
    try assertHolds(
      #"tabs.sorted { $0[keyPath: \.id] < $1[keyPath: \.id] }.map(\.id) == [1, 2]"#,
      #"{ let path = \Tab.group.n; return tabs.map { $0[keyPath: path] } == [0, 1] }()"#)
  }

  func testFollowsOptionals() throws {
    try assertHolds(
      #"tabs.compactMap(\.note?.size) == [3]"#, #"tabs.compactMap(\.note?.isLong) == [true]"#,
      #"tabs.compactMap(\.note?.tab?.twice) == [2]"#,
      #"tabs.map(\.note?.tab?.note?.size) == [nil, nil]"#, #"two[keyPath: \.note!.size] == 3"#)
    let message = try check(#"one[keyPath: \.note!.size] == 3"#).failure?.message ?? "no failure"
    XCTAssertTrue(message.contains("Unexpectedly found nil"), message)
  }

  func testCountsInASlice() throws {
    try assertHolds(
      "tabs[0..<1].count(where: { $0.id > 1 }) == 1", "tabs[1...].count(where: { $0.id > 1 }) == 0")
  }
}
