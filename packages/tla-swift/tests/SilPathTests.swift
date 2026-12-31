import Foundation
import XCTest

@testable import TLA

/// Ways to change or make a state other than its own mutating methods and inits.
final class SilPathTests: XCTestCase {
  private func check(
    _ text: String, isDeadlockChecked: Bool = false
  ) throws -> (result: CheckResult, notes: String) {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).swift")
    try text.write(to: file, atomically: true, encoding: .utf8)
    defer { do { try FileManager.default.removeItem(at: file) } catch { XCTFail("\(error)") } }
    let model = try compileSil([file.path], calls: 3, isDeadlockChecked: isDeadlockChecked)
    var options = CheckOptions(source: .text(model.module), config: .text(model.config))
    options.allowsWideIntegers = true
    options.loadModule = { model.modules[$0] }
    return (try parallelCheck(options), model.notes.joined(separator: "\n"))
  }

  private let account = """
    struct Account {
      private(set) var balance: Int
      fileprivate init(balance: Int) { self.balance = balance }
      init() { self.init(balance: 0) }
      mutating func deposit(_ x: Int) { if x > 0 && balance < 3 { balance += x } }
      MEMBER
    }
    OTHER
    /// @always
    func nonNegative(_ a: Account) -> Bool { a.balance >= 0 }
    """

  private func checkAccount(member: String = "", other: String = "") throws -> (
    result: CheckResult, notes: String
  ) {
    try check(
      account.replacingOccurrences(of: "MEMBER", with: member)
        .replacingOccurrences(of: "OTHER", with: other))
  }

  func testFunctionsThatMakeAStateAreStarts() throws {
    for member in [
      "static func made() -> Account { Account(balance: VALUE) }",
      "static let made = Account(balance: VALUE)",
      "static var made: Account { Account(balance: VALUE) }",
      "init?(text: String) { if text == \"a\" { self.init(balance: VALUE) } else { return nil } }",
    ] {
      let broken = try checkAccount(member: member.replacingOccurrences(of: "VALUE", with: "-5"))
      XCTAssertEqual(broken.result.violation?.trace.count, 1, member)
      let correct = try checkAccount(member: member.replacingOccurrences(of: "VALUE", with: "5"))
      XCTAssertEqual(correct.result.status, .success, member)
    }
  }

  func testFunctionsThatReplaceTheStateAreActions() throws {
    for other in [
      "func drain(_ a: inout Account) { a = Account(balance: VALUE) }",
      "func drain(_ a: inout Account) async { a = Account(balance: VALUE) }",
      "struct Clerk { func drain(_ a: inout Account) { a = Account(balance: VALUE) } }",
      "extension Account { func drained() -> Account { Account(balance: VALUE) } }",
      "extension Account { func drained() -> Account? { Account(balance: VALUE) } }",
    ] {
      let broken = try checkAccount(other: other.replacingOccurrences(of: "VALUE", with: "-5"))
      XCTAssertEqual(broken.result.violation?.trace.count, 2, other)
      let correct = try checkAccount(other: other.replacingOccurrences(of: "VALUE", with: "5"))
      XCTAssertEqual(correct.result.status, .success, other)
    }
  }

  func testPathsThatCanNotBeCalledAreNamed() throws {
    for (other, line) in [
      (
        "func all() -> [Account] { [Account(balance: -5)] }",
        "all() returns a type that holds the state: Array<Account>"
      ),
      (
        "func clear(_ all: inout [Account]) { all = [Account(balance: -5)] }",
        "clear(_:) takes a type that holds the state: Array<Account>"
      ),
      (
        "func swap<T>(_ a: inout Account, _ t: T) { a = Account(balance: -5) }",
        "swap<A>(_:_:) is generic"
      ),
      (
        "final class Clerk { private init() {}; func drain(_ a: inout Account) { a = Account(balance: -5) } }",
        "Clerk.drain(_:) takes a Clerk"
      ),
      (
        """
        protocol Fails { mutating func fail() }
        extension Fails { mutating func failTwice() { fail(); fail() } }
        extension Account: Fails { mutating func fail() {} }
        """, "Fails.failTwice() is generic"
      ),
    ] {
      let notes = try checkAccount(other: other).notes
      XCTAssertTrue(notes.contains("NOT COVERED by this result: \(line)"), notes)
    }
  }

  private let shop = """
    final class Ledger {
      private(set) var total = 0
      func add(_ n: Int) { total += n }
    }
    struct Shop {
      private let ledger = Ledger()
      private(set) var sales = 0
      init() {}
      mutating func sell() { if sales < 2 { sales += 1; ledger.add(1) } }
      func read() -> Int { ledger.total }
      func refund() {}
      var owed: Int { ledger.total }
    }
    /// @always
    func ledgerMatches(_ s: Shop) -> Bool { s.owed == s.sales }
    """

  func testMethodThatChangesAnObjectOfTheStateIsAnAction() throws {
    let correct = try check(shop)
    XCTAssertEqual(correct.result.status, .success)
    XCTAssertTrue(correct.notes.contains("actions: Shop.sell()\n"), correct.notes)
    let broken = try check(
      shop.replacingOccurrences(of: "func refund() {}", with: "func refund() { ledger.add(-1) }"))
    XCTAssertEqual(broken.result.violation?.name, "ledgerMatches")
  }

  func testMethodsOfAnObjectThatThePropertyGivesAreActions() throws {
    let open = shop.replacingOccurrences(of: "private let ledger", with: "let ledger")
    let broken = try check(open)
    XCTAssertEqual(broken.result.violation?.name, "ledgerMatches")
    XCTAssertTrue(broken.notes.contains("Ledger.add(_:) on ledger"), broken.notes)
    let settable = open.replacingOccurrences(of: "private(set) var total", with: "var total")
    let notes = try check(settable).notes
    XCTAssertTrue(notes.contains("code outside that sets ledger.total directly"), notes)
    let inside = open.replacingOccurrences(of: "let ledger =", with: "let ledger: Ledger! =")
    XCTAssertTrue(
      try check(inside).notes.contains("code outside that calls a method of the Ledger in ledger"))
    let object = open.replacingOccurrences(of: "struct Shop", with: "final class Shop")
      .replacingOccurrences(of: "mutating ", with: "")
    XCTAssertEqual(try check(object).result.violation?.name, "ledgerMatches")
  }

  func testFunctionThatChangesAnObjectStateIsAnAction() throws {
    let source = """
      final class Shop {
        private(set) var sales = 0
        func sell() { if sales < 2 { sales += 1 } }
        fileprivate func lose() { LOSS }
      }
      func rob(_ s: Shop) { s.lose() }
      /// @always
      func ok(_ s: Shop) -> Bool { s.sales >= 0 }
      """
    XCTAssertEqual(
      try check(source.replacingOccurrences(of: "LOSS", with: "sales = -1")).result.violation?
        .trace.count, 2)
    XCTAssertEqual(
      try check(source.replacingOccurrences(of: "LOSS", with: "sales = 0")).result.status,
      .success)
  }

  func testStaticFunctionOfAGenericStateIsAStart() throws {
    let source = """
      struct Queue<T> {
        private(set) var items: [T] = []
        init() {}
        private init(_ all: [T]) { items = all }
        mutating func push(_ x: T) { if items.count < 2 { items.append(x) } }
        static func full(_ x: T) -> Queue { Queue(ITEMS) }
      }
      /// @always
      func small(_ q: Queue<Bool>) -> Bool { q.items.count <= 2 }
      """
    XCTAssertEqual(
      try check(source.replacingOccurrences(of: "ITEMS", with: "[x, x, x]")).result.violation?
        .trace.count, 1)
    XCTAssertEqual(
      try check(source.replacingOccurrences(of: "ITEMS", with: "[x, x]")).result.status, .success)
  }

  func testStaticFunctionThatChangesAGlobalIsAnAction() throws {
    let source = """
      var total = 0
      func add() { if total < 3 { total += 1 } }
      enum Bank { static func drop() { total -= AMOUNT } }
      /// @always
      func ok() -> Bool { total >= 0 }
      """
    XCTAssertEqual(
      try check(source.replacingOccurrences(of: "AMOUNT", with: "1")).result.violation?.name, "ok")
    XCTAssertEqual(
      try check(source.replacingOccurrences(of: "AMOUNT", with: "0")).result.status, .success)
  }

  func testEveryCaseIsAStartWhenAnEnumHasAnInit() throws {
    let source = """
      enum Light {
        case red, green
        init() { self = .red }
        mutating func stop() { self = .red }
      }
      /// @always
      func ok(_ light: Light) -> Bool { light == .red }
      """
    XCTAssertEqual(try check(source).result.violation?.trace.count, 1)
  }

  func testMethodThatOnlyReachesTheSharedEmptyDictionaryIsAnAction() throws {
    let source = """
      final class Tags {
        var all: [String: Int] = ["a": 1]
        private(set) var count = 0
        func update() { count = all.mapValues { $0 + 1 }.count }
      }
      struct Label {
        private let tags = Tags()
        init() {}
        func update() { tags.update() }
        func count() -> Int { tags.count }
      }
      /// @always
      func ok(_ label: Label) -> Bool { label.count() < LIMIT }
      """
    let correct = try check(source.replacingOccurrences(of: "LIMIT", with: "2"))
    XCTAssertEqual(correct.result.status, .success)
    XCTAssertFalse(correct.notes.contains("NOT COVERED"), correct.notes)
    let broken = try check(source.replacingOccurrences(of: "LIMIT", with: "1"))
    XCTAssertEqual(broken.result.violation?.trace.count, 2)
  }

  func testFunctionsThatMakeAPlainValueAreNamed() throws {
    let checked = try check(
      """
      struct Money {
        let cents: Int
        init(_ cents: Int) { self.cents = max(0, cents) }
        private init(raw: Int) { cents = raw }
        static func debt() -> Money { Money(raw: -5) }
        func less() -> Money { Money(raw: cents - 1) }
      }
      /// @always
      func isNotNegative(_ money: Money) -> Bool { money.cents >= 0 }
      """)
    XCTAssertTrue(
      checked.notes.contains(
        "NOT COVERED by this result: values of Money that these make: static Money.debt(), Money.less()"
      ), checked.notes)
  }

  func testOtherPathsCountForRefinementContractsAndDeadlock() throws {
    let source = """
      struct Count {
        private(set) var n = 0
        init() {}
        mutating func up() { if n < 2 { n += 1 } }
      }
      func reset(_ count: inout Count) { count = Count() }
      /// @contract up
      func grows(_ before: Count, _ after: Count) -> Bool { after.n >= before.n }
      /// @always
      func ok(_ count: Count) -> Bool { count.n <= 2 }
      """
    let checked = try check(source)
    XCTAssertEqual(checked.result.status, .success)
    XCTAssertTrue(checked.notes.contains("actions: Count.up(), reset(_:)"), checked.notes)
    XCTAssertEqual(try check(source, isDeadlockChecked: true).result.status, .success)
    let stuck = source.replacingOccurrences(of: "count = Count()", with: "")
    XCTAssertEqual(try check(stuck, isDeadlockChecked: true).result.status, .deadlock)
  }

  func testASetterThatOutsideCanNotUseIsNotCalled() throws {
    for property in [
      "private(set) lazy var limit: Int = 3",
      "private(set) var limit: Int { get { 3 } set { n = newValue } }",
    ] {
      let checked = try check(
        """
        final class Page {
          private(set) var n = 0
          \(property)
          init() {}
          func up() { if n < 2 { n += 1 } }
        }
        /// @always
        func ok(_ page: Page) -> Bool { page.n >= 0 && page.n < page.limit }
        """)
      XCTAssertEqual(checked.result.status, .success, property)
      XCTAssertFalse(checked.notes.contains("setter"), checked.notes)
    }
  }
}
