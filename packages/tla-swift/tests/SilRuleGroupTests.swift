import Foundation
import XCTest

@testable import TLA

/// Rules about several states in one file are checked as if each state had a file of its own.
final class SilRuleGroupTests: XCTestCase {
  private func compile(_ source: String, isDeadlockChecked: Bool = false) throws -> [SilModel] {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).swift")
    try source.write(to: file, atomically: true, encoding: .utf8)
    defer { do { try FileManager.default.removeItem(at: file) } catch { XCTFail("\(error)") } }
    return try compileSilGroups([file.path], calls: 4, isDeadlockChecked: isDeadlockChecked)
  }

  private func check(_ model: SilModel) throws -> CheckResult {
    var options = CheckOptions(source: .text(model.module), config: .text(model.config))
    options.allowsWideIntegers = true
    options.loadModule = { model.modules[$0] }
    return try checkSilSearch(
      options, narrowed: model.narrowed.first, check: parallelCheck, bounded: { _ in })
  }

  private let source = """
    nonisolated(unsafe) var total = 0
    final class Cart {
      private(set) var n = 0
      init() {}
      /// @range(1...2)
      func add(_ k: Int) { if n < 3 { n += k; total += 1 } }
    }
    struct Till { private(set) var cash = 0; init() {}; mutating func pay() { if cash < 2 { cash += 1 } } }
    func tick() { if total < 3 { total += 1 } }
    func double(_ n: Int) -> Int { n + n }
    /// @always
    func isSmall(_ cart: Cart) -> Bool { cart.n < CART }
    /// @always
    func isLow(_ till: Till) -> Bool { till.cash < TILL }
    /// @always
    func isFew() -> Bool { total < TOTAL }
    /// @always
    func doubles(_ n: Int) -> Bool { double(n) == 2 * n }
    """

  private func outcomes(cart: Int = 9, till: Int = 9, total: Int = 90) throws -> [String?] {
    let text = source.replacingOccurrences(of: "CART", with: "\(cart)")
      .replacingOccurrences(of: "TILL", with: "\(till)")
      .replacingOccurrences(of: "TOTAL", with: "\(total)")
    return try compile(text).map { try check($0).violation?.name }
  }

  func testEachStateIsCheckedOnTheStatesItReaches() throws {
    XCTAssertEqual(try outcomes(), [nil, nil, nil, nil])
    XCTAssertEqual(try outcomes(cart: 4), ["isSmall", nil, nil, nil])
    XCTAssertEqual(try outcomes(till: 2), [nil, "isLow", nil, nil])
    XCTAssertEqual(try outcomes(total: 3), [nil, nil, "isFew", nil])
  }

  /// Each group must do exactly what a file with only its rules does.
  private func assertSameAsAlone(
    _ program: String, _ rules: [String], shared: String = "", line: UInt = #line
  ) throws {
    let together = try compile(program + "\n" + shared + "\n" + rules.joined(separator: "\n"))
    XCTAssertEqual(together.count, rules.count, line: line)
    for (model, rule) in zip(together, rules) {
      let alone = try compile(program + "\n" + shared + "\n" + rule)
      XCTAssertEqual(alone.count, 1, rule, line: line)
      XCTAssertEqual(model.notes, alone[0].notes, rule, line: line)
      let (grouped, own) = (try check(model), try check(alone[0]))
      XCTAssertEqual(grouped.status, own.status, rule, line: line)
      XCTAssertEqual(grouped.generatedStates, own.generatedStates, rule, line: line)
      XCTAssertEqual(grouped.distinctStates, own.distinctStates, rule, line: line)
      XCTAssertEqual(grouped.violation?.name, own.violation?.name, rule, line: line)
      XCTAssertEqual(grouped.violation?.trace.count, own.violation?.trace.count, rule, line: line)
    }
  }

  func testNoRuleIsCheckedOnFewerStatesThanInAFileOfItsOwn() throws {
    let program = """
      nonisolated(unsafe) var total = 0
      func tick() { if total < 3 { total += 1 } }
      final class Cart {
        private(set) var n = 0
        init() {}
        func add(_ k: Int) { if n < 3 && k > 0 { n += k; total += 1 } }
      }
      struct Till {
        private(set) var cash = 0
        init() {}
        mutating func pay(_ all: [Int]) { for n in all where n > 0 && cash < 9 { cash += n } }
      }
      struct Teller { func drop() { total -= 1 } }
      """
    try assertSameAsAlone(
      program,
      [
        "/// @always\nfunc isSmall(_ cart: Cart) -> Bool { cart.n < 5 }",
        "/// @always\nfunc isLow(_ till: Till) -> Bool { till.cash < 11 }",
        "/// @always\nfunc isFew() -> Bool { total >= 0 }",
        "/// @always\nfunc adds(_ a: Int, _ b: Int, _ c: Int, _ d: Int) -> Bool { a + b + c + d == d + c + b + a }",
      ])
    try assertSameAsAlone(
      program,
      [
        "/// @always\nfunc isSmall(_ cart: Cart) -> Bool { cart.n < 9 }",
        "/// @always\nfunc isFew() -> Bool { total < 90 }",
      ], shared: "/// @constraint\nfunc isEarly() -> Bool { total < 2 && total > -2 }")
  }

  func testAPlainRuleDoesNotUseUpTheCallsOfAState() throws {
    try assertSameAsAlone(
      """
      struct Sum {
        private(set) var n = 0
        init() {}
        mutating func add(_ all: [Int]) { for x in all where n + x < 10 && n + x > -10 { n += x } }
      }
      nonisolated(unsafe) var count = 0
      func up() { if count < 2 { count += 1 } }
      """,
      [
        "/// @always\nfunc isLow(_ sum: Sum) -> Bool { sum.n < 10 }",
        "/// @always\nfunc isFew() -> Bool { count < 3 }",
        "/// @always\nfunc adds(_ a: Int, _ b: Int, _ c: Int, _ d: Int) -> Bool { a + b + c + d == d + c + b + a }",
      ])
  }

  func testCodeThatOnlyAnotherGroupCallsIsNamed() throws {
    // tla-ts has one search for all classes, which finds a fault that needs both.
    let models = try compile(
      """
      nonisolated(unsafe) var isOpen = false
      func open() { isOpen = true }
      struct Till { private(set) var cash = 0; init() {}; mutating func take() { if isOpen { cash = -1 } } }
      /// @always
      func isSolvent(_ till: Till) -> Bool { till.cash >= 0 }
      /// @always
      func isKnown() -> Bool { isOpen || !isOpen }
      """)
    XCTAssertEqual(models.count, 2)
    XCTAssertTrue(
      models[0].notes.contains("NOT COVERED by this result: other code that changes isOpen"),
      "\(models[0].notes)")
  }

  func testTheOutputSaysWhatWasCheckedForEach() throws {
    let models = try compile(
      source.replacingOccurrences(of: "CART", with: "9")
        .replacingOccurrences(of: "TILL", with: "9").replacingOccurrences(of: "TOTAL", with: "90"))
    XCTAssertEqual(
      models.compactMap { $0.group.map { "\($0.title): \($0.names)" } },
      [
        "the rules about Cart: isSmall", "the rules about Till: isLow",
        "the rules about global variables: isFew", "the rules about plain values: doubles",
      ])
    XCTAssertEqual(
      models.map { $0.notes.first { $0.hasPrefix("state: ") } },
      ["state: Cart", "state: Till", "state: total", "state: none, because no rule reads any"])
    XCTAssertTrue(models[0].notes.contains("actions: Cart.add(_:)"), "\(models[0].notes)")
    XCTAssertTrue(models[1].notes.contains("actions: Till.pay()"), "\(models[1].notes)")
    let globals = models[2].notes.first { $0.hasPrefix("actions: ") } ?? ""
    XCTAssertTrue(globals.contains("tick()") && globals.contains("Cart.add(_:)"), globals)
    XCTAssertFalse(globals.contains("isSmall"), globals)
  }

  func testTagsThatNoStateUsesAreRefused() throws {
    let rules = """
      struct A { private(set) var n = 0; init() {}; mutating func up(_ k: Int) { if n < 2 { n += 1 } } }
      struct B { private(set) var n = 0; init() {}; mutating func on(_ k: Int) { if n < 2 { n += 1 } } }
      /// @always
      func a(_ x: A) -> Bool { x.n < 9 }
      /// @always
      func b(_ x: B) -> Bool { x.n < 9 }

      """
    let bounded = rules.replacingOccurrences(
      of: "mutating func up", with: "\n/// @range(1...2)\nmutating func up")
    XCTAssertEqual(try compile(bounded).count, 2)
    XCTAssertThrowsError(try compile(rules + "/// @range(1...2)\nprivate func lost(_ k: Int) {}")) {
      XCTAssertTrue("\($0)".contains("the tagged lost must identify"), "\($0)")
    }
  }

  func testConstraintContractAndStepRulesGoWithTheirState() throws {
    let models = try compile(
      """
      nonisolated(unsafe) var count = 0
      func up() { count += 1 }
      struct Till { private(set) var cash = 0; init() {}; mutating func pay() { cash += 1; count += 1 } }
      /// @constraint
      func few() -> Bool { count < 3 }
      /// @always
      func grows(_ before: Till, _ after: Till) -> Bool { after.cash > before.cash }
      /// @contract pay
      func pays(_ before: Till, _ after: Till) -> Bool { after.cash == before.cash + 1 }
      /// @always
      func rises(before: (count: Int)) -> Bool { count > before.count }
      """)
    XCTAssertEqual(
      models.compactMap { $0.group?.rules }, [["few", "grows", "pays"], ["few", "rises"]])
    for model in models { XCTAssertEqual(try check(model).status, .success, "\(model.notes)") }
  }

  func testLibraryChecksEveryState() throws {
    let text = source.replacingOccurrences(of: "CART", with: "9")
      .replacingOccurrences(of: "TOTAL", with: "90")
    let broken = try TLA.compile(
      source: text.replacingOccurrences(of: "TILL", with: "2"), fileName: "Shop.swift")
    XCTAssertEqual(TLA.check(broken).violation?.name, "isLow")
    let correct = try TLA.compile(
      source: text.replacingOccurrences(of: "TILL", with: "9"), fileName: "Shop.swift")
    XCTAssertEqual(TLA.check(correct).status, .success)
  }

  func testAFunctionThatSharesTheNameOfAnotherRuleIsCalled() throws {
    let models = try compile(
      """
      struct Till {
        private(set) var cash = 0
        init() {}
        /// @fair
        mutating func pay() { if cash < 2 { cash += 1 } }
        mutating func rob() { cash = 0 }
      }
      nonisolated(unsafe) var count = 0
      struct Bag { private(set) var n = 0; init() {}; mutating func fill() { n += 1 } }
      func done(_ bag: inout Bag) -> Bool { bag.fill(); bag.fill(); return true }
      /// @leadsTo done
      func begun(_ till: Till) -> Bool { till.cash == 0 }
      private func done(_ till: Till) -> Bool { till.cash >= 0 }
      /// @always
      func isOdd(_ before: Bag, _ after: Bag) -> Bool { after.n == before.n + 1 }
      """)
    XCTAssertEqual(models.count, 2)
    XCTAssertEqual(try check(models[1]).violation?.name, "isOdd")
  }
}
