import XCTest

@testable import TLA

final class SilProofContractTests: XCTestCase {
  func testContractsAndRulesWithBefore() async throws {
    try requireSolver()
    for source in [
      """
      enum Refusal: Error { case funds }
      struct Account { private(set) var balance: Int; private(set) var log: Int
        init() { balance = 0; log = 0 }
        mutating func withdraw(_ n: Int) throws { guard n > 0, n <= balance else { throw Refusal.funds }; balance -= n; log += 1 }
        mutating func take(_ n: Int) -> Bool { if n > 0 && n <= balance { balance -= n; return true }; return false }
        func half() -> Int { balance / 2 } }
      /// @contract take modifies balance
      func takes(_ n: Int, _ ok: Bool, _ before: Account, _ after: Account) -> Bool { after.balance == before.balance - (ok ? n : 0) }
      """,
      """
      enum Refusal: Error { case funds }
      struct Account { private(set) var balance: Int; private(set) var log: Int
        init() { balance = 0; log = 0 }
        mutating func withdraw(_ n: Int) throws { guard n > 0, n <= balance else { throw Refusal.funds }; balance -= n; log += 1 }
        mutating func take(_ n: Int) -> Bool { if n > 0 && n <= balance { balance -= n; return true }; return false }
        func half() -> Int { balance / 2 } }
      /// @contract withdraw modifies balance, log
      func w(_ n: Int, _ r: Result<Void, any Error>, _ before: Account, _ after: Account) -> Bool { switch r { case .success: after.balance == before.balance - n; case .failure: after.balance == before.balance && after.log == before.log } }
      """,
      """
      func clamp(_ x: Int) -> Int { x < 0 ? 0 : x }
      /// @contract clamp
      func c(_ x: Int, _ r: Int) -> Bool { r >= 0 && r >= x }
      """,
      """
      enum Refusal: Error { case funds }
      struct Account { private(set) var balance: Int; private(set) var log: Int
        init() { balance = 0; log = 0 }
        mutating func withdraw(_ n: Int) throws { guard n > 0, n <= balance else { throw Refusal.funds }; balance -= n; log += 1 }
        mutating func take(_ n: Int) -> Bool { if n > 0 && n <= balance { balance -= n; return true }; return false }
        func half() -> Int { balance / 2 } }
      /// @contract half
      func h(_ r: Int) -> Bool { r >= 0 }
      /// @always
      func solvent(_ a: Account) -> Bool { a.balance >= 0 }
      """,
      """
      private(set) var count = 0
      private(set) var total = 0
      func add(_ n: Int) { if n > 0 { count += 1; total += n } }
      func reset() { count = 0; total = 0 }
      /// @contract add modifies count, total
      func adds(_ n: Int, before: (count: Int, total: Int)) -> Bool { total >= before.total && count - before.count <= 1 }
      """,
      """
      private(set) var count = 0
      private(set) var total = 0
      func add(_ n: Int) { if n > 0 { count += 1; total += n } }
      func reset() { count = 0; total = 0 }
      /// @contract add
      func adds(_ n: Int, before: (count: Int)) -> Bool { n > 0 ? count == before.count + 1 : count == before.count }
      """,
      """
      struct Q { private(set) var items: [Int]; init() { items = [] }
        mutating func push(_ n: Int) { items.append(n) }
        mutating func pop() -> Int? { items.popLast() } }
      /// @contract push
      func pushes(_ n: Int, _ b: Q, _ a: Q) -> Bool { a.items == b.items + [n] }
      /// @contract pop
      func pops(_ r: Int?, _ b: Q, _ a: Q) -> Bool { b.items.isEmpty ? r == nil : r == b.items.last && a.items.count == b.items.count - 1 }
      """,
      """
      func sum(_ n: Int) -> Int { var i = 0; while i < n { i += 1 }; return i }
      /// @loopInvariant sum
      func turn(i: Int, n: Int) -> Bool { i >= 0 && (i <= n || i == 0) }
      /// @contract sum
      func s(_ n: Int, _ r: Int) -> Bool { n < 0 ? r == 0 : r == n }
      """,
      """
      private(set) var count = 0
      private(set) var total = 0
      func add(_ n: Int) { if n > 0 { count += 1; total += n } }
      func reset() { count = 0; total = 0 }
      /// @always
      func grows(before: (count: Int, total: Int)) -> Bool { count == 0 || (count > before.count && total > before.total) }
      /// @always
      func ok() -> Bool { count >= 0 && total >= 0 }
      """,
      """
      private(set) var count = 0
      func add() { count += 1 }
      /// @always
      func grows(before: (count: Int)) -> Bool { count > before.count }
      """,
    ] {
      let isProved = try await isTestProved(source)
      XCTAssertTrue(isProved, source)
    }
  }

  func testBrokenContractsAndRulesWithBefore() async throws {
    try requireSolver()
    for source in [
      """
      enum Refusal: Error { case funds }
      struct Account { private(set) var balance: Int; private(set) var log: Int
        init() { balance = 0; log = 0 }
        mutating func withdraw(_ n: Int) throws { guard n > 0, n <= balance else { throw Refusal.funds }; balance -= n; log += 1 }
        mutating func take(_ n: Int) -> Bool { if n > 0 && n <= balance { balance -= n; return true }; return false }
        func half() -> Int { balance / 2 } }
      /// @contract take
      func takes(_ n: Int, _ ok: Bool, _ before: Account, _ after: Account) -> Bool { after.balance == before.balance - n }
      """,
      """
      enum Refusal: Error { case funds }
      struct Account { private(set) var balance: Int; private(set) var log: Int
        init() { balance = 0; log = 0 }
        mutating func withdraw(_ n: Int) throws { guard n > 0, n <= balance else { throw Refusal.funds }; balance -= n; log += 1 }
        mutating func take(_ n: Int) -> Bool { if n > 0 && n <= balance { balance -= n; return true }; return false }
        func half() -> Int { balance / 2 } }
      /// @contract withdraw modifies balance
      func w(_ n: Int, _ r: Result<Void, any Error>, _ before: Account, _ after: Account) -> Bool { after.balance <= before.balance }
      """,
      """
      enum Refusal: Error { case funds }
      struct Account { private(set) var balance: Int; private(set) var log: Int
        init() { balance = 0; log = 0 }
        mutating func withdraw(_ n: Int) throws { guard n > 0, n <= balance else { throw Refusal.funds }; balance -= n; log += 1 }
        mutating func take(_ n: Int) -> Bool { if n > 0 && n <= balance { balance -= n; return true }; return false }
        func half() -> Int { balance / 2 } }
      /// @contract withdraw
      func w(_ n: Int, _ r: Result<Void, any Error>, _ before: Account, _ after: Account) -> Bool { switch r { case .success: after.log == before.log; case .failure: after.balance == before.balance } }
      """,
      """
      func clamp(_ x: Int) -> Int { x < 0 ? 0 : x }
      /// @contract clamp
      func c(_ x: Int, _ r: Int) -> Bool { r > x || x > 5000 }
      """,
      """
      enum Refusal: Error { case funds }
      struct Account { private(set) var balance: Int; private(set) var log: Int
        init() { balance = 0; log = 0 }
        mutating func withdraw(_ n: Int) throws { guard n > 0, n <= balance else { throw Refusal.funds }; balance -= n; log += 1 }
        mutating func take(_ n: Int) -> Bool { if n > 0 && n <= balance { balance -= n; return true }; return false }
        func half() -> Int { balance / 2 } }
      /// @contract half
      func h(_ r: Int) -> Bool { r >= 0 }
      """,
      """
      private(set) var count = 0
      private(set) var total = 0
      func add(_ n: Int) { if n > 0 { count += 1; total += n } }
      func reset() { count = 0; total = 0 }
      /// @contract add modifies count
      func adds(_ n: Int, before: (count: Int, total: Int)) -> Bool { total >= before.total }
      """,
      """
      private(set) var count = 0
      private(set) var total = 0
      func add(_ n: Int) { if n > 0 { count += 1; total += n } }
      func reset() { count = 0; total = 0 }
      /// @always
      func grows(before: (count: Int)) -> Bool { count >= before.count }
      /// @always
      func ok() -> Bool { count >= 0 }
      """,
      """
      struct Q { private(set) var items: [Int]; init() { items = [] }
        mutating func push(_ n: Int) { items.insert(n, at: 0) } }
      /// @contract push
      func pushes(_ n: Int, _ b: Q, _ a: Q) -> Bool { a.items == b.items + [n] }
      """,
    ] {
      let isProved = try await isTestProved(source)
      XCTAssertFalse(isProved, source)
    }
  }

  func testContractsThatSayNothingAreRefused() throws {
    for (source, reason) in [
      (
        """
        enum Refusal: Error { case funds }
        struct Account { private(set) var balance: Int; private(set) var log: Int
          init() { balance = 0; log = 0 }
          mutating func withdraw(_ n: Int) throws { guard n > 0, n <= balance else { throw Refusal.funds }; balance -= n; log += 1 }
          mutating func take(_ n: Int) -> Bool { if n > 0 && n <= balance { balance -= n; return true }; return false }
          func half() -> Int { balance / 2 } }
        /// @contract take
        func takes(_ n: Int, _ ok: Bool) -> Bool { if n * 0 == 0 { return true }; return ok }
        """, "says nothing"
      ),
      (
        """
        var count: Int
        func add() { count += 1 }
        /// @always
        func ok() -> Bool { count >= 0 }
        """, "no initial value"
      ),
    ] {
      XCTAssertThrowsError(try makeTestProof(source), source) {
        XCTAssertTrue("\($0)".contains(reason), "\($0)")
      }
    }
  }
}
