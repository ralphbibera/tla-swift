#if canImport(Synchronization)
  import Foundation
  import XCTest

  @testable import TLA

  final class SilMutexTests: XCTestCase {
    private func check(_ source: String) throws -> (result: CheckResult, notes: [String]) {
      let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).swift")
      try ("import Synchronization\n" + source).write(to: file, atomically: true, encoding: .utf8)
      defer { do { try FileManager.default.removeItem(at: file) } catch { XCTFail("\(error)") } }
      let model = try compileSil([file.path], calls: 4)
      var options = CheckOptions(source: .text(model.module), config: .text(model.config))
      options.allowsWideIntegers = true
      options.loadModule = { model.modules[$0] }
      let result = try checkSilSearch(
        options, model: model, check: parallelCheck,
        bounded: { _ in })
      return (result, model.notes)
    }

    private let stock = """
      final class Stock: Sendable {
        private let left = Mutex(2)
        var count: Int { left.withLock { $0 } }
        func sell() { left.withLock { if $0 > LIMIT { $0 -= 1 } } }
      }
      /// @always
      func valid(_ stock: Stock) -> Bool { stock.count >= 0 }
      """

    func testRulesReadTheGuardedValue() throws {
      let good = try check(stock.replacingOccurrences(of: "LIMIT", with: "0"))
      XCTAssertEqual(good.result.status, .success)
      XCTAssertTrue(
        good.notes.contains {
          $0.hasPrefix("NOT COVERED by this result: what goes wrong when calls")
        },
        "\(good.notes)")
      let bad = try check(stock.replacingOccurrences(of: "LIMIT", with: "-1"))
      XCTAssertEqual(bad.result.violation?.name, "valid")
    }

    func testRulesMayNotChangeTheGuardedValue() throws {
      let source = """
        let items = Mutex([1])
        func add() { items.withLock { if $0.count < 3 { $0.append(1) } } }
        /// @always
        func valid() -> Bool { items.withLock { $0.removeLast(); return true } }
        """
      XCTAssertEqual(
        try check(source).result.failure?.message.contains(
          "a rule may only read the state, and valid() changes items"), true)
    }

    func testALockInsideItselfTraps() throws {
      let source = """
        final class Cell {
          let value = Mutex(0)
          func add() { value.withLock { $0 += 1 } }
          func twice() { value.withLock { CHANGE } }
          func look() -> Int { value.withLock { $0 } }
        }
        /// @always
        func valid(_ cell: Cell) -> Bool { cell.look() < 99 }
        """
      XCTAssertEqual(
        try check(source.replacingOccurrences(of: "CHANGE", with: "_ in add()")).result.failure?
          .message.contains("a Mutex is locked inside its own withLock"), true)
      XCTAssertEqual(
        try check(source.replacingOccurrences(of: "CHANGE", with: "$0 += 2")).result.status,
        .success)
    }

    func testTryingTheLock() throws {
      let source = """
        final class Cell {
          let value = Mutex(0)
          private(set) var missed = 0
          func add() { if value.withLockIfAvailable({ $0 += 1 }) == nil { missed += 1 } }
          func look() -> Int { value.withLock { NESTED } }
        }
        /// @always
        func valid(_ cell: Cell) -> Bool { cell.look() < LIMIT && cell.missed == 0 }
        """
      func program(_ nested: String, _ limit: String) -> String {
        source.replacingOccurrences(of: "NESTED", with: nested)
          .replacingOccurrences(of: "LIMIT", with: limit)
      }
      let good = try check(program("$0", "9"))
      XCTAssertEqual(good.result.status, .success)
      XCTAssertTrue(
        good.notes.contains {
          $0.hasSuffix("withLockIfAvailable that finds the Mutex taken by another thread")
        }, "\(good.notes)")
      XCTAssertEqual(try check(program("$0", "2")).result.violation?.name, "valid")
      let nested = try check(program("$0 + (value.withLockIfAvailable { $0 } ?? 0)", "9"))
      XCTAssertEqual(
        nested.result.failure?.message.contains("which differs between systems"), true)
    }

    func testFindsAnUpdateLostBetweenTwoLocks() throws {
      let source = """
        final class Counter: Sendable {
          private let value = Mutex(0)
          private let calls = Mutex(0)
          func add() async {
            let old = value.withLock { $0 }
            await Task.yield()
            WRITE
            calls.withLock { $0 += 1 }
          }
          var isWhole: Bool { value.withLock { $0 } == calls.withLock { $0 } }
        }
        /// @always
        func valid(_ counter: Counter) -> Bool { counter.isWhole }
        """
      XCTAssertEqual(
        try check(source.replacingOccurrences(of: "WRITE", with: "value.withLock { $0 = old + 1 }"))
          .result.violation?.name, "valid")
      XCTAssertEqual(
        try check(
          source.replacingOccurrences(of: "WRITE", with: "_ = old; value.withLock { $0 += 1 }")
        ).result.status, .success)
    }
  }
#endif
