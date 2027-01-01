import XCTest

@testable import TLA

/// Loops that fill an array, and functions that return a closure.
final class SilProofRowTests: XCTestCase {
  private let state = """
    private(set) var grid: [Int] = []
    private(set) var total = 0
    /// @always
    func isNatural() -> Bool { grid.allSatisfy { $0 >= 0 } && total >= 0 }

    """

  func testRulesThatHold() async throws {
    try requireSolver()
    for function in [
      "func fill(_ n: Int) { var row: [Int] = []; for i in 0..<n { row.append(i) }; grid = row }",
      "func fill(_ n: Int) { var row: [Int] = []; var i = 0; while i < n { row.append(i * 2); i += 1 }; grid = row }",
      "func copy(_ xs: [Int]) { var row: [Int] = []; for x in xs { row.append(x < 0 ? 0 : x) }; grid = row }",
      "func add(_ n: Int) { var row = grid; for i in 0..<n { row.append(i) }; grid = row }",
      "func last(_ n: Int) { var row: [Int] = []; for i in 0..<n { row.append(i) }; if row.count > 3 { total = row[3] - 3 } }",
      // Each element is the total at the start of its turn.
      "func fill(_ n: Int) { var row: [Int] = []; for i in 0..<n { row.append(total); total = i }; grid = row }",
      """
      private func makeFloor(_ low: Int) -> (Int) -> Int { { value in max(value, low) } }
      func add(_ n: Int) { let floor = makeFloor(0); total += floor(n) }
      """,
      """
      private func twice(_ apply: (Int) -> Void, _ n: Int) { apply(n); apply(n) }
      private func makeFloor(_ low: Int) -> (Int) -> Int { { value in max(value, low) } }
      func add(_ n: Int) { let floor = makeFloor(0); twice({ total += floor($0) }, n) }
      """,
    ] {
      let isProved = try await isTestProved(state + function)
      XCTAssertTrue(isProved, function)
    }
  }

  func testRulesThatFail() async throws {
    try requireSolver()
    for function in [
      "func fill(_ n: Int) { var row: [Int] = []; for i in 0..<n { row.append(i - 1) }; grid = row }",
      "func fill(_ n: Int) { var row: [Int] = []; for i in 0..<n { row.append(i == 99 ? -1 : i) }; grid = row }",
      "func fill(_ n: Int) { var row: [Int] = [-1]; for i in 0..<n { row.append(i) }; grid = row }",
      "func fill(_ n: Int) { var row: [Int] = []; for i in 0..<n { row.append(i); if i == 50 { row[7] = -1 } }; grid = row }",
      "func fill(_ n: Int) { var row: [Int] = []; var s = 3; for _ in 0..<n { row.append(s); s -= 1 }; grid = row }",
      "func fill(_ n: Int) { var row: [Int] = []; for i in 0..<n { row.append(i) }; row.append(-1); grid = row }",
      "func fill(_ n: Int) { var row: [Int] = []; for i in 0..<n { row.append(row.isEmpty ? 1 : row[i - 1] - 1) }; grid = row }",
      "func fill(_ n: Int) { var row: [Int] = []; for i in 0..<n { if i == 60 { row = [-1] } else { row.append(i) } }; grid = row }",
      "func fill(_ n: Int) { var row: [Int] = []; for i in 0..<n { row.append(total - 1); total = i }; grid = row }",
      "func fill(_ n: Int) { var row: [Int] = []; for i in 0..<n { if i == 40 { row.append(-1); break }; row.append(i) }; grid = row }",
      "func fill(_ n: Int) { var a: [Int] = []; var b: [Int] = [-1]; for i in 0..<n { a.append(i); b.append(i); swap(&a, &b) }; grid = a }",
      // Each turn is true by itself, and the array has one element fewer than this says.
      "func last(_ n: Int) { var row: [Int] = []; for i in 0..<n { row.append(i) }; if row.count != max(n, 0) { total = 1 } else { total = -1 } }",
      "func last(_ n: Int) { var row: [Int] = []; for i in 0..<n { row.append(i) }; if row.count > 3 { total = row[3] - 4 } }",
      """
      private func makeFloor(_ low: Int) -> (Int) -> Int { { value in max(value, low) } }
      func add(_ n: Int) { let floor = makeFloor(-1); total += floor(n) }
      """,
      """
      private func makeFloor(_ low: Int) -> (Int) -> Int { total = -low; return { value in max(value, low) } }
      func add(_ n: Int) { let floor = makeFloor(1); total += floor(0) - 1 }
      """,
      """
      private func makeReset() -> () -> Void { { total = -1 } }
      func run() { let reset = makeReset(); reset() }
      """,
    ] {
      do {
        let isProved = try await isTestProved(state + function)
        XCTAssertFalse(isProved, function)
      } catch let error as SilError {
        XCTAssertTrue(error.description.contains("stored closure"), "\(error)")
      }
    }
  }
}
