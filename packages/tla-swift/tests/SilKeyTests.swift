import Foundation
import XCTest

@testable import TLA

/// Collections whose elements have an == of their own.
final class SilKeyTests: XCTestCase {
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

  private let room = """
    final class User: Hashable {
      let id: Int
      init(id: Int) { self.id = id }
      static func == (a: User, b: User) -> Bool { EQUAL }
      func hash(into hasher: inout Hasher) { hasher.combine(HASH) }
    }
    struct Room {
      private(set) var people: Set<User> = []
      private(set) var visits: [User: Int] = [:]
      private(set) var count = 0
      mutating func join(_ id: Int) {
        if people.insert(User(id: id)).inserted { count += 1 }
        visits[User(id: id), default: 0] += 1
      }
      mutating func leave(_ id: Int) { if people.remove(User(id: id)) != nil { count -= 1 } }
    }
    /// @always
    func valid(_ room: Room) -> Bool {
      room.people.count == room.count && room.visits.count >= room.count && RULE
    }
    """

  private func program(
    equal: String = "a.id == b.id", hash: String = "id", rule: String = "true"
  ) -> String {
    room.replacingOccurrences(of: "EQUAL", with: equal).replacingOccurrences(of: "HASH", with: hash)
      .replacingOccurrences(of: "RULE", with: rule)
  }

  func testEqualObjectsAreOneKey() throws {
    XCTAssertEqual(try check(program()).status, .success)
    let twice = "room.visits.values.allSatisfy { $0 < 2 }"
    XCTAssertEqual(try check(program(rule: twice)).violation?.name, "valid")
    XCTAssertEqual(
      try check(program(equal: "a === b", hash: "ObjectIdentifier(self)", rule: twice)).status,
      .success)
  }

  func testKeysThatSwiftCanMissAreRefused() throws {
    func assertRefused(_ source: String, _ reason: String, line: UInt = #line) throws {
      do {
        let message = try check(source).failure?.message ?? "no failure"
        XCTAssertTrue(message.contains(reason), message, line: line)
      } catch let error as SilError {
        XCTAssertTrue(error.description.contains(reason), error.description, line: line)
      }
    }
    try assertRefused(
      program(equal: "true"), "equal keys that hash different values")
    try assertRefused(program(equal: "a.id <= b.id", hash: "0"), "== is not an equivalence")
    try assertRefused(
      program().replacingOccurrences(of: "let id: Int", with: "var id: Int"),
      "reads User.id, which can change")
  }

  func testSubclassesCompareAsTheirSuperclassDoes() throws {
    let source = """
      class Base: Hashable {
        let id: Int
        init(_ id: Int) { self.id = id }
        static func == (a: Base, b: Base) -> Bool { a.id == b.id }
        func hash(into hasher: inout Hasher) { hasher.combine(id) }
      }
      final class Child: Base {}
      var count = 0
      func step() { let all: [Child: Int] = [Child(1): 1, Child(2): 2]; count = all.count + Set([Child(1), Child(1)]).count }
      /// @always
      func valid() -> Bool { count != 3 }
      """
    XCTAssertEqual(try check(source).violation?.name, "valid")
  }
}
