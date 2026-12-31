import XCTest

@testable import TLA

final class SilAsyncTests: XCTestCase {
  private func compile(_ source: String, calls: Int = 2) throws -> SilModel {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).swift")
    try source.write(to: file, atomically: true, encoding: .utf8)
    defer {
      do { try FileManager.default.removeItem(at: file) } catch { XCTFail("\(error)") }
    }
    return try compileSil([file.path], calls: calls)
  }

  private func check(_ source: String, calls: Int = 2) throws -> CheckResult {
    let model = try compile(source, calls: calls)
    var options = CheckOptions(source: .text(model.module), config: .text(model.config))
    options.allowsWideIntegers = true
    options.loadModule = { $0 == silLibraryModuleName ? silLibraryModule : nil }
    return try parallelCheck(options)
  }

  func testNestedAwaitKeepsLocalsAndSeesSharedWrites() throws {
    let source = """
      var count = 0
      var finished = 0
      private func increment(_ old: Int) async -> Int {
        await Task.yield()
        return old + 1
      }
      func change() async {
        let next = await increment(count)
        count = next
        finished += 1
      }
      /// @always
      func noLostUpdate() -> Bool { count == finished }
      """
    XCTAssertEqual(try check(source, calls: 1).status, .success)
    XCTAssertEqual(try check(source).violation?.name, "noLostUpdate")
    let fixed = source.replacingOccurrences(of: "count = next", with: "count += 1")
    XCTAssertEqual(try check(fixed).status, .success)
  }

  func testActorRechecksAfterAwait() throws {
    let source = """
      actor Cache {
        var loads = 0
        private func fetch() async {}
        func load() async {
          if loads > 0 { return }
          await fetch()
          loads += 1
        }
        /// @always
        func once() -> Bool { loads <= 1 }
      }
      """
    XCTAssertEqual(try check(source).violation?.name, "once")
    let fixed = source.replacingOccurrences(of: "loads += 1", with: "if loads == 0 { loads += 1 }")
    XCTAssertEqual(try check(fixed).status, .success)
  }

  func testReferenceStateSharesOneHeapAcrossCalls() throws {
    for (kind, isolation) in [("actor", "isolated "), ("class", "")] {
      let source = """
        \(kind) Store {
          var total = 0
          func update() async {
            let previous = total
            await Task.yield()
            total += 1
            if total != previous + 1 { total = -1 }
          }
        }
        /// @always
        func valid(_ store: \(isolation)Store) -> Bool { store.total >= 0 }
        """
      XCTAssertEqual(try check(source).violation?.name, "valid")
    }
  }

  func testAsyncLetSiblingsCanReadTheSameValue() throws {
    let result = try check(
      """
      var count = 0
      var sum = 0
      private func work() async -> Int {
        let old = count
        await Task.yield()
        count = old + 1
        return count
      }
      func run() async {
        async let a = work()
        async let b = work()
        sum = await a + b
      }
      /// @always
      func distinct() -> Bool { sum != 2 }
      """, calls: 1)
    XCTAssertEqual(result.violation?.name, "distinct")
  }

  func testAsyncLetWaitsOnEarlyReturnAndReusesAResult() throws {
    let source = """
      var runs = 0
      var result = -1
      private func work() async -> Int { runs += 1; return 7 }
      private func parent(_ stop: Bool) async -> Int {
        async let a = work()
        if stop { return 0 }
        let first = await a
        return await a + first
      }
      func run(_ stop: Bool) async {
        let sum = await parent(stop)
        result = runs + sum
      }
      /// @always
      func joined() -> Bool { runs <= 1 && (result == -1 || result == 1 || result == 15) }
      """
    XCTAssertEqual(try check(source, calls: 1).status, .success)
    for predicate in ["result == 1 || ", " || result == 15"] {
      let broken = source.replacingOccurrences(of: predicate, with: "")
      XCTAssertEqual(try check(broken, calls: 1).violation?.name, "joined")
    }
  }

  func testTaskRunsAfterTheCallerReturnsOrJoins() throws {
    for (action, limit) in [
      ("func run() { Task { await work(2) } }", 2),
      ("func run() async { let task = Task { await work(2) }; count = await task.value + 1 }", 3),
    ] {
      let result = try check(
        """
        var count = 0
        private func work(_ amount: Int) async -> Int { count += amount; return count }
        \(action)
        /// @always
        func belowLimit() -> Bool { count < \(limit) }
        """, calls: 1)
      XCTAssertEqual(result.violation?.name, "belowLimit")
    }
  }

  func testAwaitedLocalClosureReturnsToCaller() throws {
    let result = try check(
      """
      var count = 0
      func run() async {
        let before = count
        let pause: () async -> Void = { await Task.yield() }
        await pause()
        count = before + 1
      }
      /// @always
      func unchanged() -> Bool { count == 0 }
      """, calls: 1)
    XCTAssertEqual(result.violation?.name, "unchanged")
  }

  func testTrapAfterSuspensionWithoutGlobals() throws {
    let result = try check(
      """
      func run(_ stop: Bool) async { await Task.yield(); if stop { fatalError() } }
      /// @always
      func valid() -> Bool { true }
      """, calls: 1)
    XCTAssertEqual(result.status, .error)
  }

  func testUnsupportedConcurrencyIsNamedEvenWithOtherActions() throws {
    for (name, code) in [
      ("Task.cancel() on a running task", "let t = Task { await Task.yield() }; t.cancel()"),
      ("TaskGroup", "await withTaskGroup(of: Int.self) { group in group.addTask { 1 } }"),
      ("CheckedContinuation", "await withCheckedContinuation { $0.resume() }"),
      ("NSLock", "let lock = NSLock(); lock.withLock { value = 2 }; await Task.yield()"),
      ("AsyncStream", "let stream = AsyncStream<Int> { $0.finish() }; for await _ in stream {}"),
    ] {
      let source = """
        import Foundation
        var value = 0
        func step() { value += 1 }
        func unsupported() async { \(code) }
        /// @always
        func valid() -> Bool { value >= 0 }
        """
      XCTAssertThrowsError(try check(source)) { error in
        XCTAssertTrue("\(error)".contains("\(name) is not translated yet"), "\(error)")
      }
    }
  }

  private func assertRefused(
    _ source: String, _ reason: String, file: StaticString = #filePath, line: UInt = #line
  ) {
    XCTAssertThrowsError(try compile(source), file: file, line: line) { error in
      XCTAssertTrue("\(error)".contains(reason), "\(error)", file: file, line: line)
    }
  }

  func testOverlappingFunctionIsNeverLeftOut() {
    let leftOut = "can overlap other calls, so it can't be left out, but it "
    for (action, reason) in [
      (
        "func move(to other: Account) async { await other.deposit(); balance -= 1 }",
        leftOut + "takes a"
      ),
      ("func move(to other: Account) { Task { await other.deposit() } }", leftOut + "takes a"),
      ("func move<T>(_ value: T) async { balance -= 1 }", leftOut + "is generic"),
      ("func move(to other: Account) { start(other) }", "a synchronous helper that starts tasks"),
      ("func move() { DispatchQueue.main.async { print(1) } }", "OS_dispatch_queue.main.getter"),
    ] {
      assertRefused(
        """
        import Dispatch
        actor Account {
          private var balance = 1
          private func deposit() { balance += 1 }
          private func start(_ other: Account) { Task { await other.deposit() } }
          \(action)
          func touch() {}
          /// @always
          func notNegative() -> Bool { balance >= 0 }
        }
        """, reason)
    }
    assertRefused(
      """
      final class Box<Element> {
        var count = 0
        init() {}
        func add() { count += 1 }
        func remove() async { count -= 1 }
      }
      /// @always
      func valid(_ box: Box<Int>) -> Bool { box.count >= 0 }
      """, "Box.remove() is async")
  }

  func testParallelCodeIsNotCovered() throws {
    let note =
      "NOT COVERED by this result: code between awaits is treated as one step, although it can run in parallel in "
    let counter = """
      final class Counter: @unchecked Sendable {
        var stock = 1
        var sold = 0
        init() {}
        private func take() { stock -= 1; sold += 1 }
        func buy() async { if stock > 0 { take() } }
        /// @always
        func neverOversold() -> Bool { sold <= 1 }
      }
      """
    XCTAssertTrue(try compile(counter).notes.contains(note + "Counter.buy()"))
    let global = """
      var stock = 1
      func buy() async { if stock > 0 { stock -= 1 } }
      func restock() { Task { stock = 1 } }
      /// @always
      func valid() -> Bool { stock >= 0 }
      """
    XCTAssertTrue(try compile(global).notes.contains(note + "buy(), closure #1 in restock()"))
    let actor = counter.replacingOccurrences(
      of: "final class Counter: @unchecked Sendable", with: "actor Counter")
    XCTAssertFalse(try compile(actor).notes.contains { $0.hasPrefix(note) })
  }

  func testLockedCallsAreNotCovered() throws {
    let notes = try compile(
      """
      import Foundation
      final class Tally: @unchecked Sendable {
        private var total = 0
        private let lock = NSLock()
        init() {}
        func add() { lock.lock(); total += 1; lock.unlock() }
        /// @always
        func valid() -> Bool { total >= 0 }
      }
      """
    ).notes
    XCTAssertTrue(
      notes.contains {
        $0.hasPrefix("NOT COVERED by this result: what goes wrong when calls overlap")
      })
  }
}
