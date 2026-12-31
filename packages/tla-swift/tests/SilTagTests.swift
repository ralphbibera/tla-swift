import Foundation
import XCTest

@testable import TLA

final class SilTagTests: XCTestCase {
  private func check(
    _ text: String, calls: Int = 1, isDeadlockChecked: Bool = false, isContinued: Bool = false
  ) throws -> CheckResult {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).swift")
    try text.write(to: file, atomically: true, encoding: .utf8)
    defer { do { try FileManager.default.removeItem(at: file) } catch { XCTFail("\(error)") } }
    let model = try compileSil([file.path], calls: calls, isDeadlockChecked: isDeadlockChecked)
    var options = CheckOptions(source: .text(model.module), config: .text(model.config))
    options.allowsWideIntegers = true
    options.isContinued = isContinued
    options.loadModule = { $0 == silLibraryModuleName ? silLibraryModule : nil }
    return try checkSilSearch(options, check: parallelCheck, bounded: { _ in })
  }

  func testFairnessAndStuttering() throws {
    let source = """
      var stage = 0
      /// @fair
      func advance() { if stage < 3 { stage += 1 } }
      /// @eventually
      func finishes() -> Bool { stage == 3 }
      """
    let result = try check(source)
    XCTAssertEqual(result.status, .success)
    XCTAssertEqual(result.distinctStates, 4)
    XCTAssertEqual(
      try check(source.replacingOccurrences(of: "@fair", with: "")).status, .livenessViolation)
  }

  func testStrongFairness() throws {
    let source = """
      var up = true
      var sent = false
      /// @fair
      func flap() { up.toggle() }
      /// @strongFair
      func send() { if up { sent = true } }
      /// @leadsTo delivered
      func started() -> Bool { !sent }
      private func delivered() -> Bool { sent }
      """
    XCTAssertEqual(try check(source).status, .success)
    XCTAssertEqual(
      try check(source.replacingOccurrences(of: "@strongFair", with: "@fair")).status,
      .livenessViolation)
  }

  func testConstraintDropsSteps() throws {
    let source = """
      struct Counter {
        private(set) var n = 0
        init() {}
        mutating func add(_ by: Int) { if by > 0 { n = by } }
      }
      /// @constraint
      func small(_ before: Counter, _ after: Counter) -> Bool { after.n - before.n < 1 }
      /// @always
      func ok(_ counter: Counter) -> Bool { counter.n < 9 }
      """
    XCTAssertEqual(try check(source, calls: 3).distinctStates, 1)
    let wider = source.replacingOccurrences(of: "before.n < 1", with: "before.n < 9")
    XCTAssertGreaterThan(try check(wider, calls: 3).distinctStates, 1)
  }

  func testConstraintRefusesSampledParameters() throws {
    let source = """
      var count = 0
      func up() { if count < 9 { count += 1 } }
      /// @constraint
      func small(_ before: Int) -> Bool { count - before < 2 }
      /// @always
      func ok() -> Bool { count <= 1 }
      """
    XCTAssertThrowsError(try check(source)) {
      XCTAssertTrue("\($0)".contains("@constraint on small"), "\($0)")
    }
  }

  func testConstraintThatLeavesNoStateIsNotAPass() throws {
    let source = """
      var count = 0
      func up() { if count < 9 { count += 1 } }
      /// @constraint
      func later() -> Bool { count > 0 }
      /// @always
      func ok() -> Bool { count <= 1 }
      """
    XCTAssertThrowsError(try check(source)) {
      XCTAssertTrue((try? ($0 as? TlaError)?.message)?.contains("no state was checked") == true)
    }
  }

  func testDeadlockIsAStateThatNoCallChanges() throws {
    let source = """
      var n = 0
      func up() { if n < 2 { n += 1 } }
      /// @always
      func ok() -> Bool { n <= 2 }
      """
    XCTAssertEqual(try check(source).status, .success)
    XCTAssertEqual(try check(source, isDeadlockChecked: true).status, .deadlock)
    let looping = source.replacingOccurrences(of: "n += 1 }", with: "n += 1 } else { n = 0 }")
    XCTAssertEqual(try check(looping, isDeadlockChecked: true).status, .success)
  }

  func testContinuedSearchKeepsAViolationWhenItStartsAgain() throws {
    let source = """
      var n = 0
      func up() { n += 1 }
      /// @always
      func ok() -> Bool { n != 8 }
      """
    let result = try check(source, calls: 2, isContinued: true)
    XCTAssertEqual(result.status, .invariantViolation)
    XCTAssertEqual(result.violation?.name, "ok")
  }

  func testBounds() throws {
    let result = try check(
      """
      var n = 0
      /// @range(x: 5..<8)
      /// @values(y: "a", "b")
      /// @maxLength(z: 3)
      func set(_ x: Int, _ y: String, _ z: [Bool]) { if y == "b" { n = x + z.count } }
      /// @always
      func ok() -> Bool { n < 10 }
      """)
    XCTAssertEqual(result.violation?.name, "ok")
  }

  func testNamedValuesOverrideSharedRange() throws {
    let result = try check(
      """
      var n = 0
      /// @range(5...6)
      /// @values(y: 8, 9)
      func store(_ x: Int, _ y: Int) { n = x * 10 + y }
      /// @always
      func ok() -> Bool { n == 0 || (n >= 58 && n <= 69) }
      """)
    XCTAssertEqual(result.status, .success)
    XCTAssertEqual(result.distinctStates, 5)
  }

  func testCollectionElementBounds() throws {
    let result = try check(
      """
      var n = 0
      /// @range(8...9)
      /// @maxLength(1)
      func store(_ items: Set<Int>) {
        if items.contains(8) { n = 8 }
        if items.contains(9) { n = 9 }
        if items.count > 1 { n = 10 }
      }
      /// @always
      func ok() -> Bool { n < 10 }
      """)
    XCTAssertEqual(result.status, .success)
    XCTAssertEqual(result.distinctStates, 3)
  }

  func testTypo() throws {
    var tags = SilTags()
    XCTAssertThrowsError(try tags.read("/// @eventualy\nfunc ok() -> Bool { true }")) {
      XCTAssertTrue(String(describing: $0).contains("@eventualy"))
    }
  }

  func testBoundsOnAnInitChooseItsArguments() throws {
    let source = """
      final class Cart {
        let limit: Int
        private(set) var n = 0
        /// @values(1, 2)
        init(limit: Int) { self.limit = limit }
        init?(text: String) { return nil }
        func add() { if n < limit { n += 1 } }
      }
      /// @always
      func ok(_ cart: Cart) -> Bool { cart.limit > 0 && cart.n <= 2 }
      """
    let result = try check(source, calls: 3)
    XCTAssertEqual(result.status, .success)
    XCTAssertEqual(
      try check(source.replacingOccurrences(of: "/// @values(1, 2)", with: "")).violation?.name,
      "ok")
    let value = source.replacingOccurrences(of: "final class", with: "struct")
      .replacingOccurrences(of: "func add", with: "mutating func add")
      .replacingOccurrences(of: "@values(1, 2)", with: "@range(limit: 1...2)")
    XCTAssertEqual(try check(value, calls: 3).status, .success)
    XCTAssertThrowsError(
      try check(source.replacingOccurrences(of: "@values(1", with: "@values(cap: 1")))
    let elsewhere =
      source + "\nstruct Other { let a: Int\n/// @values(1)\ninit(a: Int) { self.a = a } }"
    XCTAssertThrowsError(try check(elsewhere)) {
      XCTAssertTrue("\($0)".contains("init(a:) must be one init of the type"), "\($0)")
    }
  }

  func testConstraintWithoutParametersLimitsTheSearchOfAType() throws {
    let source = """
      final class Cart {
        nonisolated(unsafe) static var count = 0
        private(set) var items = 0
        init() {}
        func add() { items += 1; Cart.count += 1 }
      }
      /// @constraint
      func few() -> Bool { Cart.count < LIMIT }
      /// @always
      func small(_ cart: Cart) -> Bool { cart.items < 4 }
      """
    XCTAssertEqual(
      try check(source.replacingOccurrences(of: "LIMIT", with: "3"), calls: 6).status, .success)
    XCTAssertEqual(
      try check(source.replacingOccurrences(of: "LIMIT", with: "4"), calls: 6).violation?.name,
      "small")
  }

  func testAStateRuleBesideARuleAboutGlobalsIsRefused() throws {
    let source = """
      nonisolated(unsafe) var seen = 0
      struct Count { private(set) var n = 0; init() {}; mutating func up() { n += 1; seen += 1 } }
      /// @always
      func small(_ count: Count) -> Bool { count.n < 3 }
      """
    XCTAssertEqual(try check(source, calls: 4).violation?.name, "small")
    XCTAssertThrowsError(
      try check(source + "\n/// @always\nfunc fine() -> Bool { seen >= 0 }", calls: 4)
    ) {
      XCTAssertTrue(
        "\($0)".contains("small(_:) takes a Count, but fine() reads global variables"), "\($0)")
    }
  }

  func testAContinuedSearchThatNeverEndsStops() throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).swift")
    try "var n = 0\nfunc up() { n += 1 }\n/// @always\nfunc low() -> Bool { n < 3 }".write(
      to: file, atomically: true, encoding: .utf8)
    defer { do { try FileManager.default.removeItem(at: file) } catch { XCTFail("\(error)") } }
    let model = try compileSil([file.path], calls: 6)
    var options = CheckOptions(source: .text(model.module), config: .text(model.config))
    options.allowsWideIntegers = true
    options.isContinued = true
    options.loadModule = { model.modules[$0] }
    var reported = 0
    options.onProgress = { if case .violation = $0 { reported += 1 } }
    var isBounded = false
    let result = try checkSilSearch(
      options, check: parallelCheck, bounded: { _ in isBounded = true })
    XCTAssertTrue(isBounded)
    XCTAssertEqual(result.status, .invariantViolation)
    XCTAssertEqual(reported, 4)
  }
}
