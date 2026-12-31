import XCTest

@testable import TLA

final class SilProofBuilderTests: XCTestCase {
  func testMapAndFilter() async throws {
    try requireSolver()
    for source in [
      """
      private(set) var xs: [Int] = []
      private(set) var ys: [Int] = []
      private(set) var n = 0
      func put(_ v: Int) { if v > 0 { xs.append(v) } }
      func m() { xs = xs.map { $0 + 1 }.map { $0 * 2 } }
      /// @always
      func ok() -> Bool { xs.allSatisfy { $0 > 0 } }
      """,
      """
      private(set) var xs: [Int] = []
      private(set) var ys: [Int] = []
      private(set) var n = 0
      func put(_ v: Int) { if v > 0 { xs.append(v) } }
      func m(_ k: Int) { if k > 0 { xs = xs.map { $0 + k } } }
      /// @always
      func ok() -> Bool { xs.allSatisfy { $0 > 0 } }
      """,
      """
      private(set) var xs = [1, 2]
      func m() { xs = xs.map { $0 + 1 } }
      /// @always
      func ok() -> Bool { xs.count == 2 }
      """,
      """
      private(set) var xs = [1, 2]
      func m() { xs = xs.filter { $0 > 1 } }
      /// @always
      func ok() -> Bool { xs.count <= 2 }
      """,
      """
      private(set) var xs: [Int] = []
      private(set) var ys: [Int] = []
      private(set) var n = 0
      func m(_ v: [Int]) { xs = v.filter { $0 > 0 }.map { $0 + 5 } }
      /// @always
      func ok() -> Bool { xs.allSatisfy { $0 > 5 } }
      """,
      """
      private(set) var xs: [Int] = []
      private(set) var ys: [Int] = []
      private(set) var n = 0
      func m(_ v: [Int]) { let k = v.filter { $0 > 9 }; if !k.isEmpty { n = k[0] } }
      /// @always
      func ok() -> Bool { n == 0 || n > 9 }
      """,
      """
      private(set) var xs: [Int] = []
      private(set) var ys: [Int] = []
      private(set) var n = 0
      func m(_ v: [Int]) { let w = v.map { $0 * 0 }; if w.count > 3 { n = w[3] } }
      /// @always
      func ok() -> Bool { n == 0 }
      """,
      """
      private(set) var xs: [Int] = []
      private(set) var ys: [Int] = []
      private(set) var n = 0
      struct E: Error {}
      func m(_ v: [Int]) throws { xs = try v.map { if $0 < 0 { throw E() }; return $0 } }
      /// @always
      func ok() -> Bool { xs.allSatisfy { $0 >= 0 } }
      """,
    ] {
      let isProved = try await isTestProved(source)
      XCTAssertTrue(isProved, source)
    }
  }

  func testMapAndFilterThatBreakTheirRules() async throws {
    try requireSolver()
    for source in [
      """
      private(set) var xs: [Int] = []
      private(set) var ys: [Int] = []
      private(set) var n = 0
      func put(_ v: Int) { if v > 0 { xs.append(v) } }
      func m() { xs = xs.map { $0 - 1 } }
      /// @always
      func ok() -> Bool { xs.allSatisfy { $0 > 0 } }
      """,
      """
      private(set) var xs: [Int] = []
      private(set) var ys: [Int] = []
      private(set) var n = 0
      func put(_ v: Int) { if v > 0 { xs.append(v) } }
      func m(_ k: Int) { xs = xs.map { $0 + k } }
      /// @always
      func ok() -> Bool { xs.allSatisfy { $0 > 0 } }
      """,
      """
      private(set) var xs = [1, 2]
      func m() { xs = xs.filter { $0 > 1 } }
      /// @always
      func ok() -> Bool { xs.count == 2 }
      """,
      """
      private(set) var xs: [Int] = []
      private(set) var ys: [Int] = []
      private(set) var n = 0
      func m(_ v: [Int]) { xs = v.filter { $0 >= 0 } }
      /// @always
      func ok() -> Bool { xs.allSatisfy { $0 > 0 } }
      """,
      """
      private(set) var xs: [Int] = []
      private(set) var ys: [Int] = []
      private(set) var n = 0
      func m(_ v: [Int]) { xs = v.filter { !($0 > 0) } }
      /// @always
      func ok() -> Bool { xs.allSatisfy { $0 > 0 } }
      """,
      """
      private(set) var xs: [Int] = []
      private(set) var ys: [Int] = []
      private(set) var n = 0
      func m(_ v: [Int]) { xs = v.map { $0 + 5 }.filter { $0 > 0 } }
      /// @always
      func ok() -> Bool { xs.allSatisfy { $0 > 5 } }
      """,
      """
      private(set) var xs: [Int] = []
      private(set) var ys: [Int] = []
      private(set) var n = 0
      func m(_ v: [Int]) { let k = v.filter { $0 > 9 }; if k.isEmpty { n = 5 } }
      /// @always
      func ok() -> Bool { n == 0 || n > 9 }
      """,
      """
      private(set) var xs: [Int] = []
      private(set) var ys: [Int] = []
      private(set) var n = 0
      func m(_ v: [Int]) { let w = v.map { $0 }; if w.count > 3 { n = w[3] } }
      /// @always
      func ok() -> Bool { n == 0 }
      """,
      """
      private(set) var xs: [Int] = []
      private(set) var ys: [Int] = []
      private(set) var n = 0
      struct E: Error {}
      func m(_ v: [Int]) throws { n = 1; xs = try v.map { if $0 < 0 { throw E() }; return $0 }; n = 0 }
      /// @always
      func ok() -> Bool { n == 0 }
      """,
    ] {
      let isProved = try await isTestProved(source)
      XCTAssertFalse(isProved, source)
    }
  }

  func testLoopsWithoutInvariants() async throws {
    try requireSolver()
    for source in [
      """
      private(set) var xs: [Int] = []
      private(set) var ys: [Int] = []
      private(set) var n = 0
      func m() { for i in 0..<3 { n += i } }
      /// @always
      func ok() -> Bool { n >= 0 }
      """,
      """
      private(set) var xs: [Int] = []
      private(set) var ys: [Int] = []
      private(set) var n = 0
      func m(_ k: Int) { var i = 0; while i < k { n += 1; i += 1 } }
      /// @always
      func ok() -> Bool { n >= 0 }
      """,
      """
      private(set) var xs: [Int] = []
      private(set) var ys: [Int] = []
      private(set) var n = 0
      func m(_ k: Int) { for _ in 0..<2 { n += 1 }; for _ in 0..<k { n += 1 } }
      /// @always
      func ok() -> Bool { n >= 0 }
      """,
      """
      private(set) var xs: [Int] = []
      private(set) var ys: [Int] = []
      private(set) var n = 0
      func m(_ v: [Int]) { v.forEach { if $0 > 0 { n += $0 } } }
      /// @always
      func ok() -> Bool { n >= 0 }
      """,
      """
      struct S { private(set) var a = 0; init() {}; mutating func up(_ k: Int) { for _ in 0..<k { a += 1 } } }
      /// @always
      func ok(_ s: S) -> Bool { s.a >= 0 }
      """,
      """
      final class S { private(set) var a = 0; init() {}; func up(_ k: Int) { for _ in 0..<k { a += 1 } } }
      /// @always
      func ok(_ s: S) -> Bool { s.a >= 0 }
      """,
      """
      private(set) var xs: [Int] = []
      private(set) var ys: [Int] = []
      private(set) var n = 0
      private func tw(_ f: (Int) -> Void) { f(1); f(2) }
      func m() { tw { v in n += v } }
      /// @always
      func ok() -> Bool { n >= 0 }
      """,
    ] {
      let isProved = try await isTestProved(source)
      XCTAssertTrue(isProved, source)
    }
  }

  func testLoopsWithoutInvariantsThatBreakTheirRules() async throws {
    try requireSolver()
    for source in [
      """
      private(set) var xs: [Int] = []
      private(set) var ys: [Int] = []
      private(set) var n = 0
      func m() { for i in 0..<3 { n += 1 - i } ; n -= 1 }
      /// @always
      func ok() -> Bool { n >= 0 }
      """,
      """
      private(set) var xs: [Int] = []
      private(set) var ys: [Int] = []
      private(set) var n = 0
      func m(_ k: Int) { var i = 0; while i < k { n += 1; i += 1 } }
      /// @always
      func ok() -> Bool { n <= 100 }
      """,
      """
      private(set) var xs: [Int] = []
      private(set) var ys: [Int] = []
      private(set) var n = 0
      func m(_ k: Int) { var i = 0; while i < k { n -= 1; i += 1 }; if n < 0 { n = 0 } }
      /// @always
      func ok() -> Bool { n >= 0 }
      """,
      """
      private(set) var xs: [Int] = []
      private(set) var ys: [Int] = []
      private(set) var n = 0
      func m(_ k: Int) { for i in 0..<k { if i == 50 { n = -1 } } }
      /// @always
      func ok() -> Bool { n >= 0 }
      """,
      """
      private(set) var xs: [Int] = []
      private(set) var ys: [Int] = []
      private(set) var n = 0
      func m() { for i in 0..<30 { if i == 29 { n = -1 } } }
      /// @always
      func ok() -> Bool { n >= 0 }
      """,
      """
      private(set) var xs: [Int] = []
      private(set) var ys: [Int] = []
      private(set) var n = 0
      func m(_ v: [Int]) { v.forEach { n += $0 } }
      /// @always
      func ok() -> Bool { n >= 0 }
      """,
      """
      struct S { private(set) var a = 0; init() {}; mutating func up(_ k: Int) { for i in 0..<k { a += 1 - i } } }
      /// @always
      func ok(_ s: S) -> Bool { s.a >= 0 }
      """,
      """
      final class S { private(set) var a = 0; init() {}; func up(_ k: Int) { for i in 0..<k { a += 1 - i } } }
      /// @always
      func ok(_ s: S) -> Bool { s.a >= 0 }
      """,
      """
      private(set) var xs: [Int] = []
      private(set) var ys: [Int] = []
      private(set) var n = 0
      private func tw(_ f: (Int) -> Void) { f(1); f(-2) }
      func m() { tw { v in n += v } }
      /// @always
      func ok() -> Bool { n >= 0 }
      """,
      """
      private(set) var xs: [Int] = []
      private(set) var ys: [Int] = []
      private(set) var n = 0
      private var saved: ((Int) -> Void)?
      func m() { saved = { v in n = v } }
      func go() { saved?(-1) }
      /// @always
      func ok() -> Bool { n >= 0 }
      """,
    ] {
      let isProved = try await isTestProved(source)
      XCTAssertFalse(isProved, source)
    }
  }

  func testLoopThatNeverEndsIsRefused() throws {
    XCTAssertThrowsError(
      try makeTestProof(
        """
        private(set) var n = 0
        func run() { while true { n = -1 } }
        /// @always
        func ok() -> Bool { n >= 0 }
        """)
    ) { XCTAssertTrue("\($0)".contains("never ends"), "\($0)") }
  }
}
