import XCTest

@testable import TLA

final class SilProofArrayTests: XCTestCase {
  func testCallsThatKeepEachElement() async throws {
    try requireSolver()
    for source in [
      """
      private(set) var items: [Int] = []
      func add(_ n: Int) { if n > 0 { items.append(n) } }
      func drop() { items.removeLast() }
      func pop() -> Int? { items.popLast() }
      func del(_ i: Int) { items.remove(at: i) }
      func first() { items.removeFirst() }
      func clear() { items = [] }
      func ins(_ n: Int, _ i: Int) { if n > 5 { items.insert(n, at: i) } }
      func more(_ n: Int) { if n > 5 { items += [n, n - 5] } }
      /// @always
      func ok() -> Bool { items.allSatisfy { $0 > 0 } }
      """,
      """
      private(set) var items: [Int] = []
      func add(_ n: Int) { if n > 0 { items.append(n) } }
      func set(_ i: Int, _ n: Int) { if n > 0 { items[i] = n } }
      func bump(_ i: Int) { items[i] += 1 }
      /// @always
      func ok() -> Bool { items.allSatisfy { $0 > 0 } }
      """,
      """
      private(set) var items: [Int] = []
      private(set) var count = 0
      func add(_ n: Int) { items.append(n); count += 1 }
      func drop() { if let _ = items.popLast() { count -= 1 } }
      func del(_ i: Int) { items.remove(at: i); count -= 1 }
      /// @always
      func ok() -> Bool { items.count == count }
      """,
      """
      private(set) var items: [Int] = []
      private(set) var total = 0
      func add(_ n: Int) { if n > 0 { items.append(n) } }
      func sum() { var t = 0; for x in items { t += x }; total = t }
      /// @loopInvariant sum
      func turn(t: Int) -> Bool { t >= 0 && items.allSatisfy { $0 > 0 } }
      /// @always
      func ok() -> Bool { total >= 0 && items.allSatisfy { $0 > 0 } }
      """,
      """
      private(set) var items: [Int] = []
      func add(_ n: Int) { if n > 0 { items.append(n) } }
      func cap() { for i in items.indices { if items[i] > 5 { items[i] = 5 } } }
      /// @loopInvariant cap
      func turn(i: Int) -> Bool { i >= 0 && items.allSatisfy { $0 > 0 } }
      /// @always
      func ok() -> Bool { items.allSatisfy { $0 > 0 } }
      """,
      """
      private(set) var items: [Int] = []
      func fill(_ n: Int) { var out: [Int] = []; for i in 0..<n { out.append(i + 1) }; items = out }
      /// @loopInvariant fill
      func turn(i: Int, out: [Int]) -> Bool { i >= 0 && out.allSatisfy { $0 > 0 } }
      /// @always
      func ok() -> Bool { items.allSatisfy { $0 > 0 } }
      """,
      """
      private(set) var items: [Int] = []
      func add(_ n: Int) { if n > 0 { items.append(n) } }
      func swap(_ i: Int, _ j: Int) { items.swapAt(i, j) }
      /// @always
      func ok() -> Bool { items.allSatisfy { $0 > 0 } }
      """,
    ] {
      let isProved = try await isTestProved(source)
      XCTAssertTrue(isProved, source)
    }
  }

  func testArraysOfValuesAndParameters() async throws {
    try requireSolver()
    for source in [
      """
      struct Line { var price: Int; var count: Int; var note: Int? }
      struct Cart { private(set) var lines: [Line]; init() { lines = [] }
        mutating func add(_ p: Int, _ n: Int?) { if p >= 0 { lines.append(Line(price: p, count: 1, note: n)) } }
        mutating func more(_ i: Int) { lines[i].count += 1 }
        mutating func note(_ i: Int) { lines[i].note = nil } }
      /// @always
      func ok(_ c: Cart) -> Bool { c.lines.allSatisfy { $0.price >= 0 && $0.count > 0 } }
      """,
      """
      private(set) var items: [Int] = []
      func set(_ xs: [Int]) { if xs.allSatisfy({ $0 > 0 }) { items = xs } }
      /// @always
      func ok() -> Bool { items.allSatisfy { $0 > 0 } }
      """,
      """
      /// @always
      func r(_ a: [Int], _ b: [Int], _ i: Int) -> Bool { a != b || a[i] == b[i] }
      """,
      """
      private(set) var items: [Int] = []
      private(set) var low = 0
      func put(_ n: Int) { if n > low { items.append(n) } }
      func fall(_ n: Int) { if n < low { low = n } }
      /// @always
      func ok() -> Bool { items.allSatisfy { $0 > low } }
      """,
      """
      private(set) var items: [Int] = []
      func go(_ i: Int, _ j: Int) { items[i] = 1; items[j] = 2; if items[i] == 1 || i == j { return }; items = [-5] }
      /// @always
      func ok() -> Bool { items.allSatisfy { $0 > 0 } }
      """,
      """
      private(set) var rows: [[Int]] = []
      func add(_ r: [Int]) { if !r.isEmpty { rows.append(r) } }
      func set(_ i: Int, _ j: Int) { rows[i][j] = -1 }
      /// @always
      func ok() -> Bool { rows.allSatisfy { !$0.isEmpty } }
      """,
      """
      private(set) var items: [Int?] = []
      func put(_ n: Int?) { if n != nil { items.append(n) } }
      func rot(_ i: Int, _ j: Int) { items[i] = items[j] }
      /// @always
      func ok() -> Bool { items.allSatisfy { $0 != nil } }
      """,
      """
      struct Log { private(set) var lines: [Int]; init() { lines = [] }
        mutating func add(_ p: Int) { lines.append(p) } }
      /// @always
      func grows(_ before: Log, _ after: Log) -> Bool { before.lines.count < after.lines.count }
      """,
    ] {
      let isProved = try await isTestProved(source)
      XCTAssertTrue(isProved, source)
    }
  }

  func testCallsThatBreakAnElement() async throws {
    try requireSolver()
    for source in [
      """
      private(set) var items: [Int] = []
      func add(_ n: Int) { if n > 0 { items.append(n) } }
      func low(_ i: Int) { items[i] -= 1 }
      /// @always
      func ok() -> Bool { items.allSatisfy { $0 > 0 } }
      """,
      """
      private(set) var items: [Int] = []
      func ins(_ n: Int, _ i: Int) { items.insert(n, at: i) }
      /// @always
      func ok() -> Bool { items.allSatisfy { $0 > 0 } }
      """,
      """
      private(set) var items: [Int] = []
      func more(_ n: Int) { if n > 5 { items += [n, n - 6] } }
      /// @always
      func ok() -> Bool { items.allSatisfy { $0 > 0 } }
      """,
      """
      private(set) var items: [Int] = []
      private(set) var count = 0
      func add(_ n: Int) { items.append(n); count += 1 }
      func drop() { _ = items.popLast(); count -= 1 }
      /// @always
      func ok() -> Bool { items.count == count }
      """,
      """
      private(set) var items: [Int] = []
      func add(_ n: Int) { items.append(n) }
      func del(_ i: Int) { items.remove(at: i) }
      /// @always
      func ok() -> Bool { items.isEmpty || items[0] != 7 }
      """,
      """
      private(set) var items: [Int] = []
      private(set) var total = 0
      func add(_ n: Int) { items.append(n) }
      func sum() { var t = 0; for x in items { t += x }; total = t }
      /// @loopInvariant sum
      func turn(t: Int) -> Bool { t >= 0 }
      /// @always
      func ok() -> Bool { total >= 0 }
      """,
      """
      private(set) var items: [Int] = []
      func add(_ n: Int) { if n > 0 { items.append(n) } }
      func cap() { for i in items.indices { if items[i] > 5 { items[i] = i } } }
      /// @loopInvariant cap
      func turn(i: Int) -> Bool { i >= 0 && items.allSatisfy { $0 > 0 } }
      /// @always
      func ok() -> Bool { items.allSatisfy { $0 > 0 } }
      """,
      """
      private(set) var items: [Int] = []
      func fill(_ n: Int) { var out: [Int] = []; for i in 0..<n { out.append(i) }; items = out }
      /// @loopInvariant fill
      func turn(i: Int, out: [Int]) -> Bool { i >= 0 && out.allSatisfy { $0 > 0 } }
      /// @always
      func ok() -> Bool { items.allSatisfy { $0 > 0 } }
      """,
      """
      private(set) var items: [Int] = []
      func fill(_ n: Int) { var out: [Int] = []; for i in 0..<n { out.append(i) }; items = out }
      /// @loopInvariant fill
      func turn(i: Int) -> Bool { i >= 0 }
      /// @always
      func ok() -> Bool { items.count < 1 }
      """,
      """
      private(set) var items: [Int] = []
      func add(_ n: Int) { if n > 0 { items.append(n) } }
      func swap(_ i: Int, _ j: Int) { items.swapAt(i, j); if items.count > 1 && items[i] > items[j] { items[j] -= 1; items[j] -= 1 } }
      /// @always
      func ok() -> Bool { items.allSatisfy { $0 > 0 } }
      """,
    ] {
      let isProved = try await isTestProved(source)
      XCTAssertFalse(isProved, source)
    }
  }

  func testBrokenArraysOfValuesAndParameters() async throws {
    try requireSolver()
    for source in [
      """
      struct Line { var price: Int; var count: Int; var note: Int? }
      struct Cart { private(set) var lines: [Line]; init() { lines = [] }
        mutating func add(_ p: Int, _ n: Int?) { if p >= 0 { lines.append(Line(price: p, count: 1, note: n)) } }
        mutating func less(_ i: Int) { lines[i].count -= 1 } }
      /// @always
      func ok(_ c: Cart) -> Bool { c.lines.allSatisfy { $0.price >= 0 && $0.count > 0 } }
      """,
      """
      private(set) var items: [Int] = []
      func go(_ i: Int, _ j: Int) { items[i] = 1; items[j] = 2; if items[i] == 1 { return }; items = [-5] }
      /// @always
      func ok() -> Bool { items.allSatisfy { $0 > 0 } }
      """,
      """
      /// @always
      func r(_ a: [Int], _ b: [Int], _ i: Int, _ j: Int) -> Bool { a != b || a[i] == b[j] }
      """,
      """
      /// @always
      func r(_ a: [Int], _ b: [Int], _ i: Int) -> Bool { var c = a; if a == b { c.append(4); return i >= a.count || c[i] == b[i] }; return c.count == b.count }
      """,
      """
      /// @always
      func r(_ a: [Int]) -> Bool { a.contains { 10 / $0 > 20 } }
      """,
      """
      private(set) var items: [Int] = []
      private(set) var low = 0
      func put(_ n: Int) { if n > low { items.append(n) } }
      func raise(_ n: Int) { low = n }
      /// @always
      func ok() -> Bool { items.allSatisfy { $0 > low } }
      """,
      """
      private(set) var items: [Int] = []
      private(set) var total = 0
      func add(_ n: Int) { if n > 0 { items.append(n) } }
      func sum() { var t = 0; for x in items { t = x - 1 }; total = t }
      /// @loopInvariant sum
      func turn(t: Int) -> Bool { t >= 0 && items.allSatisfy { $0 > 0 } }
      /// @always
      func ok() -> Bool { total > 0 && items.allSatisfy { $0 > 0 } }
      """,
      """
      private(set) var rows: [[Int]] = []
      func add(_ r: [Int]) { rows.append(r) }
      func set(_ i: Int, _ j: Int) { rows[i][j] = -1 }
      /// @always
      func ok() -> Bool { rows.allSatisfy { !$0.isEmpty } }
      """,
      """
      private(set) var items: [Int] = []
      func add(_ n: Int) { items.append(n) }
      func go() { var seen = 0; for x in items { seen += 1; if x == 3 { items = [-1] } } }
      /// @loopInvariant go
      func turn(seen: Int) -> Bool { seen >= 0 }
      /// @always
      func ok() -> Bool { items.isEmpty || items[0] != -1 }
      """,
      """
      private(set) var items: [Int] = []
      func add(_ n: Int) { if n > 0 { items.append(n) } }
      func go() { items.append(9); items.removeLast(); items.removeLast(); if items.count > 2 { items = [0] } }
      /// @always
      func ok() -> Bool { items.allSatisfy { $0 > 0 } }
      """,
    ] {
      let isProved = try await isTestProved(source)
      XCTAssertFalse(isProved, source)
    }
  }

  func testUsesOfArraysThatCanNotBeFollowedAreRefused() throws {
    for (body, reason) in [
      ("a.map { $0 + 1 }.reduce(0, +) == 3", "the result of map"),
      ("Array(repeating: 1, count: a.count).count == 3", "functionConstruction"),
      ("a.sorted() == a", "SilSort"),
      ("Set(a).count == 3", "a set or dictionary"),
    ] {
      let source = "/// @always\nfunc rule(_ a: [Int]) -> Bool { \(body) }"
      XCTAssertThrowsError(try makeTestProof(source), source) { error in
        print(error)
        XCTAssertTrue("\(error)".contains(reason), "\(error)")
      }
    }
  }
}
