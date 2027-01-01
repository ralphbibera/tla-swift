import XCTest

@testable import TLA

/// A contract stands for the code of a call that a proof can't follow, such as a recursive one.
final class SilProofCalleeTests: XCTestCase {
  private let sum = """
    func sum(_ n: Int) -> Int { n <= 0 ? 0 : n + sum(n - 1) }
    /// @contract sum
    func sums(_ n: Int, _ result: Int) -> Bool { result >= 0 }
    """

  private let parity = """
    func isEven(_ n: Int) -> Bool { n <= 0 ? n == 0 : isOdd(n - 1) }
    func isOdd(_ n: Int) -> Bool { n <= 0 ? false : isEven(n - 1) }
    /// @contract isEven
    func even(_ n: Int, _ result: Bool) -> Bool { !result || n >= 0 }
    """

  private let drain = """
    private(set) var left = 0
    private(set) var other = 0
    func fill(_ n: Int) { if n > 0 { left = n } }
    func drop() { if left > 0 { left -= 1; other = 7; drop() } }
    func drain() -> Int { drop(); return left }
    """

  func testRecursion() async throws {
    try requireSolver()
    for source in [
      sum,
      sum + "\nfunc twice(_ n: Int) -> Int { sum(n) + sum(n) }\n/// @contract twice\n"
        + "func twices(_ n: Int, _ result: Int) -> Bool { result >= 0 }",
      parity,
      // A call that has nothing to do with the state, in a file with rules about it.
      sum + """

        private(set) var total = 0
        func add(_ n: Int) { total += sum(n) }
        /// @always
        func positive() -> Bool { total >= 0 }
        """,
      """
      private(set) var left = 0
      private(set) var other = 0
      func fill(_ n: Int) { if n > 0 { left = n } }
      func drop() { if left > 0 { left -= 1; drop() } }
      func drain() -> Int { drop(); return left }
      /// @contract drop modifies left
      func drops(before: (left: Int)) -> Bool { before.left < 0 || left == 0 }
      /// @contract drain
      func drains(_ result: Int, before: (other: Int)) -> Bool { result == 0 && other == before.other }
      /// @always
      func positive() -> Bool { left >= 0 }
      """,
      """
      struct Pile {
        private(set) var size = 0
        private(set) var moves = 0
        init() {}
        mutating func add(_ n: Int) { if n > 0 { size = n } }
        mutating func empty() { if size > 0 { size -= 1; empty() } }
      }
      /// @contract empty modifies size
      func empties(_ before: Pile, _ after: Pile) -> Bool { before.size < 0 || after.size == 0 }
      /// @always
      func positive(_ pile: Pile) -> Bool { pile.size >= 0 }
      """,
      """
      enum Bad: Error { case low(Int) }
      func find(_ n: Int) throws -> Int { if n < 0 { throw Bad.low(n) }; return n < 9 ? n : try find(n - 9) }
      /// @contract find
      func finds(_ n: Int, _ outcome: Result<Int, any Error>) -> Bool {
        if case .success(let value) = outcome { return value >= 0 && value < 9 }
        return n < 0
      }
      """,
    ] {
      let isProved = try await isTestProved(source)
      XCTAssertTrue(isProved, source)
    }
  }

  func testRecursionThatBreaksItsContract() async throws {
    try requireSolver()
    for source in [
      // The case without a call, and the case with one.
      sum.replacingOccurrences(of: "result >= 0", with: "result >= 1"),
      sum.replacingOccurrences(of: "n + sum(n - 1)", with: "sum(n - 1) - 1"),
      parity.replacingOccurrences(of: "!result || n >= 0", with: "!result || n > 0"),
      // Both contracts are true of the other function's promise, and false of the code.
      parity
        .replacingOccurrences(of: "!result || n >= 0", with: "result")
        + "\n/// @contract isOdd\nfunc odd(_ n: Int, _ result: Bool) -> Bool { result }",
      // The inner call starts where the rule is broken, so it promises nothing.
      """
      private(set) var level = 0
      func read(_ k: Int) -> Int {
        if k <= 0 { return level }
        level = -1
        let found = read(k - 1)
        level = 0
        return found
      }
      /// @contract read
      func reads(_ k: Int, _ result: Int) -> Bool { result >= 0 }
      /// @always
      func positive() -> Bool { level >= 0 }
      """,
      // The inner call has an argument that the assumption leaves out.
      """
      func half(_ x: Int) -> Int { x <= 0 ? -1 : x == 1 ? 1 : half(x - 2) }
      /// @assume half
      func isPositive(x: Int) -> Bool { x > 0 }
      /// @contract half
      func halves(_ x: Int, _ result: Int) -> Bool { result > 0 }
      """,
      // The contract says nothing about `other`, which the call changes.
      drain + """

        /// @contract drop
        func drops(before: (left: Int)) -> Bool { before.left < 0 || left <= 0 }
        /// @contract drain
        func drains(_ result: Int, before: (other: Int)) -> Bool { other == before.other }
        """,
    ] {
      let isProved = try await isTestProved(source)
      XCTAssertFalse(isProved, source)
    }
  }

  func testRecursionThatCanNotBeFollowed() throws {
    for (source, reason) in [
      (
        "func loop(_ n: Int) -> Int { loop(n + 1) }\n/// @contract loop\nfunc loops(_ n: Int, _ r: Int) -> Bool { r == 99 }",
        "never ends"
      ),
      (
        "func down(_ n: Int) -> Int { n < 1 ? 0 : down(n - 1) }\n/// @always\nfunc low(_ n: Int) -> Bool { down(n) == 0 }",
        "recursive"
      ),
    ] {
      XCTAssertThrowsError(try makeTestProof(source), source) {
        XCTAssertTrue("\($0)".contains(reason), "\($0)")
      }
    }
  }

  /// Every call of `score` has 1024 paths, and two of them have too many to follow.
  private func longCode(most: Int) -> String {
    let steps = (1...10).map { "if n != \($0) { s += \($0) }" }.joined(separator: "; ")
    return """
      func score(_ n: Int) -> Int { var s = 0; \(steps); return s }
      /// @contract score
      func scores(_ n: Int, _ result: Int) -> Bool { result >= 0 && result <= 55 }
      func both(_ a: Int, _ b: Int) -> Int { score(a) + score(b) }
      /// @contract both
      func bothScore(_ a: Int, _ b: Int, _ result: Int) -> Bool { result <= \(most) }
      """
  }

  func testContractInPlaceOfLongCode() async throws {
    try requireSolver()
    let isProved = try await isTestProved(longCode(most: 110))
    XCTAssertTrue(isProved)
  }

  func testWrongContractInPlaceOfLongCode() async throws {
    try requireSolver()
    let isProved = try await isTestProved(longCode(most: 109))
    XCTAssertFalse(isProved)
  }
}
