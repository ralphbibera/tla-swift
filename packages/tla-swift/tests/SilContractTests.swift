import Foundation
import XCTest

@testable import TLA

final class SilContractTests: XCTestCase {
  private func compile(_ text: String) throws -> SilModel {
    let models = try compileGroups(text)
    XCTAssertEqual(models.count, 1)
    return models[0]
  }

  private func compileGroups(
    _ text: String, isDeadlockChecked: Bool = false
  ) throws -> [SilModel] {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).swift")
    try text.write(to: file, atomically: true, encoding: .utf8)
    defer { do { try FileManager.default.removeItem(at: file) } catch { XCTFail("\(error)") } }
    return try compileSilGroups([file.path], calls: 3, isDeadlockChecked: isDeadlockChecked)
  }

  private func check(_ model: SilModel) throws -> CheckResult {
    var options = CheckOptions(source: .text(model.module), config: .text(model.config))
    options.allowsWideIntegers = true
    options.loadModule = { $0 == silLibraryModuleName ? silLibraryModule : nil }
    return try checkSilSearch(options, model: model, check: parallelCheck, bounded: { _ in })
  }

  /// The first check that fails, or the one of the first state.
  private func check(_ text: String, isDeadlockChecked: Bool = false) throws -> CheckResult {
    let results = try compileGroups(text, isDeadlockChecked: isDeadlockChecked).map {
      try check($0)
    }
    return results.first { $0.status != .success } ?? results[0]
  }

  /// The last state that a failed check shows, on one line.
  private func lastState(_ result: CheckResult) throws -> String {
    try formatState(XCTUnwrap(result.violation?.trace.last?.state))
      .split(whereSeparator: \.isNewline).joined(separator: " ")
  }

  private func assertRefused(
    _ text: String, _ reason: String, isDeadlockChecked: Bool = false, line: UInt = #line
  ) {
    XCTAssertThrowsError(try check(text, isDeadlockChecked: isDeadlockChecked), line: line) {
      error in
      XCTAssertTrue(describeError(error).contains(reason), describeError(error), line: line)
    }
  }

  private func describeError(_ error: any Error) -> String {
    guard let failure = error as? TlaError else { return "\(error)" }
    do { return try failure.message } catch { return "\(error)" }
  }

  private let biggest = """
    func biggest(_ a: Int, _ b: Int) -> Int { a > b ? a : a }
    /// @always
    func right(_ a: Int, _ b: Int) -> Bool { biggest(a, b) >= b }
    """

  func testLawWithoutState() throws {
    let wrong = try check(biggest)
    XCTAssertEqual(wrong.violation?.name, "right")
    XCTAssertEqual(try lastState(wrong), "tried = [right |-> [a |-> -3, b |-> -2]]")
    let model = try compile(biggest.replacingOccurrences(of: "a : a", with: "a : b"))
    let right = try check(model)
    XCTAssertEqual(right.status, .success)
    XCTAssertEqual(right.distinctStates, 50)
    XCTAssertTrue(model.notes.contains("tried: right with a: -3...3; b: -3...3"), "\(model.notes)")
    XCTAssertTrue(model.notes.contains("state: none, because no rule reads any"))
  }

  func testLawThatCrashesFails() throws {
    let source = """
      func pick(_ index: Int) -> Int { [1, 2, 3][index] }
      /// @always
      /// @range(0...3)
      func small(_ index: Int) -> Bool { pick(index) < 9 }
      """
    let result = try check(source)
    XCTAssertEqual(result.status, .error)
    XCTAssertTrue(result.failure?.message.contains("Index out of range") == true)
    XCTAssertEqual(
      try check(source.replacingOccurrences(of: "0...3", with: "0...2")).status, .success)
  }

  func testLawThatBreaksAPreconditionFails() throws {
    let source = """
      func half(_ n: Int) -> Int { precondition(n >= 0); return n / 2 }
      /// @always
      func small(_ n: Int) -> Bool { half(n) < 9 }
      """
    XCTAssertEqual(try check(source).status, .error)
  }

  func testLawThatNeverSpeaksIsRefused() {
    let guarded = biggest.replacingOccurrences(
      of: "{ biggest(a, b)", with: "{ guard a > 100 else { return true }; return biggest(a, b)")
    assertRefused(guarded, "right says nothing about the values it was tried with")
    assertRefused(
      biggest.replacingOccurrences(
        of: "{ biggest(a, b)", with: "{ a < 100 || b < 9 || biggest(a, b)"),
      "right says nothing about the values it was tried with")
  }

  func testLawSpeaksWhenItCouldRefuse() throws {
    let source = """
      func isSmall(_ n: Int) -> Bool { n < 9 }
      /// @always
      func each(_ all: [Int]) -> Bool {
        for one in all { guard isSmall(one) else { return false } }
        return true
      }
      """
    XCTAssertEqual(try check(source).status, .success)
    let wrong = source.replacingOccurrences(of: "n < 9", with: "n < 2")
    XCTAssertEqual(try check(wrong).violation?.name, "each")
  }

  func testLawAboutStructsEnumsAndConstants() throws {
    let source = """
      enum Side { case left, right }
      struct Point { let x: Int; let side: Side }
      let width = 4
      func mirror(_ p: Point) -> Point {
        Point(x: width - p.x, side: p.side == .left ? .right : .left)
      }
      /// @always
      func twice(_ p: Point) -> Bool { mirror(mirror(p)).x == p.x }
      """
    XCTAssertEqual(try check(source).status, .success)
    let wrong = try check(source.replacingOccurrences(of: "width - p.x", with: "width + p.x"))
    XCTAssertEqual(wrong.violation?.name, "twice")
  }

  func testLawBesideState() throws {
    let source = """
      struct Counter {
        private(set) var n = 0
        init() {}
        mutating func up() { if n < 2 { n += 1 } }
      }
      func double(_ x: Int) -> Int { x + x }
      /// @always
      func fine(_ counter: Counter) -> Bool { counter.n <= 2 }
      /// @always
      /// @range(4...7)
      func even(_ x: Int) -> Bool { double(x) != 14 }
      """
    let wrong = try check(source)
    XCTAssertEqual(wrong.violation?.name, "even")
    XCTAssertEqual(try lastState(wrong), "tried = [even |-> [x |-> 7]]")
    let right = source.replacingOccurrences(of: "4...7", with: "4...6")
    XCTAssertEqual(try check(right).distinctStates, 3)
    XCTAssertEqual(
      try check(right.replacingOccurrences(of: "counter.n <= 2", with: "counter.n < 2"))
        .violation?.name, "fine")
    XCTAssertEqual(try check(right, isDeadlockChecked: true).status, .deadlock)
    let endless = right.replacingOccurrences(of: "n += 1 }", with: "n += 1 } else { n = 0 }")
    XCTAssertEqual(try check(endless, isDeadlockChecked: true).status, .success)
    XCTAssertEqual(
      try check(
        endless.replacingOccurrences(of: "4...6", with: "4...7"), isDeadlockChecked: true
      ).violation?.name, "even")
  }

  func testLawBesideGlobalState() throws {
    let source = """
      var n = 0
      func up() { if n < 2 { n += 1 } }
      func double(_ x: Int) -> Int { x + x }
      /// @always
      func fine() -> Bool { n <= 2 }
      /// @always
      func even(_ x: Int) -> Bool { double(x) % 2 == 0 }
      """
    XCTAssertEqual(try check(source).distinctStates, 3)
    XCTAssertEqual(
      try check(source.replacingOccurrences(of: "x + x", with: "x")).violation?.name, "even")
  }

  func testRuleThatReadsAnObjectIsCheckedInEveryState() throws {
    let source = """
      final class Box { var n = 0 }
      let box = Box()
      func up() { if box.n < 3 { box.n += 1 } }
      /// @always
      func small(_ extra: Int) -> Bool { box.n + extra < 4 }
      """
    XCTAssertEqual(try check(source).violation?.trace.count, 2)
  }

  func testLawBesideAnOverload() throws {
    let source =
      biggest + """

        private func right(_ a: Int) -> Bool { a > 0 }
        func use(_ a: Int) -> Bool { right(a) }
        """
    XCTAssertEqual(try check(source).violation?.name, "right")
  }

  func testLawRefusals() {
    let throwing = biggest.replacingOccurrences(of: "-> Bool", with: "throws -> Bool")
    assertRefused(throwing, "must not be async, throw or take inout parameters")
    assertRefused(
      """
      /// @always
      func fine(_ all: [(Int) -> Int], _ n: Int) -> Bool { all.count < 9 }
      """, "fine(_:_:) takes a Array<(Int) -> Int>")
  }

  private let bank = """
    enum BankError: Error { case low(Int) }
    struct Bank {
      private(set) var balance = 2
      private(set) var log = 0
      init() {}
      mutating func withdraw(_ amount: Int) throws -> Int {
        if amount > balance { throw BankError.low(amount) }
        if amount > 0 { balance -= amount }
        return balance
      }
    }
    /// @contract withdraw modifies balance
    func withdrawOk(
      _ amount: Int, _ result: Result<Int, Error>, _ before: Bank, _ after: Bank
    ) -> Bool {
      guard amount > 0 else { return true }
      switch result {
      case .success(let left):
        return left == after.balance && after.balance == before.balance - amount
      case .failure(BankError.low(let wanted)):
        return wanted > before.balance && after.balance == before.balance
      case .failure: return false
      }
    }
    """

  func testContractOfAThrowingMethod() throws {
    let model = try compile(bank)
    XCTAssertTrue(model.notes.contains("tried: withdrawOk with amount: -3...3"), "\(model.notes)")
    let right = try check(model)
    XCTAssertEqual(right.status, .success)
    XCTAssertEqual(right.distinctStates, 3)
  }

  func testBrokenContractShowsTheCall() throws {
    let result = try check(
      bank.replacingOccurrences(of: "balance -= amount", with: "balance -= 1"))
    XCTAssertEqual(result.violation?.name, "withdrawOk")
    XCTAssertEqual(result.violation?.trace.count, 2)
    let state = try lastState(result)
    XCTAssertTrue(state.contains("state = [balance |-> 1, log |-> 0]"), state)
    XCTAssertTrue(state.contains(#"call |-> "withdraw""#), state)
    XCTAssertTrue(state.contains("arguments |-> [amount |-> 2]"), state)
    XCTAssertTrue(state.contains("returned |-> 1"), state)
  }

  func testContractSeesTheThrownError() throws {
    let result = try check(bank.replacingOccurrences(of: "low(amount)", with: "low(0)"))
    XCTAssertEqual(result.violation?.name, "withdrawOk")
    let state = try lastState(result)
    XCTAssertTrue(
      state.contains(#"threw |-> [t |-> "BankError", v |-> [t |-> "low", v |-> 0]]"#), state)
  }

  func testContractSaysWhatTheCallModifies() throws {
    let source = bank.replacingOccurrences(
      of: "return balance\n", with: "log = 1; return balance\n")
    let result = try check(source)
    XCTAssertEqual(result.violation?.name, "withdrawOk")
    XCTAssertTrue(try lastState(result).contains(#"alsoModified |-> {"log"}"#))
    XCTAssertEqual(
      try check(source.replacingOccurrences(of: "modifies balance", with: "modifies log, balance"))
        .status, .success)
    XCTAssertEqual(
      try check(source.replacingOccurrences(of: " modifies balance", with: "")).status, .success)
    assertRefused(
      source.replacingOccurrences(of: "modifies balance", with: "modifies total"),
      "modifies total, which is not one of: balance, log")
  }

  func testContractThatNoCallMeetsIsRefused() {
    assertRefused(
      bank.replacingOccurrences(of: "guard amount > 0", with: "guard amount > 9"),
      "withdrawOk says nothing about the values it was tried with")
    assertRefused(
      """
      func pick(_ index: Int) -> Int { [1][index + 9] }
      /// @skipsCrashes
      /// @contract pick
      func positive(_ index: Int, _ result: Int) -> Bool { result > 0 }
      """, "positive says nothing about the values it was tried with")
  }

  func testContractOfAFunctionWithoutState() throws {
    let source = """
      struct ByZero: Error {}
      func divide(_ a: Int, _ b: Int) throws -> Int {
        if b == 0 { throw ByZero() }
        return a / b
      }
      /// @contract divide
      func divided(_ a: Int, _ b: Int, _ result: Result<Int, Error>) -> Bool {
        switch result {
        case .success(let quotient): return b != 0 && abs(quotient) <= abs(a)
        case .failure: return b == 0
        }
      }
      """
    XCTAssertEqual(try check(source).status, .success)
    let result = try check(source.replacingOccurrences(of: "a / b", with: "a * b"))
    XCTAssertEqual(result.violation?.name, "divided")
    XCTAssertEqual(
      try check(source.replacingOccurrences(of: "if b == 0", with: "if b == 9")).status, .error)
  }

  func testContractWithTuples() throws {
    let source = """
      func order(_ pair: (Int, Int)) -> (low: Int, high: Int) {
        pair.0 < pair.1 ? pair : (pair.1, pair.0)
      }
      /// @contract order
      func ordered(_ pair: (Int, Int), _ result: (low: Int, high: Int)) -> Bool {
        result.low <= result.high
      }
      """
    XCTAssertEqual(try check(source).status, .success)
    XCTAssertEqual(
      try check(source.replacingOccurrences(of: "(pair.1, pair.0)", with: "pair")).violation?.name,
      "ordered")
  }

  func testContractOfAGlobalFunction() throws {
    let source = """
      var balance = 2
      var log = 0
      func withdraw(_ amount: Int) -> Bool {
        guard amount > 0, amount <= balance else { return false }
        balance -= amount
        return true
      }
      /// @contract withdraw modifies balance
      func withdrawOk(_ amount: Int, _ done: Bool, before: (balance: Int, log: Int)) -> Bool {
        balance == (done ? before.balance - amount : before.balance)
      }
      """
    XCTAssertEqual(try check(source).status, .success)
    XCTAssertEqual(
      try check(source.replacingOccurrences(of: "-= amount", with: "-= 1")).violation?.name,
      "withdrawOk")
    let logged = source.replacingOccurrences(of: "return true", with: "log = 1; return true")
    XCTAssertTrue(try lastState(check(logged)).contains(#"alsoModified |-> {"log"}"#))
    assertRefused(
      source.replacingOccurrences(of: "log: Int)", with: "lag: Int)"),
      "before.lag is not a global variable")
    assertRefused(
      source.replacingOccurrences(of: "log: Int)", with: "log: Bool)"),
      "before.log is a Bool, but the global variable is a Int")
  }

  func testContractWithOneGlobalInAStruct() throws {
    let source = """
      struct Before { let count: Int }
      var count = 0
      func up() { if count < 4 { count += 1 } }
      /// @contract up
      func upOk(before: Before) -> Bool { count == before.count + 1 || before.count == 4 }
      """
    XCTAssertEqual(try check(source).distinctStates, 5)
    let result = try check(source.replacingOccurrences(of: " || before.count == 4", with: ""))
    XCTAssertEqual(result.violation?.trace.count, 6)
  }

  func testContractsBesideRulesAndPureMethods() throws {
    let source = """
      struct Stack {
        private(set) var items: [Int] = []
        init() {}
        mutating func push(_ item: Int) { if items.count < 2 { items.append(item) } }
        func top() -> Int? { items.last }
      }
      func double(_ n: Int) -> Int { n + n }
      /// @always
      func small(_ stack: Stack) -> Bool { stack.items.count <= 2 }
      /// @contract top modifies nothing
      func topOk(_ result: Int?, _ before: Stack, _ after: Stack) -> Bool {
        result == before.items.last
      }
      /// @contract push
      func pushOk(_ item: Int, _ before: Stack, _ after: Stack) -> Bool {
        after.items.count >= before.items.count
      }
      /// @contract double
      func doubled(_ n: Int, _ result: Int) -> Bool { result == 2 * n }
      """
    XCTAssertEqual(try check(source).status, .success)
    XCTAssertEqual(
      try check(source.replacingOccurrences(of: "{ items.last }", with: "{ items.first }"))
        .violation?.name, "topOk")
    XCTAssertEqual(
      try check(source.replacingOccurrences(of: "n + n", with: "n + 2")).violation?.name, "doubled")
  }

  func testContractWithReturnedValuesAndTemporaryObjects() throws {
    let source = """
      struct Token { fileprivate let id: Int }
      struct Desk {
        private(set) var next = 1
        private(set) var open: [Int] = []
        init() {}
        mutating func take() -> Token {
          next += 1
          open.append(next)
          return Token(id: next)
        }
        mutating func close(_ token: Token) -> Bool {
          let had = open.contains(token.id)
          open.removeAll { $0 == token.id }
          return had
        }
      }
      /// @contract close modifies open
      func closed(_ token: Token, _ had: Bool, _ before: Desk, _ after: Desk) -> Bool {
        after.open == before.open.filter { $0 != token.id }
          && had == (after.open.count < before.open.count)
      }
      """
    let model = try compile(source)
    XCTAssertTrue(
      model.notes.contains("tried: closed with token: values that earlier calls returned"),
      "\(model.notes)")
    XCTAssertEqual(try check(model).status, .success)
    XCTAssertEqual(
      try check(source.replacingOccurrences(of: "return had", with: "return true")).violation?.name,
      "closed")
  }

  func testContractOfAFunctionThatReturnsAnObject() throws {
    let source = """
      final class Node { let depth: Int; init(_ depth: Int) { self.depth = depth } }
      func grow(_ n: Int) -> Node { Node(n + 1) }
      /// @contract grow
      func grown(_ n: Int, _ node: Node) -> Bool { node.depth == n + 1 }
      """
    XCTAssertEqual(try check(source).status, .success)
    XCTAssertEqual(
      try check(source.replacingOccurrences(of: "Node(n + 1)", with: "Node(n)")).violation?.name,
      "grown")
  }

  func testContractsAboutAnotherStateThanTheRules() throws {
    let program = """
      var n = 0
      struct A { private(set) var m = 0; init() {}; mutating func up() { m = 1 } }
      func set() { n = 1 }

      """
    let method = """
      /// @always
      func fine() -> Bool { n < 2 }
      /// @contract up
      func ok(_ before: A, _ after: A) -> Bool { after.m == 1 }
      """
    let global = """
      /// @always
      func fine(_ a: A) -> Bool { a.m < 2 }
      /// @contract set
      func ok() -> Bool { n == 1 }
      """
    for rules in [method, global] {
      XCTAssertEqual(try check(program + rules).status, .success)
      for (right, wrong) in [("m = 1", "m = 2"), ("n = 1", "n = 2")] {
        let isContract = (right == "m = 1") == (rules == method)
        XCTAssertEqual(
          try check(program.replacingOccurrences(of: right, with: wrong) + rules).violation?.name,
          isContract ? "ok" : "fine")
      }
    }
  }

  func testContractRefusals() {
    let ok = "func ok(_ n: Int, _ r: Int) -> Bool { r > n }"
    assertRefused(
      "func up(_ n: Int) -> Int { n + 1 }\n/// @contract down\n\(ok)",
      "needs one function named down")
    assertRefused(
      "private func up(_ n: Int) -> Int { n + 1 }\n/// @contract up\n\(ok)",
      "needs one function named up")
    assertRefused(
      "func up(_ n: Int) -> Int { n + 1 }\n/// @contract\n\(ok)", "invalid @contract on ok")
    assertRefused(
      "func up(_ n: Int) -> Int { n + 1 }\n/// @contract up modifies\n\(ok)", "invalid @contract")
    assertRefused(
      "func up(_ n: Int) -> String { \"\" }\n/// @contract up\n\(ok)",
      "must take in this order the arguments (Int), then the outcome (String)")
    assertRefused("func up(_ n: Int) async -> Int { n }\n/// @contract up\n\(ok)", "is async")
    assertRefused("func up<T>(_ n: T) -> T { n }\n/// @contract up\n\(ok)", "is generic")
    assertRefused("func up(_ n: inout Int) {}\n/// @contract up\n\(ok)", "takes an inout parameter")
    assertRefused(
      "struct A { static func up(_ n: Int) -> Int { n } }\n/// @contract up\n\(ok)", "is static")
    assertRefused(
      "func up(_ n: Int) {}\n/// @contract up\nfunc ok(_ n: Int) -> Bool { n > 0 }",
      "takes neither the outcome of up(_:) nor a state")
    assertRefused(
      """
      final class Box { private(set) var n = 0; init() {}; func up() { n = 1 } }
      /// @contract up
      func ok(_ before: Box, _ after: Box) -> Bool { after.n > 0 }
      """, "a method of a class is the same object")
    assertRefused(
      """
      final class Box { var n = 0 }
      var box = Box()
      func up() { box.n = 1 }
      /// @contract up
      func ok() -> Bool { box.n > 0 }
      """, "reads objects of a class")
  }

  func testStepRuleOnGlobalsWithAValue() throws {
    let source = """
      var count = 0
      var last = 0
      func add(_ n: Int) { if n > 0 && count < 5 { last = count; count += n } }
      /// @always
      func grows(before: (count: Int)) -> Bool { count > before.count }
      /// @always
      func remembers(before: (count: Int, last: Int)) -> Bool { last == before.count }
      """
    let right = try check(source)
    XCTAssertEqual(right.status, .success)
    XCTAssertGreaterThan(right.distinctStates, 5)
    let wrong = try check(source.replacingOccurrences(of: "count += n", with: "count -= n"))
    XCTAssertEqual(wrong.violation?.name, "grows")
    XCTAssertEqual(wrong.violation?.trace.count, 2)
    let forgets = source.replacingOccurrences(of: "last = count; ", with: "")
    XCTAssertEqual(try check(forgets).violation?.name, "remembers")
  }

  func testStepRuleOnAGlobalStruct() throws {
    let source = """
      typealias Total = Int
      struct Till { var coins = 3; mutating func take() { if coins > 0 { coins -= 1 } } }
      var till = Till()
      var taken: Total = 0
      func take() { if till.coins > 0 { till.take(); taken += 1 } }
      /// @always
      func balanced(before: (till: Till, taken: Total)) -> Bool {
        till.coins + taken == before.till.coins + before.taken
      }
      """
    XCTAssertEqual(try check(source).distinctStates, 4)
    XCTAssertEqual(
      try check(source.replacingOccurrences(of: "taken += 1", with: "taken += 2")).violation?.name,
      "balanced")
  }

  func testStepConstraintOnGlobalsWithAValue() throws {
    let source = """
      var count = 0
      func set(_ n: Int) { count = n }
      /// @constraint
      func slow(before: (count: Int)) -> Bool { count == before.count + 1 }
      /// @always
      func small() -> Bool { count < 9 }
      """
    XCTAssertEqual(try check(source).distinctStates, 4)
  }

  func testStepRuleRefusals() {
    let source = """
      var count = 0
      func up() { if count < 3 { count += 1 } }
      /// @always
      func grows(before: (count: Int)) -> Bool { count > before.count }
      """
    assertRefused(
      source.replacingOccurrences(of: "(count: Int)", with: "(total: Int)").replacingOccurrences(
        of: "before.count", with: "before.total"), "before.total is not a global variable")
    assertRefused(
      source.replacingOccurrences(of: "@always", with: "@eventually"),
      "must be @always or @constraint")
    assertRefused(
      source.replacingOccurrences(of: "grows(before", with: "grows(_ n: Int, before"),
      "must be @always or @constraint and take nothing else")
    assertRefused(
      """
      final class Box { var n = 0 }
      var box = Box()
      var count = 0
      func up() { box.n += 1; count = 1 }
      /// @always
      func grows(before: (count: Int)) -> Bool { box.n > before.count }
      """, "reads objects of a class")
  }

  func testContractWithOneGlobalPart() throws {
    let source = """
      var count = 0
      func up() { if count < 4 { count += 1 } }
      /// @contract up
      func upOk(before: (count: Int)) -> Bool { count == min(before.count + 1, 4) }
      """
    XCTAssertEqual(try check(source).status, .success)
    XCTAssertEqual(
      try check(source.replacingOccurrences(of: "+= 1", with: "+= 2")).violation?.name, "upOk")
  }
}
