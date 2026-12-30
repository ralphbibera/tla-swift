import XCTest

@testable import TLA

final class SilAsyncTests: XCTestCase {
  private func check(_ source: String, calls: Int = 2) throws -> CheckResult {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).swift")
    try source.write(to: file, atomically: true, encoding: .utf8)
    defer {
      do { try FileManager.default.removeItem(at: file) } catch { XCTFail("\(error)") }
    }
    let model = try compileSil([file.path], calls: calls)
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
      ("NSLock", "let lock = NSLock(); lock.lock(); lock.unlock()"),
      ("AsyncStream", "let stream = AsyncStream<Int> { $0.finish() }; for await _ in stream {}"),
    ] {
      let source = """
        import Foundation
        var value = 0
        func step() { value += 1 }
        func unsupported() \(name == "NSLock" ? "" : "async") { \(code) }
        /// @always
        func valid() -> Bool { value >= 0 }
        """
      XCTAssertThrowsError(try check(source)) { error in
        XCTAssertTrue("\(error)".contains("\(name) is not translated yet"), "\(error)")
      }
    }
  }
}
