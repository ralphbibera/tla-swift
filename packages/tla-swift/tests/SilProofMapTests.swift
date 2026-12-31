import XCTest

@testable import TLA

final class SilProofMapTests: XCTestCase {
  func testSets() async throws {
    try requireSolver()
    for source in [
      """
      private(set) var s: Set<Int> = []
      private(set) var t: Set<Int> = []
      func a(_ n: Int) { if n > 0 { s.insert(n) } }
      /// @always
      func ok() -> Bool { s.allSatisfy { $0 > 0 } }
      """,
      """
      private(set) var s: Set<Int> = []
      private(set) var t: Set<Int> = []
      func a() { s.insert(3); s.remove(3) }
      func b(_ n: Int) { if n != 3 { s.insert(n) } }
      /// @always
      func ok() -> Bool { !s.contains(3) }
      """,
      """
      private(set) var s: Set<Int> = []
      private(set) var t: Set<Int> = []
      func a(_ n: Int) { s.insert(n); t.insert(n) }
      func b(_ n: Int) { t.insert(n) }
      /// @always
      func ok() -> Bool { !s.contains(5) || t.contains(5) }
      """,
      """
      private(set) var s: Set<Int> = []
      private(set) var t: Set<Int> = []
      func a(_ n: Int) { if n > 0 { s.insert(n); t.insert(n) } }
      func b() { s = s.union(t) }
      /// @always
      func ok() -> Bool { s.allSatisfy { $0 > 0 } && t.allSatisfy { $0 > 0 } }
      """,
      """
      private(set) var s: Set<Int> = []
      private(set) var t: Set<Int> = []
      func a(_ n: Int) { if n != 9 { s.insert(n) } }
      /// @always
      func ok() -> Bool { !s.contains { $0 == 9 } }
      """,
      """
      private(set) var s: Set<Int> = [1]
      func a(_ n: Int) { s.insert(n) }
      /// @always
      func ok() -> Bool { !s.isEmpty }
      """,
      """
      private(set) var s: Set<Int> = []
      private(set) var t: Set<Int> = []
      func a(_ xs: [Int]) { for x in xs { if x > 0 { s.insert(x) } } }
      /// @loopInvariant a
      func turn() -> Bool { s.allSatisfy { $0 > 0 } }
      /// @always
      func ok() -> Bool { s.allSatisfy { $0 > 0 } }
      """,
    ] {
      let isProved = try await isTestProved(source)
      XCTAssertTrue(isProved, source)
    }
  }

  func testSetsThatBreakTheirRules() async throws {
    try requireSolver()
    for source in [
      """
      private(set) var s: Set<Int> = []
      private(set) var t: Set<Int> = []
      func a(_ n: Int) { if n >= 0 { s.insert(n) } }
      /// @always
      func ok() -> Bool { s.allSatisfy { $0 > 0 } }
      """,
      """
      private(set) var s: Set<Int> = []
      private(set) var t: Set<Int> = []
      func a() { s.remove(3); s.insert(3) }
      /// @always
      func ok() -> Bool { !s.contains(3) }
      """,
      """
      private(set) var s: Set<Int> = []
      private(set) var t: Set<Int> = []
      func a(_ n: Int) { s.insert(n); t.insert(n) }
      func b(_ n: Int) { t.remove(n) }
      /// @always
      func ok() -> Bool { !s.contains(5) || t.contains(5) }
      """,
      """
      private(set) var s: Set<Int> = []
      private(set) var t: Set<Int> = []
      func a(_ n: Int) { if n > 0 { s.insert(n) }; t.insert(n) }
      func b() { s = s.union(t) }
      /// @always
      func ok() -> Bool { s.allSatisfy { $0 > 0 } }
      """,
      """
      private(set) var s: Set<Int> = []
      private(set) var t: Set<Int> = []
      func a(_ n: Int) { if n > 0 { s.insert(n) }; t.insert(n) }
      func c() { s = t.subtracting(s) }
      /// @always
      func ok() -> Bool { s.allSatisfy { $0 > 0 } }
      """,
      """
      private(set) var s: Set<Int> = [1]
      func a(_ n: Int) { s.insert(n) }
      func b(_ n: Int) { s.remove(n) }
      /// @always
      func ok() -> Bool { !s.isEmpty }
      """,
      """
      private(set) var s: Set<Int> = []
      private(set) var t: Set<Int> = []
      func a(_ n: Int) { s.insert(n) }
      /// @always
      func ok() -> Bool { s.count <= 1 }
      """,
      """
      private(set) var s: Set<Int> = []
      private(set) var t: Set<Int> = []
      func a(_ n: Int) { s.insert(n); t = s }
      func b(_ n: Int) { t.insert(n) }
      /// @always
      func ok() -> Bool { s == t }
      """,
      """
      private(set) var s: Set<Int> = []
      private(set) var t: Set<Int> = []
      func a(_ xs: [Int]) { for x in xs { s.insert(x) } }
      /// @loopInvariant a
      func turn() -> Bool { s.allSatisfy { $0 > 0 } }
      /// @always
      func ok() -> Bool { s.allSatisfy { $0 > 0 } }
      """,
    ] {
      let isProved = try await isTestProved(source)
      XCTAssertFalse(isProved, source)
    }
  }

  func testDictionaries() async throws {
    try requireSolver()
    for source in [
      """
      private(set) var d: [String: Int] = [:]
      func a(_ k: String) { d[k, default: 0] += 1 }
      /// @always
      func ok() -> Bool { d.values.allSatisfy { $0 > 0 } }
      """,
      """
      private(set) var d: [String: Int] = [:]
      func a(_ k: String, _ n: Int) { if k != "x" || n > 5 { d[k] = n } }
      /// @always
      func ok() -> Bool { d.allSatisfy { $0.key != "x" || $0.value > 5 } }
      """,
      """
      private(set) var d: [String: Int] = [:]
      func a(_ k: String, _ n: Int) { let old = d[k] ?? 1; if n > old { d[k] = n } }
      /// @always
      func ok() -> Bool { d.values.allSatisfy { $0 > 1 } }
      """,
      """
      private(set) var d: [String: Int] = [:]
      func a(_ k: String) { d[k] = 1; d.removeValue(forKey: k) }
      /// @always
      func ok() -> Bool { d.isEmpty }
      """,
      """
      private(set) var d: [String: Int] = [:]
      func a(_ k: String, _ j: String) { if let v = d[k] { d[k] = nil; d[j] = v } }
      func b(_ k: String) { d[k] = 7 }
      /// @always
      func ok() -> Bool { d.values.allSatisfy { $0 == 7 } }
      """,
      """
      private(set) var d: [String: Int] = [:]
      func a(_ k: String) { if k != "bad" { d[k] = 7 } }
      /// @always
      func ok() -> Bool { !d.keys.contains("bad") }
      """,
      """
      private(set) var d: [Int: [Int]] = [:]
      func a(_ k: Int, _ n: Int) { if n > 0 { d[k, default: []].append(n) } }
      /// @always
      func ok() -> Bool { d.values.allSatisfy { $0.allSatisfy { $0 > 0 } } }
      """,
    ] {
      let isProved = try await isTestProved(source)
      XCTAssertTrue(isProved, source)
    }
  }

  func testDictionariesThatBreakTheirRules() async throws {
    try requireSolver()
    for source in [
      """
      private(set) var d: [String: Int] = [:]
      func a(_ k: String) { d[k, default: 0] -= 1 }
      /// @always
      func ok() -> Bool { d.values.allSatisfy { $0 > 0 } }
      """,
      """
      private(set) var d: [String: Int] = [:]
      func a(_ k: String, _ n: Int) { if k != "x" && n > 5 { d[k] = n } else { d[k] = 5 } }
      /// @always
      func ok() -> Bool { d.allSatisfy { $0.key != "x" || $0.value > 5 } }
      """,
      """
      private(set) var d: [String: Int] = [:]
      func a(_ k: String, _ n: Int) { let old = d[k] ?? 0; if n > old { d[k] = n } }
      /// @always
      func ok() -> Bool { d.values.allSatisfy { $0 > 1 } }
      """,
      """
      private(set) var d: [String: Int] = [:]
      func a(_ k: String, _ j: String) { d[k] = 1; d.removeValue(forKey: j) }
      /// @always
      func ok() -> Bool { d.isEmpty }
      """,
      """
      private(set) var d: [String: Int] = [:]
      func a(_ k: String) { d[k] = 7 }
      /// @always
      func ok() -> Bool { !d.keys.contains("bad") }
      """,
      """
      private(set) var d: [Int: [Int]] = [:]
      func a(_ k: Int, _ n: Int) { d[k, default: []].append(n) }
      /// @always
      func ok() -> Bool { d.values.allSatisfy { $0.allSatisfy { $0 > 0 } } }
      """,
    ] {
      let isProved = try await isTestProved(source)
      XCTAssertFalse(isProved, source)
    }
  }
}
