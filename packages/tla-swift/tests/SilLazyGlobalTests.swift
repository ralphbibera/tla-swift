import Foundation
import XCTest

@testable import TLA

/// Swift computes the first value of a global variable when it is first used. What each program
/// does here is what compiled Swift does with the calls in the same file under scripts/audit-cases.
final class SilLazyGlobalTests: XCTestCase {
  private func withFile<Result>(
    _ source: String, _ name: String = "Program.swift", _ work: (String) throws -> Result
  ) throws -> Result {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("tla-\(UUID())")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { do { try FileManager.default.removeItem(at: folder) } catch { XCTFail("\(error)") } }
    let file = folder.appendingPathComponent(name)
    try Data(source.utf8).write(to: file)
    return try work(file.path)
  }

  private func check(
    _ source: String, trace: String? = nil, name: String = "Program.swift"
  ) throws -> TLA.CheckResult {
    try withFile(source, name) { path in
      var options = TLA.CheckOptions()
      options.trace = trace
      return TLA.check(try TLA.compile(files: [path]), options: options)
    }
  }

  private let clicks = """
    nonisolated(unsafe) private(set) var clicks = 0
    nonisolated(unsafe) private(set) var reported = 0
    let firstSeen: Int = clicks
    func click() { if clicks < 3 { clicks += 1 } }
    func report() { reported = firstSeen }
    /// @always
    func ok() -> Bool { RULE }
    """

  func testValueIsComputedAtTheFirstUse() throws {
    let broken = try check(clicks.replacingOccurrences(of: "RULE", with: "reported != 2"))
    XCTAssertEqual(broken.violation?.name, "ok")
    XCTAssertEqual(broken.violation?.trace.compactMap(\.action).count, 3)
    // The first report decides, whatever is clicked later.
    let source = clicks.replacingOccurrences(of: "RULE", with: "reported <= clicks")
    let result = try check(source)
    XCTAssertEqual(result.status, .success)
    XCTAssertEqual(
      result.notes,
      [
        "computed when a call first uses it: firstSeen. An optimized build is allowed to do this earlier",
        "NOT COVERED by this result: code outside that is the first to use firstSeen",
      ])
  }

  func testTraceShowsTheValueOnceItIsComputed() throws {
    let source = clicks.replacingOccurrences(of: "RULE", with: "clicks < 9")
    let steps = """
      {"clicks":0,"reported":0}
      {"action":"click","state":{"clicks":1,"reported":0SEEN}}
      {"action":"report","state":{"clicks":1,"reported":1,"firstSeen":1}}
      {"action":"click","state":{"clicks":2,"reported":1,"firstSeen":1}}
      """
    let recorded = steps.replacingOccurrences(of: "SEEN", with: "")
    XCTAssertEqual(try check(source, trace: recorded).status, .success)
    let early = try check(
      source, trace: steps.replacingOccurrences(of: "SEEN", with: ",\"firstSeen\":0"))
    XCTAssertEqual(early.status, .traceMismatch)
    XCTAssertEqual(early.mismatch?.step, 1)
    XCTAssertTrue(
      early.mismatch?.message.contains("no value for firstSeen yet") == true,
      early.mismatch?.message ?? "")
  }

  func testCrashIsFoundOnlyWhereTheValueIsUsed() throws {
    let price = """
      nonisolated(unsafe) private(set) var scale = 0
      func configure(_ value: Int) { if value > 0 { scale = value } }
      let unit: Int = 100 / scale
      func price(_ n: Int) -> Int { GUARD n % 7 * unit }
      """
    let guarded = price.replacingOccurrences(of: "GUARD", with: "scale == 0 ? 0 :")
    XCTAssertEqual(try check(guarded).status, .success)
    let early = try check(price.replacingOccurrences(of: "GUARD", with: ""))
    XCTAssertEqual(
      early.failure?.message.contains("Fatal error: Division by zero in price("), true)
  }

  func testInitializerThatChangesTheStateRunsInTheOrderOfUse() throws {
    let source = """
      nonisolated(unsafe) private(set) var issued = 0
      private func next() -> Int { issued += 1; return issued }
      private enum ID { static let cat = next(); static let dog = next() }
      nonisolated(unsafe) private(set) var cat = 0
      nonisolated(unsafe) private(set) var dog = 0
      func pet() { cat = ID.cat }
      func walk() { dog = ID.dog }
      /// @always
      func ok() -> Bool { RULE }
      """
    func name(_ rule: String) throws -> String? {
      try check(source.replacingOccurrences(of: "RULE", with: rule)).violation?.name
    }
    XCTAssertEqual(try name("dog != 1"), "ok")
    XCTAssertEqual(try name("cat != 1"), "ok")
    XCTAssertNil(try name("cat == 0 || cat != dog"))
    XCTAssertEqual(try name("issued > 0"), "ok")
  }

  func testCodeOutsideCanBeTheFirstToUseAValue() throws {
    let source = """
      nonisolated(unsafe) private(set) var issued = 0
      private func next() -> Int { issued += 1; return issued }
      let admin: Int = next()
      func register() { if issued == 1 { _ = next() } }
      /// @always
      func ok() -> Bool { issued < 2 }
      """
    let result = try check(source)
    XCTAssertEqual(result.violation?.trace.count, 3)
    XCTAssertEqual(result.violation?.name, "ok")
    XCTAssertFalse(result.notes.contains { $0.contains("the first to use") }, "\(result.notes)")
    // Private code has to use it itself.
    let hidden = source.replacingOccurrences(of: "let admin", with: "private let admin")
    XCTAssertEqual(try check(hidden).status, .success)
  }

  func testValuesThatNeedEachOtherStopTheProgram() throws {
    let source = """
      let first: Int = second + 1
      let second: Int = first + 1
      nonisolated(unsafe) private(set) var out = 0
      func use() { out = first }
      func rest() { out = 2 }
      """
    XCTAssertEqual(
      try check(source).failure?.message.contains(
        "the first value of a variable needs itself in use()"), true)
  }

  func testWhatIsNotTranslatedIsNamed() throws {
    let unset = """
      struct Pair { var x: Int; var y: Int }
      let pair: Pair = Pair(x: pair.x + 1, y: 2)
      nonisolated(unsafe) private(set) var out = 0
      func use() { out = pair.x }
      func up() { if out < 3 { out += 1 } }
      """
    let result = try check(unset)
    XCTAssertEqual(result.status, .success)
    XCTAssertTrue(
      result.notes.contains(
        "NOT COVERED by this result: use() uses the first value of pair: it reads itself before Swift has set it"
      ), "\(result.notes)")
    let source = clicks.replacingOccurrences(of: "RULE", with: "clicks < 9")
    XCTAssertThrowsError(try check(source, name: "main.swift")) {
      XCTAssertTrue("\($0)".hasPrefix("main.swift declares firstSeen,"), "\($0)")
    }
    let changing = """
      nonisolated(unsafe) private(set) var issued = 0
      private func next() -> Int { issued += 1; return issued }
      private let admin: Int = next()
      func register() { if issued < 3 { _ = next() } }
      /// @always
      func ok() -> Bool { admin > 0 }
      """
    XCTAssertThrowsError(try check(changing)) {
      XCTAssertTrue("\($0)".contains("ok() changes issued"), "\($0)")
    }
  }

  func testEachWayToReadAVariableCounts() throws {
    let source = """
      enum Mode { case light, dark }
      struct Point: Equatable { var x = 0 }
      final class Node { init() {} }
      nonisolated(unsafe) private(set) var items: [Int] = []
      nonisolated(unsafe) private(set) var ratio = 0.5
      nonisolated(unsafe) private(set) var mode = Mode.light
      nonisolated(unsafe) private(set) var point = Point()
      nonisolated(unsafe) private(set) var name = ""
      nonisolated(unsafe) private(set) var table: [String: Int] = [:]
      nonisolated(unsafe) private(set) var flag = false
      nonisolated(unsafe) private(set) var choice: Int? = nil
      nonisolated(unsafe) private(set) var node = Node()
      let other = Node()
      let first: Bool = READ
      nonisolated(unsafe) private(set) var out = false
      func change() {
        items = [1]; ratio = 1.5; mode = .dark; point.x = 1; name = "a"; table["a"] = 1; flag = true
        choice = 1; node = other
      }
      func use() { out = first }
      """
    for read in [
      "items.isEmpty", "items.count > 5", "ratio > 1", "mode == .dark", "point == Point()",
      "name.isEmpty", "name == \"a\"", "table.isEmpty", "table[\"a\"] == nil", "flag", "!flag",
      "choice == nil", "node === other", "items == [1]", "[1, 2].contains(items.count)",
    ] {
      let notes = try check(source.replacingOccurrences(of: "READ", with: read)).notes
      XCTAssertTrue(
        notes.contains { $0.hasPrefix("computed when a call first uses it: first.") },
        "\(read) \(notes)")
    }
  }

  func testAConstantThatReachesAVariableDoesNotHideIt() throws {
    let source = """
      nonisolated(unsafe) private(set) var clicks = 0
      private func count(_ reads: Bool) -> Int { reads ? clicks : 1 }
      let one: Int = count(false)
      let first: Int = one + clicks
      nonisolated(unsafe) private(set) var out = 0
      func click() { if clicks < 2 { clicks += 1 } }
      func use() { out = first }
      /// @always
      func ok() -> Bool { out < 2 }
      """
    let result = try check(source)
    XCTAssertEqual(result.violation?.name, "ok")
    XCTAssertTrue(result.notes[0].hasPrefix("computed when a call first uses it: first."))
  }

  func testValuesThatCanNotTellAreComputedAtTheStart() throws {
    let source = """
      struct Config { let base: Int; let names: [String] }
      enum Limits {
        static let config = Config(base: 3 * 4, names: ["a", "b"].map { $0 + "x" })
        static let top = config.base * 2
        static let table: [Int: String] = [1: "a", 2: "b"]
      }
      final class Session { let id: Int; init(_ id: Int) { self.id = id }; static let shared = Session(7) }
      final class API {
        let session: Session
        private(set) var count = 0
        static let shared = API(Session.shared)
        init(_ session: Session) { self.session = session }
        func hit() { if count < 3 { count += 1 } }
      }
      func go() { API.shared.hit() }
      /// @always
      func ok() -> Bool { API.shared.count < Limits.top + Limits.table.count }
      """
    let models = try withFile(source) { try compileSilGroups([$0], calls: nil) }
    XCTAssertFalse(models.contains { $0.module.contains("_isComputed") })
    let result = try check(source)
    XCTAssertEqual(result.status, .success)
    XCTAssertEqual(result.distinctStates, 4)
  }
}
