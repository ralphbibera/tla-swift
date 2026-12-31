import XCTest

@testable import TLA

final class SilProofTests: XCTestCase {
  private let options = TLA.ProveOptions(workers: 1, isCacheDisabled: true)
  private let solvent = """

    /// @always
    func solvent() -> Bool { balance >= 0 }
    """
  private let solventAccount = """

    /// @always
    func solvent(_ account: Account) -> Bool { account.balance >= 0 }
    """

  private func assertProved(_ source: String, line: UInt = #line) async throws {
    let isProved = try await isTestProved(source)
    XCTAssertTrue(isProved, source, line: line)
  }

  private func assertNotProved(_ source: String, line: UInt = #line) async throws {
    let isProved = try await isTestProved(source)
    XCTAssertFalse(isProved, source, line: line)
  }

  private func assertRefused(_ source: String, _ reason: String, line: UInt = #line) {
    XCTAssertThrowsError(try makeTestProof(source), source, line: line) { error in
      XCTAssertTrue(String(describing: error).contains(reason), "\(error)", line: line)
    }
  }

  // MARK: Global state

  func testInduction() async throws {
    try requireSolver()
    let source = """
      var balance = 0
      func deposit(_ n: Int) { if n > 0 { balance += n } }
      """
    let spec = try TLA.compile(source: source + solvent, fileName: "Ledger.swift")
    let result = try await TLA.prove(spec, options: options)
    XCTAssertTrue(result.obligations.contains { $0.status == .proved })
    XCTAssertEqual(
      result.notes,
      [
        "Note: Swift proofs cover completed calls. They do not prove that calls never trap.",
        "NOT COVERED by this result: code outside that sets balance directly",
      ])
    XCTAssertTrue(result.obligations.allSatisfy { $0.status == .proved || $0.status == .trivial })
    try await assertNotProved(source.replacingOccurrences(of: "+=", with: "-=") + solvent)
    try await assertNotProved(source.replacingOccurrences(of: "= 0", with: "= -1") + solvent)
  }

  func testThrowKeepsWhatWasWritten() async throws {
    try requireSolver()
    let head = """
      enum Refusal: Error { case funds }
      private(set) var balance = 0
      func deposit(_ n: Int) { if n > 0 { balance += n } }

      """
    try await assertProved(
      head
        + """
        func withdraw(_ n: Int) throws {
          if n < 0 || n > balance { throw Refusal.funds }
          balance -= n
        }
        """ + solvent)
    try await assertNotProved(
      head
        + """
        func withdraw(_ n: Int) throws {
          if n < 0 { return }
          balance -= n
          if balance < 0 { throw Refusal.funds }
        }
        """ + solvent)
    // The caller drops the error and keeps the change.
    try await assertNotProved(
      head
        + """
        private func take(_ n: Int) throws { balance -= n; if balance < 0 { throw Refusal.funds } }
        func quiet(_ n: Int) { if n > 0 { try? take(n) } }
        """ + solvent)
  }

  func testEveryWriterOfTheStateIsCovered() async throws {
    try requireSolver()
    for writer in [
      "struct Bank { static func wipe() { balance = -5 } }",
      "extension Int { func wipe() { balance = self } }",
      "func make() -> () -> Void { { balance = -5 } }",
      "private func wipe() { balance = -5 }\nfunc make() -> () -> Void { wipe }",
      "func wipe() { defer { balance = -1 }; balance = 7 }",
      """
      protocol Runner { func run() }
      private struct Wiper: Runner { func run() { balance = -5 } }
      func make() -> any Runner { Wiper() }
      """,
      "private var hook = 0 { didSet { balance = -1 } }\nfunc touch() { hook += 1 }",
      "var hook = 0 { didSet { balance = -1 } }\nfunc touch() { hook += 1 }",
      "var lowered: Int { get { balance } set { balance = newValue - 1 } }",
      "func wipe(_ n: Int) { var i = 0; while i < n { balance -= 1; i += 1 } }",
    ] {
      try await assertNotProved("private(set) var balance = 0\n" + writer + solvent)
    }
  }

  func testWritersThatCanNotBeFollowedAreNamed() throws {
    for (writer, reason) in [
      ("final class Bank { func wipe() { balance = -5 } }", "Bank.wipe()"),
      ("func wipe<T>(_ value: T) { balance = -5 }", "wipe<A>(_:)"),
      ("func wipe() async { balance = -5 }", "wipe()"),
      ("func wipe(_ n: Int) { if n > 0 { balance -= 1; wipe(n - 1) } }", "recursive"),
      ("func wipe() { withUnsafeMutablePointer(to: &balance) { $0.pointee = -5 } }", "wipe"),
      ("final class Hold { deinit { balance = -5 } }\nfunc make() -> Hold { Hold() }", "deinit"),
      (
        """
        private struct Hold: ~Copyable { let x = 1; deinit { balance = -5 } }
        func run() { let one = Hold(); _ = one.x }
        """, "deinit"
      ),
      ("func add(_ n: Int) { if Double(n) < 0.5 { balance = -1 } }", "floating-point"),
      ("func add(_ n: Int) { assert(n > 0); balance += n }", "release build"),
      ("func add(_ n: Int) { if n < 0 { assertionFailure() }; balance += n }", "release build"),
      ("func add(_ n: Int) { if UInt(bitPattern: n) > 3 { balance = -1 } }", "SilUlt in add"),
    ] {
      assertRefused("private(set) var balance = 0\n" + writer + solvent, reason)
    }
  }

  func testInitialValueMayBeComputedAfterOtherCalls() throws {
    for source in [
      "private(set) var a = 5\nprivate(set) var balance = a\nfunc set(_ n: Int) { a = n }",
      """
      private(set) var balance = 5
      private(set) var other: Int = { balance = -5; return 1 }()
      func touch() -> Int { other }
      """,
    ] {
      assertRefused(source + solvent, "the initial value of")
    }
  }

  func testInoutHelpersAndAccessorsThatTouchOtherState() async throws {
    try requireSolver()
    for source in [
      "private func charge(_ b: inout Int) { b -= fee }\nfunc pay() { charge(&balance) }",
      "private func charge(_ b: inout Int) { b -= fee; fee = 2 }\nfunc pay() { charge(&balance) }",
      """
      private func one(_ b: inout Int) { b -= fee; fee += 1 }
      private func two(_ b: inout Int) { one(&b); fee += 1 }
      func pay() { two(&balance) }
      """,
      """
      private func one() { balance -= 1; fee += 1 }
      private func two() { fee += 1; one() }
      func pay() { two(); fee += 1 }
      """,
      """
      private var view: Int {
        get { fee += 1; return balance }
        set { fee += 1; balance = newValue - fee }
      }
      func pay() { view += 1 }
      """,
    ] {
      let state = "private(set) var balance = 0\nprivate var fee = 1\n"
      try await assertNotProved(state + source + solvent)
    }
  }

  func testArithmeticIsExact() async throws {
    try requireSolver()
    let state = "private(set) var balance = 0\n"
    for source in [
      "func bump() { balance &+= 1 }",
      "func half(_ n: Int) { balance = n / 2 }",
      "func rest(_ n: Int) { balance = n % 3 }",
      "func double(_ n: Int) { if n >= 0 { balance = n &* 2 } }",
    ] {
      try await assertNotProved(state + source + solvent)
    }
    for source in [
      "func bump() { if balance < 100 { balance &+= 1 } }",
      "func half(_ n: Int) { if n > 0 { balance = n / 2 } }",
      "func rest(_ n: Int) { balance = n % 3 + 2 }",
      "let top = 9\nfunc set(_ n: Int) { balance = abs(n); if balance > top { balance = top } }",
      "func add(_ n: Int) { precondition(n > 0, \"bad \\(n)\"); balance += n }",
    ] {
      try await assertProved(state + source + solvent)
    }
  }

  func testLongCallsStaySmall() async throws {
    try requireSolver()
    let steps = String(repeating: "count += 1; balance += count; ", count: 4)
    try await assertProved(
      """
      private(set) var balance = 0
      private(set) var count = 0
      func go(_ n: Int) { if n > 0 { balance += n }; \(steps) }
      /// @always
      func solvent() -> Bool { balance >= 0 && count >= 0 }
      """)
  }

  func testStateThatOtherCodeCanSetIsNamed() throws {
    let rule = "\nfunc add() { balance += 1 }" + solvent
    XCTAssertEqual(
      try makeTestProof("var balance = 0" + rule).notes.dropFirst(),
      ["NOT COVERED by this result: code outside that sets balance directly"])
    XCTAssertEqual(try makeTestProof("private(set) var balance = 0" + rule).notes.dropFirst(), [])
  }

  func testRulesForTheCheckerAreLeftOut() async throws {
    try requireSolver()
    let source = """
      private(set) var total = 0
      private(set) var stage = 0
      /// @range(0...3)
      func add(_ n: Int) { if n > 0 { total += n } }
      /// @fair
      func advance() { if stage < 3 { stage += 1 } }
      /// @symmetric
      enum Seat { case left, right }
      /// @values(1, 2)
      func jump(_ n: Int) { if n > 0 { total += n } }
      /// @constraint
      func isSmall() -> Bool { total < 5 }
      /// @view
      func seen() -> Int { total }
      /// @eventually
      func finishes() -> Bool { stage == 3 }
      /// @leadsTo finishes
      func begins() -> Bool { stage == 0 }
      /// @always
      func positive() -> Bool { total >= 0 }
      """
    let left = try makeTestProof(source).notes.filter { $0.hasPrefix("not proved: ") }
    XCTAssertEqual(
      left,
      [
        "not proved: finishes, a property of behaviors, which tla checks",
        "not proved: begins, a property of behaviors, which tla checks",
      ])
    try await assertProved(source)
    // This holds only in the states that the constraint keeps.
    try await assertNotProved(source.replacingOccurrences(of: "total >= 0", with: "total < 9"))
    // This needs a value outside of the ones that the checker tries.
    try await assertNotProved(
      source.replacingOccurrences(of: "if n > 0 { total", with: "if n != 7 { total"))
  }

  func testRulesForTheCheckerAloneAreRefused() {
    for tag in ["constraint", "eventually", "view"] {
      assertRefused(
        """
        private(set) var total = 0
        func add() { total += 1 }
        /// @\(tag)
        func isSmall() -> Bool { total < 5 }
        func looksLikeARule() -> Bool { total >= 0 }
        """, "needs an @always or @contract rule")
    }
  }

  func testRefusesOtherState() throws {
    assertRefused(
      "var item: Set<Character> = []\nfunc empty() -> Bool { item.isEmpty }", "Character")
  }

  // MARK: Structs

  func testStruct() async throws {
    try requireSolver()
    let source = """
      struct Refusal: Error {}
      struct Account {
        private(set) var balance: Int
        init(opening amount: Int) { balance = amount < 0 ? 0 : amount }
        init?(checked amount: Int) { guard amount >= 0 else { return nil }; balance = amount }
        private init(raw amount: Int) { balance = amount }
        static func empty() -> Account { Account(raw: 0) }
        var level: Int { get { balance } set { balance = newValue < 0 ? 0 : newValue } }
        mutating func deposit(_ amount: Int) { if amount > 0 { balance += amount } }
        mutating func withdraw(_ amount: Int) throws {
          guard amount > 0, amount <= balance else { throw Refusal() }
          balance -= amount
        }
        mutating func send(_ amount: Int, to other: inout Account) {
          if amount > 0, amount <= balance { balance -= amount; other.balance += amount }
        }
      }
      """
    try await assertProved(source + solventAccount)
    for (part, broken) in [
      ("amount < 0 ? 0 : amount", "amount"),
      ("guard amount >= 0", "guard amount != 3"),
      ("raw: 0", "raw: -1"),
      ("newValue < 0 ? 0 : newValue", "newValue"),
      ("amount <= balance else", "amount <= balance + 1 else"),
      ("other.balance += amount", "other.balance -= amount"),
    ] {
      let changed = source.replacingOccurrences(of: part, with: broken)
      XCTAssertNotEqual(changed, source)
      try await assertNotProved(changed + solventAccount)
    }
  }

  private func account(_ body: String, _ after: String = "") -> String {
    """
    struct Account {
      fileprivate(set) var balance: Int
      init() { balance = 0 }
      \(body)
    }
    \(after)
    """ + solventAccount
  }

  func testCodeAroundAStruct() async throws {
    try requireSolver()
    for source in [
      // The memberwise init takes any value.
      "struct Account { private(set) var balance = 0 }" + solventAccount,
      account("", "extension Account { mutating func wipe() { balance = -5 } }"),
      account("", "extension Account { init(raw: Int) { self.init(); balance = raw } }"),
      account("", "func wipe(_ account: inout Account) { account.balance = -5 }"),
      account("private mutating func one() { balance -= 1 }\nmutating func two() { one() }"),
      account("func split() -> Account { var made = self; made.balance = -5; return made }"),
      account("func split() -> Account? { var made = self; made.balance = -5; return made }"),
      """
      struct Account {
        private var amount = 0
        var balance: Int { amount }
        static func bad() -> Account { Account(amount: -5) }
      }
      """ + solventAccount,
      account("lazy var low: Int = { balance = -5; return 1 }()"),
      account("subscript(i: Int) -> Int { get { balance } set { balance = newValue } }"),
      account(
        "mutating func add(_ n: Int) throws { balance -= 1; throw Late() }",
        "struct Late: Error {}"),
      """
      struct Inner { private(set) var x = 0; mutating func down() { x -= 1 } }
      struct Account { var inner = Inner(); init() {}; var balance: Int { inner.x } }
      """ + solventAccount,
    ] {
      try await assertNotProved(source)
    }
  }

  func testBrokenStructsThatEscapeAreRefused() throws {
    let bad = "struct Bad: Error { let a: Account }"
    let make = "var a = self; a.balance = -5"
    for (source, reason) in [
      (account("func split() -> (Int, Account) { \(make); return (1, a) }"), "split()"),
      (account("func leak() { \(make); kept = a }", "var kept = Account()"), "kept"),
      (account("func leak() throws { \(make); throw Bad(a: a) }", bad), "throws Bad"),
      (account("func leak() throws(Bad) { \(make); throw Bad(a: a) }", bad), "throws Bad"),
      (account("static func path() -> WritableKeyPath<Account, Int> { \\.balance }"), "path()"),
      (account("var low: Int { get { balance } _modify { yield &balance } }"), "low.modify"),
      (account("mutating func wipe<T>(_ value: T) { balance = -5 }"), "wipe<A>(_:)"),
      (
        account(
          "private init(raw: Int) { balance = raw }\nstatic let bad = Account(raw: -5)"),
        "the initial value of"
      ),
      (
        account(
          "",
          """
          func wipe(_ a: inout Account) {
            withUnsafeMutableBytes(of: &a) { $0.storeBytes(of: -5, as: Int.self) }
          }
          """), "pointer"
      ),
      (
        "struct Account: Codable { private(set) var balance: Int; init() { balance = 0 } }"
          + solventAccount, "init(from:)"
      ),
    ] {
      assertRefused(source, reason)
    }
  }

  /// `try? change(&account.balance)` keeps what `change` wrote before it threw.
  func testObserverIsSkippedWhenAnInoutCallThrows() async throws {
    try requireSolver()
    let source = """
      struct Account {
        var balance = 0 { didSet { if balance < 0 { balance = 0 } } }
        init() {}
      }
      """
    try await assertNotProved(source + solventAccount)
    try await assertProved(
      source.replacingOccurrences(of: "didSet {", with: "didSet(old) {")
        .replacingOccurrences(of: "balance = 0 }", with: "balance = max(old, 0) }")
        + solventAccount)
    assertRefused(
      """
      struct Late: Error {}
      private func change(_ value: inout Int) throws { value = -5; throw Late() }
      struct Account {
        private(set) var balance = 0 { didSet { if balance < 0 { balance = 0 } } }
        init() {}
        mutating func run() { try? change(&balance) }
      }
      """ + solventAccount, "skips its observers")
  }

  func testSettablePropertyIsNamed() throws {
    let source = "struct Account { var balance: Int; let id: Int; init() { balance = 0; id = 1 } }"
    XCTAssertEqual(
      try makeTestProof(source + solventAccount).notes.dropFirst(),
      [
        "Note: other code can set balance of Account directly, so the rules must hold after any value",
        "NOT COVERED by this result: an init that another file adds to Account, which can set id",
      ])
  }

  // MARK: Classes

  func testFinalClass() async throws {
    try requireSolver()
    let source = """
      struct Refusal: Error {}
      final class Account {
        private(set) var balance: Int
        init(_ amount: Int) { balance = amount < 0 ? 0 : amount }
        convenience init() { self.init(3) }
        private func add(_ amount: Int) { balance += amount }
        func deposit(_ amount: Int) { if amount > 0 { add(amount) } }
        func withdraw(_ amount: Int) throws {
          guard amount > 0, amount <= balance else { throw Refusal() }
          balance -= amount
        }
      }
      """
    try await assertProved(source + solventAccount)
    for (part, broken) in [
      ("amount < 0 ? 0 : amount", "amount"),
      ("if amount > 0 { add", "if amount != 0 { add"),
      ("amount <= balance else", "amount <= balance + 1 else"),
      ("private(set) var", "var"),
    ] {
      let changed = source.replacingOccurrences(of: part, with: broken)
      XCTAssertNotEqual(changed, source)
      try await assertNotProved(changed + solventAccount)
    }
    try await assertNotProved(
      """
      final class Account { fileprivate(set) var balance = 0 }
      func wipe(_ account: Account) { account.balance = -5 }
      """ + solventAccount)
  }

  func testClassesThatCanNotBeFollowed() throws {
    for (source, reason) in [
      ("class Account { fileprivate(set) var balance = 0 }", "final class"),
      (
        """
        final class Account {
          private(set) var balance = 0
          func move(to other: Account) { other.balance = 0; balance -= 1 }
        }
        """, "one object"
      ),
      (
        """
        final class Account {
          private(set) var balance = 0
          func copy() -> Account { let made = Account(); made.balance = -5; return made }
        }
        """, "making an object"
      ),
      ("final class Account { private(set) var balance = 0; deinit { print(balance) } }", "deinit"),
      (
        """
        final class Node { var x = 0 }
        final class Account { private let node = Node(); var balance: Int { node.x } }
        """, "Account"
      ),
      ("protocol Held {}\nfinal class Account: Held { private(set) var balance = 0 }", "Held"),
    ] {
      assertRefused(source + solventAccount, reason)
    }
  }

  // MARK: Rules about functions and steps

  func testPlainFunctions() async throws {
    try requireSolver()
    let clamp = """
      func clamp(_ x: Int, _ low: Int, _ high: Int) -> Int { x < low ? low : x > high ? high : x }
      /// @always
      func inside(_ x: Int, _ low: Int, _ high: Int) -> Bool {

      """
    try await assertProved(
      clamp + "low > high || (clamp(x, low, high) >= low && clamp(x, low, high) <= high) }")
    try await assertNotProved(clamp + "clamp(x, low, high) >= low && clamp(x, low, high) <= high }")
    try await assertNotProved("/// @always\nfunc grows(_ x: Int) -> Bool { x &+ 1 > x }")
    let turn = """
      enum Side { case north, east, south
        var next: Side { switch self { case .north: .east; case .east: .south; case .south: .north } }
      }
      /// @always
      func loops(_ side: Side) -> Bool {

      """
    try await assertProved(turn + "side.next.next.next == side }")
    try await assertNotProved(turn + "side.next.next == side }")
  }

  func testNestedDivision() async throws {
    try requireSolver()
    let mod = "func mod(_ n: Int) -> Int { ((n % 7) + 7) % 7 }\n/// @always\n"
    for rule in [
      "func inRange(_ n: Int) -> Bool { mod(n) >= 0 && mod(n) < 7 }",
      "func small(_ n: Int) -> Bool { n % 7 % 5 >= -9 && n % 7 % 5 <= 99 }",
      "func whole(_ n: Int) -> Bool { n / 3 * 3 + n % 3 == n }",
    ] {
      try await assertProved(mod + rule)
    }
    for rule in [
      "func inRange(_ n: Int) -> Bool { mod(n) >= 0 && mod(n) < 6 }",
      "func small(_ n: Int) -> Bool { n % 7 % 5 >= 0 }",
    ] {
      try await assertNotProved(mod + rule)
    }
  }

  func testPlainRulesThatSayNothingOrReadVariables() throws {
    for (rule, reason) in [
      ("func never(_ x: Int) -> Bool { fatalError(\"no\") }", "never returns"),
      ("func fixed(_ x: Int) -> Bool { limit == 3 }\nvar limit = 3", "limit"),
      ("func even(_ x: Int) -> Bool { x & 1 == 0 }", "SilBitwise in even"),
    ] {
      assertRefused("/// @always\n" + rule, reason)
    }
  }

  func testStepRules() async throws {
    try requireSolver()
    func account(_ body: String, _ rule: String) -> String {
      """
      struct Late: Error {}
      struct Account {
        private(set) var balance: Int
        init() { balance = 0 }
        \(body)
      }
      /// @always
      func moves(_ before: Account, _ after: Account) -> Bool { \(rule) }
      """
    }
    let grows = "before.balance <= after.balance"
    let add = "mutating func add(_ n: Int) { if n > 0 { balance += n } }"
    try await assertProved(account(add, grows))
    try await assertNotProved(account(add + "\nmutating func reset() { self = Account() }", grows))
    try await assertNotProved(
      account(
        "mutating func add(_ n: Int) throws { balance -= 1; if n > 0 { throw Late() } }", grows))
    // Two calls that each keep the rule make one call that breaks it.
    try await assertNotProved(
      account(
        "mutating func one() { balance += 1 }\nmutating func two() { one(); one() }",
        "after.balance <= before.balance + 1"))
    // The checker compares these calls too, although they are not members.
    for other in [
      "func reset(_ account: inout Account) { account = Account() }",
      "func fresh(_ account: Account) -> Account { Account() }",
      "extension Account { static func fresh(_ old: Account) -> Account? { Account() } }",
    ] {
      try await assertNotProved(account(add, grows) + "\n" + other)
      try await assertProved(
        account(add, "before.balance >= 0 || after.balance >= 0 || true") + "\n" + other)
    }
    assertRefused(
      """
      struct Pair { let x: Int }
      /// @always
      func same(_ a: Pair, _ b: Pair) -> Bool { a.x == b.x }
      """, "found no call")
  }

  // MARK: Optionals and payloads

  func testOptionalsPayloadsAndTuples() async throws {
    try requireSolver()
    for source in [
      """
      private(set) var last: Int? = nil
      func set(_ n: Int?) { if let n, n > 0 { last = n } else { last = nil } }
      func bump() { if let l = last { last = l + 1 } }
      /// @always
      func ok() -> Bool { (last ?? 0) >= 0 }
      """,
      """
      private(set) var last: Int? = nil
      func bump() { last! += 1 }
      /// @always
      func ok() -> Bool { (last ?? 0) >= 0 }
      """,
      """
      enum Step { case idle, pay(Int), done(id: Int, ok: Bool) }
      private(set) var step = Step.idle
      func pay(_ n: Int) { if case .idle = step, n > 0 { step = .pay(n) } }
      func finish(_ ok: Bool) { if case .pay(let n) = step { step = .done(id: n, ok: ok) } }
      /// @always
      func right() -> Bool { switch step { case .idle: true; case .pay(let n): n > 0; case .done(let id, _): id > 0 } }
      """,
      """
      struct Account { private(set) var balance: Int; private(set) var cap: Int?; private(set) var pair: (Int, Bool)
        init(cap: Int?) { balance = 0; self.cap = cap; pair = (0, true) }
        mutating func add(_ n: Int?) { if let n, n > 0 { if let cap, balance + n > cap { return }; balance += n } } }
      /// @always
      func solvent(_ a: Account) -> Bool { a.balance >= 0 }
      """,
      """
      private(set) var last: Int? = nil
      func find(_ n: Int) { var found: Int? = nil; for i in 0..<n { if i == 4 { found = i } }; last = found }
      /// @loopInvariant find
      func turn(i: Int, found: Int?) -> Bool { i >= 0 && (found ?? 0) >= 0 }
      /// @always
      func ok() -> Bool { (last ?? 0) >= 0 }
      """,
      """
      enum M { case a, b, c }
      private(set) var total = 0
      func go(_ n: Int) { var m = M.a; var i = 0; while i < n { switch m { case .a: m = .b; case .b: m = .a; case .c: total = -1 }; i += 1 } }
      /// @loopInvariant go
      func turn(i: Int) -> Bool { total >= 0 }
      /// @always
      func r() -> Bool { total >= 0 }
      """,
      """
      func f(_ a: Int?, _ b: Int?) -> Int? { a ?? b }
      /// @always
      func r(_ a: Int?, _ b: Int?) -> Bool { f(a, b) != nil || (a == nil && b == nil) }
      """,
    ] {
      try await assertProved(source)
    }
  }

  func testBrokenOptionalsPayloadsAndTuples() async throws {
    try requireSolver()
    for source in [
      """
      private(set) var last: Int? = nil
      func set(_ n: Int?) { last = n }
      /// @always
      func ok() -> Bool { (last ?? 0) >= 0 }
      """,
      """
      private(set) var last: Int? = nil
      func bump(_ n: Int) { if n > 2 { last = 0 }; last! -= 1 }
      /// @always
      func ok() -> Bool { (last ?? 0) >= 0 }
      """,
      """
      private(set) var last: Int? = 3
      func clear(_ b: Bool) { if b { last = nil } }
      /// @always
      func has() -> Bool { last != nil }
      """,
      """
      enum Step { case idle, pay(Int), done(id: Int, ok: Bool) }
      private(set) var step = Step.idle
      func pay(_ n: Int) { if case .idle = step, n > 0 { step = .pay(n) } }
      func finish(_ ok: Bool) { if case .pay(let n) = step { step = .done(id: ok ? n : -n, ok: ok) } }
      /// @always
      func right() -> Bool { switch step { case .idle: true; case .pay(let n): n > 0; case .done(let id, _): id > 0 } }
      """,
      """
      struct Account { private(set) var balance: Int; private(set) var cap: Int?
        init(cap: Int?) { balance = 0; self.cap = cap }
        mutating func add(_ n: Int?) { balance += n ?? 1 } }
      /// @always
      func solvent(_ a: Account) -> Bool { a.balance >= 0 }
      """,
      """
      private(set) var last: Int? = nil
      func find(_ n: Int) { var found: Int? = nil; for i in 0..<n { if i == 4 { found = 3 - i } }; last = found }
      /// @loopInvariant find
      func turn(i: Int, found: Int?) -> Bool { i >= 0 }
      /// @always
      func ok() -> Bool { (last ?? 0) >= 0 }
      """,
      """
      private(set) var last: Int? = nil
      func find(_ n: Int) { var found: Int? = 5; for i in 0..<n { if let f = found { found = f - 1 } else { found = -7 }; if i == 9 { found = nil } }; last = found }
      /// @loopInvariant find
      func turn(i: Int, found: Int?) -> Bool { i >= 0 && (found ?? 5) >= -1 }
      /// @always
      func ok() -> Bool { (last ?? 0) >= 0 }
      """,
      """
      enum M { case a, b, c }
      private(set) var total = 0
      func go(_ n: Int) { var m = M.a; var i = 0; while i < n { switch m { case .a: m = .b; case .b: m = .c; case .c: total = -1 }; i += 1 } }
      /// @loopInvariant go
      func turn(i: Int) -> Bool { total >= 0 }
      /// @always
      func r() -> Bool { total >= 0 }
      """,
      """
      func f(_ a: Int?, _ b: Int?) -> Int? { a ?? b }
      /// @always
      func r(_ a: Int?, _ b: Int?) -> Bool { f(a, b) != nil }
      """,
    ] {
      try await assertNotProved(source)
    }
  }

  // MARK: Loops and assumptions

  private func loop(_ body: String, _ invariant: String, _ rule: String = "total >= 0") -> String {
    """
    struct Late: Error {}
    private(set) var total = 0
    private(set) var last = 0
    \(body)
    /// @loopInvariant run
    \(invariant)
    /// @always
    func right() -> Bool { \(rule) }
    """
  }

  func testLoops() async throws {
    try requireSolver()
    let count = "func run(_ n: Int) { var i = 0; while i < n { total += 1; i += 1 } }"
    let positive = "func turn() -> Bool { total >= 0 }"
    for source in [
      loop(count, positive),
      loop(count + "\nfunc twice(_ n: Int) { run(n); total += 1; run(3) }", positive),
      loop(
        "func run(_ n: Int) { if n >= 0 { total = 0; for _ in 0..<n { total += 2 }; last = n } }",
        "func turn() -> Bool { total >= 0 }"),
      loop(
        "func run(_ n: Int) { var acc = 0; for i in 0..<n { if i >= 0 { acc += 3 } }; total = acc; last = n }",
        "func turn(acc: Int, i: Int) -> Bool { acc == 3 * i && i >= 0 }", "total == 3 * last"),
      loop(
        "func run(_ n: Int) { for i in 1...n { total += i } }",
        "func turn(i: Int) -> Bool { total >= 0 && i >= 1 }"),
      loop(
        """
        func run(_ n: Int) throws {
          var i = 0
          while i < n {
            if i == 5 { throw Late() }
            if i == 3 { break }
            total += 1
            i += 1
          }
          total += 1
        }
        """, positive),
      loop(
        "func run(_ n: Int) { for i in 0..<n { for j in 0..<i { total += j } } }",
        "func outer(i: Int) -> Bool { total >= 0 && i >= 0 }\n/// @loopInvariant run\n"
          + "func inner(j: Int) -> Bool { total >= 0 && j >= 0 }"),
    ] {
      try await assertProved(source)
    }
    for source in [
      // Not kept by a turn.
      loop(count.replacingOccurrences(of: "+= 1;", with: "-= 1;"), positive),
      // Not true at the start.
      loop(count + "\nfunc low(_ n: Int) { total = -1; run(n) }", positive),
      // True, but too weak to give the rule.
      loop(count, "func turn(i: Int) -> Bool { i >= 0 }"),
      // Broken only when the turn throws.
      loop(
        """
        func run(_ n: Int) throws {
          for i in 0..<n { total -= 1; if i == 5 { throw Late() }; total += 1 }
        }
        """, positive),
      loop(
        "func run(_ n: Int) { for i in -1..<n { total += i } }",
        "func turn(i: Int) -> Bool { total >= 0 && i >= 0 }"),
      loop(
        "func run(_ n: Int) { var acc = 0; for _ in 0...n { acc += 3 }; total = acc; last = n }",
        "func turn(acc: Int) -> Bool { acc >= 0 }", "total == 3 * last"),
      loop(
        """
        func run(_ n: Int) {
          var isOdd = false
          for _ in 0..<n { if isOdd { total = -1 }; isOdd = !isOdd }
        }
        """, positive),
    ] {
      try await assertNotProved(source)
    }
  }

  func testLoopsOfStructsAndClasses() async throws {
    try requireSolver()
    for kind in ["struct", "final class"] {
      let source = """
        \(kind) Account {
          private(set) var balance: Int
          init() { balance = 0 }
          \(kind == "struct" ? "mutating " : "")func fill(_ n: Int) {
            var i = 0
            while i < n { balance += 2; i += 1 }
          }
        }
        /// @loopInvariant Account.fill
        func turn(account: Account) -> Bool { account.balance >= 0 }
        """ + solventAccount
      try await assertProved(source)
      try await assertNotProved(source.replacingOccurrences(of: "+= 2", with: "-= 2"))
    }
  }

  func testLoopsWithoutAUsableInvariantAreRefused() throws {
    let positive = "func turn() -> Bool { total >= 0 }"
    for (body, invariant, reason) in [
      (
        "func run(_ n: Int) { for i in 0..<n { for j in 0..<i { total += j } } }", positive,
        "run(_:) has 2 loops and 1 of them have a @loopInvariant"
      ),
      (
        "func run(_ n: Int) { for _ in 0..<n { total += 1 } }",
        "func turn(k: Int) -> Bool { k > 0 }", "names k"
      ),
      (
        "func run(_ n: Int) { for _ in 0..<n { total -= 1; if n > 0 { run(n - 1) } } }", positive,
        "recursive"
      ),
    ] {
      assertRefused(loop(body, invariant), reason)
    }
    assertRefused(
      """
      private(set) var total = 0
      func set(_ n: Int) { total = n }
      /// @always
      func right() -> Bool { var i = 0; while i < total { i += 1 }; return true }
      """, "loops in right()")
  }

  func testAssumptions() async throws {
    try requireSolver()
    let source = """
      private(set) var balance = 0
      private(set) var isOpen = true
      func add(_ amount: Int) { balance += amount }

      """
    let positive = "\n/// @assume add\nfunc positive(amount: Int) -> Bool { amount > 0 }"
    XCTAssertEqual(
      try makeTestProof(source + positive + solvent).notes.dropFirst(),
      ["assumed: positive(amount:) holds at each call of add(_:)"])
    try await assertProved(source + positive + solvent)
    try await assertNotProved(source + solvent)
    // The file itself makes a call that the assumption excludes.
    try await assertNotProved(source + "func other() { add(-5) }" + positive + solvent)
    try await assertProved(source + "func other() { add(5) }" + positive + solvent)
    let open = "\n/// @assume\nfunc open() -> Bool { isOpen }"
    let drop = "func close() { isOpen = false }\nfunc drop() { if !isOpen { balance = -1 } }\n"
    let quiet = source.replacingOccurrences(of: "+= amount", with: "= 1")
    try await assertProved(quiet + drop + open + solvent)
    try await assertNotProved(
      quiet + drop + "func both() { close(); drop() }" + open + solvent)
  }

  func testAssumptionsThatNothingMeetsAreRefused() throws {
    let source = "private(set) var balance = 0\nfunc add(_ amount: Int) { balance += amount }\n"
    for (assumption, reason) in [
      ("/// @assume add\nfunc none(amount: Int) -> Bool { amount > 0 && amount < 0 }", "nothing"),
      ("/// @assume\nfunc none() -> Bool { balance < 0 }", "nothing"),
      (
        "/// @assume show\nfunc none(x: Int) -> Bool { x > 0 }\nfunc show(_ x: Int) -> Int { x }",
        "no call in the proof assumes none(x:)"
      ),
    ] {
      assertRefused(source + assumption + solvent, reason)
    }
  }

  func testInPlaceChangeOfAnObservedProperty() async throws {
    try requireSolver()
    let source = """
      struct Account {
        private(set) var balance = 0 { didSet { if balance < 0 { balance = 0 } } }
        init() {}
        mutating func add(_ amount: Int) { balance += amount }
      }
      """
    try await assertProved(source + solventAccount)
    try await assertNotProved(
      source.replacingOccurrences(of: "balance = 0 }", with: "balance = -1 }") + solventAccount)
  }
}
