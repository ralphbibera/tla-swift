import XCTest

@testable import TLA

final class SilAsyncTests: XCTestCase {
  private func compile(_ source: String, calls: Int? = 2) throws -> SilModel {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).swift")
    try source.write(to: file, atomically: true, encoding: .utf8)
    defer {
      do { try FileManager.default.removeItem(at: file) } catch { XCTFail("\(error)") }
    }
    return try compileSil([file.path], calls: calls)
  }

  private func check(_ source: String, calls: Int? = 2) throws -> CheckResult {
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

  /// Checks that a program breaks its rule, and that it holds after `old` becomes `new`.
  private func assertFixed(
    _ source: String, by old: String, _ new: String, rule: String, calls: Int? = nil,
    line: UInt = #line
  ) throws {
    XCTAssertTrue(source.contains(old), line: line)
    XCTAssertEqual(try check(source, calls: calls).violation?.name, rule, line: line)
    let fixed = try check(source.replacingOccurrences(of: old, with: new), calls: calls)
    XCTAssertEqual(fixed.status, .success, fixed.failure?.message ?? "", line: line)
  }

  func testActorRechecksAfterAwait() throws {
    let source = """
      actor Cache {
        var loads = 0
        private func fetch() async { await Task.yield() }
        func load() async {
          if loads > 0 { return }
          await fetch()
          loads += 1
        }
        /// @always
        func once() -> Bool { loads <= 1 }
      }
      """
    try assertFixed(source, by: "loads += 1", "if loads == 0 { loads += 1 }", rule: "once")
  }

  func testAwaitOnTheSameActorGoesOnInTheSameStep() throws {
    for head in ["actor Cache", "@MainActor final class Cache"] {
      let source = """
        \(head) {
          private(set) var loads = 0
          init() {}
          private func deep() async { loads += 1; loads -= 1 }
          private func fetch() async { await deep() }
          func load() async { if loads > 0 { return }; await fetch(); loads += 1 }
          /// @always
          func once() -> Bool { loads <= 1 }
        }
        """
      XCTAssertEqual(try check(source).status, .success)
      // The body is empty, but it stands for code that another thread can run.
      let away = source.replacingOccurrences(
        of: "private func fetch() async { await deep() }",
        with: "private nonisolated func fetch() async {}")
      XCTAssertEqual(try check(away).violation?.name, "once")
    }
  }

  /// Compiled Swift sold the last one twice with each of these waits, on an actor and on the main
  /// actor.
  private func assertLetsOthersIn(_ waits: [String]) throws {
    for wait in waits {
      for head in ["actor Shop", "@MainActor final class Shop"] {
        try assertFixed(
          """
          \(head) {
            private var left = 1
            private var sold = 0
            init() {}
            func buy() async {
              if left == 0 { return }
              \(wait)
              if left >= 0 { left -= 1; sold += 1 }
            }
            /// @always
            func once() -> Bool { sold <= 1 }
          }
          """, by: "if left >= 0", "if left > 0", rule: "once", calls: 2)
      }
    }
  }

  func testLibraryAwaitLetsOtherCallsIn() throws {
    try assertLetsOthersIn([
      "await MainActor.run {}",
      "_ = await MainActor.run { 1 }",
      "await withTaskGroup(of: Void.self) { _ in }",
      "await withTaskGroup(of: Void.self) { g in _ = await g.next() }",
      "let task = Task {}; await task.value",
      "async let one = 1; _ = await one",
    ])
  }

  func testReadOfAStreamLetsOtherCallsIn() throws {
    let stream = "let (stream, c) = AsyncStream<Int>.makeStream()"
    try assertLetsOthersIn([
      "\(stream); c.yield(1); for await _ in stream { break }",
      "\(stream); c.finish(); for await _ in stream {}",
      "\(stream); c.yield(1); c.finish(); for await _ in stream {}",
      "let stream = AsyncStream<Int> { c in c.yield(1); c.finish() }; for await _ in stream {}",
      "let (stream, c) = AsyncThrowingStream<Int, any Error>.makeStream(); c.finish(); do { for try await _ in stream {} } catch {}",
    ])
  }

  func testMainActorRunLetsOtherCallsInAfterItsClosure() throws {
    try assertFixed(
      """
      @MainActor final class Shop {
        private var left = 1
        private var sold = 0
        init() {}
        func buy() async {
          let hasOne = await MainActor.run { left > 0 }
          if hasOne { left -= 1; sold += 1 }
        }
        /// @always
        func once() -> Bool { sold <= 1 }
      }
      """, by: "if hasOne {", "if hasOne, left > 0 {", rule: "once", calls: 2)
  }

  /// Compiled Swift never let another call in here.
  func testContinuationResumedAtOnceGoesOnInTheSameStep() throws {
    for head in ["actor Shop", "@MainActor final class Shop"] {
      try assertFixed(
        """
        \(head) {
          private var left = 1
          private var sold = 0
          init() {}
          func buy() async {
            if left == 0 { return }
            await withCheckedContinuation { c in Task { c.resume() } }
            left -= 1
            sold += 1
          }
          /// @always
          func once() -> Bool { sold <= 1 }
        }
        """, by: "Task { c.resume() }", "c.resume()", rule: "once", calls: 2)
    }
  }

  func testAwaitOnAnotherActorLetsOtherCallsIn() throws {
    try assertFixed(
      """
      actor Server { func fetch() async {} }
      actor Cache {
        private let server = Server()
        private var isLoading = false
        private var loads = 0
        func load() async {
          if loads > 0 { return }
          await server.fetch()
          loads += 1
        }
        /// @always
        func once() -> Bool { loads <= 1 }
      }
      """, by: "if loads > 0 { return }", "if isLoading { return }; isLoading = true", rule: "once")
  }

  func testMainActorGlobals() throws {
    try assertFixed(
      """
      @MainActor var stock = 1
      @MainActor var sold = 0
      @MainActor private func check() async { await Task.yield() }
      @MainActor func buy() async { if stock > 0 { await check(); stock -= 1; sold += 1 } }
      /// @always
      @MainActor func neverOversold() -> Bool { sold <= 1 }
      """, by: "await Task.yield()", "", rule: "neverOversold")
  }

  func testViewModelTasks() throws {
    for start in [
      "Task { await load() }", "Task { [weak self] in await self?.load() }",
      "Task { [weak self] in guard let self else { return }; await self.load() }", "begin()",
    ] {
      try assertFixed(
        """
        @MainActor final class Feed {
          private(set) var loads = 0
          private var isLoading = false
          init() {}
          private func fetch() async -> Int { await Task.yield(); return 1 }
          private func begin() { Task { await load() } }
          private func load() async {
            if isLoading { return }
            let more = await fetch()
            isLoading = true
            loads += more
          }
          func appear() { \(start) }
          /// @always
          func once() -> Bool { loads <= 1 }
        }
        """, by: "let more = await fetch()\n    isLoading = true",
        "isLoading = true\n    let more = await fetch()", rule: "once")
    }
  }

  func testMainActorRunIsOneStep() throws {
    try assertFixed(
      """
      @MainActor final class Feed {
        private var shown = 0
        private var loads = 0
        init() {}
        func start() { Task.detached { await self.load() } }
        private nonisolated func load() async {
          let old = await MainActor.run { self.shown }
          await MainActor.run { self.shown = old + 1; self.loads += 1 }
        }
        /// @always
        func showsAll() -> Bool { shown == loads }
      }
      """, by: "self.shown = old + 1", "self.shown += 1", rule: "showsAll", calls: 1)
  }

  func testTaskInAnActorRunsLater() throws {
    try assertFixed(
      """
      actor Counter {
        private var count = 0
        private var seen = 0
        func add() { let old = count; Task { count = old + 1 }; seen += 1 }
        func isBehind() {}
        /// @always
        func neverLosesOne() -> Bool { count <= seen && (seen < 2 || count != 1) }
      }
      """, by: "Task { count = old + 1 }", "count = old + 1", rule: "neverLosesOne", calls: 1)
  }

  func testThrowingAwaitUnwinds() throws {
    let store = """
      enum Fault: Error { case offline }
      actor Store {
        private var isOnline = true
        private var isBusy = false
        private var isDone = false
        private var saved = 0
        func flip() { isOnline.toggle() }
        private func send() async throws -> Int {
          await Task.yield()
          if !isOnline { throw Fault.offline }
          return 1
        }
        private func forward() async throws -> Int { try await send() }
        func save() async {
          if isBusy { return }
          isBusy = true
          isDone = false
          BODY
          isDone = true
        }
        /// @always
        func neverStuck() -> Bool { !(isBusy && isDone) }
      }
      """
    for (broken, fixed) in [
      (
        "do { saved = try await forward(); isBusy = false } catch {}",
        "do { saved = try await forward(); isBusy = false } catch { isBusy = false }"
      ),
      (
        "if let more = try? await forward() { saved = more; isBusy = false }",
        "if let more = try? await forward() { saved = more }; isBusy = false"
      ),
    ] {
      try assertFixed(
        store.replacingOccurrences(of: "BODY", with: broken), by: broken, fixed, rule: "neverStuck")
    }
  }

  func testDeferRunsWhenAnAwaitThrows() throws {
    try assertFixed(
      """
      struct Fault: Error {}
      actor Store {
        private var open = 0
        private var running = 0
        private var fails = false
        func breakDown() { fails = true }
        private func send() async throws { try await Task.sleep(nanoseconds: 1); if fails { throw Fault() } }
        private func work() async throws { open += 1; try await send(); open -= 1 }
        func run() async { running += 1; do { try await work() } catch {}; running -= 1 }
        /// @always
        func neverLeaks() -> Bool { running > 0 || open == 0 }
      }
      """, by: "open += 1; try await send(); open -= 1",
      "open += 1; defer { open -= 1 }; try await send()", rule: "neverLeaks", calls: 1)
  }

  func testTasksThatThrow() throws {
    for wait in [
      "let t = Task { try await work() }; count = try await t.value",
      "async let a = work(); count = try await a",
    ] {
      try assertFixed(
        """
        struct Fault: Error {}
        var runs = 0
        var count = 0
        private func work() async throws -> Int { runs += 1; if runs == 2 { throw Fault() }; return 5 }
        func run() async { do { \(wait) } catch { count = -1 } }
        /// @always
        func valid() -> Bool { count >= 0 }
        """, by: "if runs == 2 { throw Fault() }; ", "", rule: "valid", calls: 1)
    }
  }

  func testSleepLetsOtherCallsIn() throws {
    for sleep in [
      "try? await Task.sleep(nanoseconds: 100)", "try? await Task.sleep(for: .seconds(1))",
    ] {
      let source = """
        actor Cache {
          private var loads = 0
          func load() async { if loads > 0 { return }; \(sleep); loads += 1 }
          /// @always
          func once() -> Bool { loads <= 1 }
        }
        """
      try assertFixed(source, by: "loads += 1", "if loads == 0 { loads += 1 }", rule: "once")
      XCTAssertTrue(
        try compile(source).notes.contains {
          $0.hasPrefix("NOT COVERED by this result: code outside that cancels a task")
        })
    }
  }

  func testAwaitThroughAProtocolUsesTheFake() throws {
    let source = """
      import Foundation
      protocol API: Sendable { func price(_ id: Int) async throws -> Int }
      struct Offline: Error {}
      struct Fake: API {
        func price(_ id: Int) async throws -> Int { if id > 0 { throw Offline() }; return 5 }
      }
      @MainActor final class Cart {
        private let api: any API = Fake()
        private(set) var total = 0
        private var added = 0
        init() {}
        func add(_ id: Int) async {
          let before = total
          do { let price = try await api.price(id); total = before + price; added += 1 } catch {}
        }
        /// @always
        func countsAll() -> Bool { total == 5 * added }
      }
      """
    try assertFixed(source, by: "total = before + price", "total += price", rule: "countsAll")
    assertRefused(
      """
      var size = 0
      func step(_ clock: ContinuousClock, _ end: ContinuousClock.Instant) async throws {
        try await clock.sleep(until: end, tolerance: nil)
        size += 1
      }
      /// @always
      func valid() -> Bool { size >= 0 }
      """, "Call it through a protocol")
  }

  func testEachAsyncFunctionHasItsOwnSlots() throws {
    let room = """
      actor Room {
        private var inside = 0
        func enter() async { inside += 1; await Task.yield(); inside -= 1 }
        func visit() async { inside += 1; await Task.yield(); inside -= 1 }
        /// @always
        func hasSpace() -> Bool { inside <= LIMIT }
      }
      """
    let small = room.replacingOccurrences(of: "LIMIT", with: "2")
    XCTAssertEqual(try check(small, calls: nil).violation?.name, "hasSpace")
    let large = room.replacingOccurrences(of: "LIMIT", with: "4")
    XCTAssertEqual(try check(large, calls: nil).status, .success)
    XCTAssertEqual(try check(large, calls: 3).violation?.name, "hasSpace")
    XCTAssertEqual(
      try compile(large, calls: 3).notes.suffix(2),
      [
        "search: every order of up to 9 calls",
        "up to 3 calls of each async function at once, interleaved where an await can let other code run",
      ])
  }

  func testSynchronousCallRunsWhileAsyncCallsWait() throws {
    let result = try check(
      """
      actor Gate {
        private var waiting = 0
        private var closed = false
        func pass() async { waiting += 1; await Task.yield(); waiting -= 1 }
        func close() { if waiting == 2 { closed = true } }
        /// @always
        func staysOpen() -> Bool { !closed }
      }
      """, calls: nil)
    XCTAssertEqual(result.violation?.name, "staysOpen")
  }

  func testFinishedTasksLeaveNoState() throws {
    // Three calls of one kind: the states are how many tasks have started and how many have ended.
    let result = try check(
      """
      actor Work {
        private var isUsed = false
        func start() { Task { isUsed = false } }
        /// @always
        func valid() -> Bool { !isUsed }
      }
      """, calls: 1)
    XCTAssertEqual(result.status, .success)
    XCTAssertEqual(result.distinctStates, 10)
  }

  func testFailedPreconditionAfterAnAwaitIsReported() throws {
    let source = """
      actor Stock {
        private var left = 1
        func take() async { precondition(left > 0); await Task.yield(); precondition(left > 0); left -= 1 }
        /// @always
        func valid() -> Bool { left >= 0 }
      }
      """
    XCTAssertEqual(try check(source).status, .error)
    XCTAssertEqual(try check(source, calls: 1).status, .success)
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
        runs = 0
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
      (
        "DiscardingTaskGroup",
        "await withDiscardingTaskGroup { group in group.addTask { await Task.yield() } }"
      ),
      (
        "NSRecursiveLock",
        "let lock = NSRecursiveLock(); lock.lock(); value = 2; await Task.yield()"
      ),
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
      ("func move(to other: Account) { start(other) }", leftOut + "takes a"),
      ("func move() { DispatchQueue.main.async { print(1) } }", ".main.getter is not described"),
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

  func testVariablesSharedBetweenActorsAreNotCovered() throws {
    let note =
      "NOT COVERED by this result: code between awaits is treated as one step, although it can run in parallel in "
    func parallel(_ source: String) throws -> [String] {
      try compile(source).notes.filter { $0.hasPrefix(note) }.map {
        String($0.dropFirst(note.count))
      }
    }
    let shop = """
      final class Stock: @unchecked Sendable { var left = 1; var sold = 0 }
      actor Shop {
        private let stock: Stock
        init(_ stock: Stock) { self.stock = stock }
        func buy() { if stock.left > 0 { stock.left -= 1; stock.sold += 1 } }
      }
      """
    let market = """
      @MainActor final class Market {
        private let stock: Stock
        private let first: Shop
        private let second: Shop
        init() { let stock = Stock(); self.stock = stock; first = Shop(stock); second = Shop(stock) }
        func buyFirst() async { await first.buy() }
        func buySecond() async { await second.buy() }
        /// @always
        func neverOversold() -> Bool { stock.sold <= 1 }
      }
      """
    XCTAssertEqual(try parallel(shop + "\n" + market), ["Shop.buy()"])
    let boxed = (shop + "\n" + market).replacingOccurrences(
      of: "stock: Stock", with: "stock: any Store"
    )
    .replacingOccurrences(
      of: "class Stock: @unchecked Sendable {", with: "class Stock: Store, @unchecked Sendable {")
    let store =
      "protocol Store: AnyObject, Sendable { var left: Int { get set }; var sold: Int { get set } }\n"
    XCTAssertEqual(try parallel(store + boxed), ["Shop.buy()"])
    let generic = (shop + "\n" + market).replacingOccurrences(
      of: "actor Shop", with: "actor Shop<T>"
    )
    .replacingOccurrences(of: ": Shop", with: ": Shop<Int>")
    XCTAssertEqual(try parallel(generic), ["Shop.buy()"])

    let copied = shop.replacingOccurrences(
      of: "final class Stock: @unchecked Sendable { var left = 1; var sold = 0 }",
      with: "final class Stock: Sendable { let left = 1; let sold = 0 }"
    ).replacingOccurrences(
      of: "if stock.left > 0 { stock.left -= 1; stock.sold += 1 }", with: "count += stock.left"
    ).replacingOccurrences(
      of: "private let stock", with: "private var count = 0; private let stock")
    XCTAssertEqual(try parallel(copied + "\n" + market), [])

    let global = """
      nonisolated(unsafe) var sold = 0
      actor Shop { func buy() { sold += 1 } }
      @MainActor final class Market {
        private let shop = Shop()
        init() {}
        func buy() async { sold += 1; await shop.buy() }
        /// @always
        func valid() -> Bool { sold >= 0 }
      }
      """
    XCTAssertEqual(try parallel(global), ["Market.buy(), Shop.buy()"])

    let alone = """
      final class Node { var value = 0 }
      actor Cache {
        private let node = Node()
        func add() async { node.value += 1; await Task.yield() }
        /// @always
        func valid() -> Bool { node.value >= 0 }
      }
      """
    XCTAssertEqual(try parallel(alone), [])
    XCTAssertEqual(
      try parallel(
        alone.replacingOccurrences(of: "class Node", with: "class Node: @unchecked Sendable")),
      ["Cache.add()"])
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

  func testLinearizableComparesResultsWithOneCallAtATime() throws {
    try assertFixed(
      """
      /// @linearizable
      actor Ids {
        private var count = 0
        func next() async -> Int { let n = count; await Task.yield(); count = (n + 1) % 3; return n }
      }
      """, by: "let n = count; await Task.yield()", "await Task.yield(); let n = count",
      rule: "Linearizable")
  }

  func testLinearizableRunsSynchronousCallsInTheOrderToo() throws {
    try assertFixed(
      """
      /// @linearizable
      actor Bank {
        private var a = 1
        private var b = 0
        func move() async -> Bool {
          if a < 1 { return false }
          a -= 1; await Task.yield(); b += 1
          return true
        }
        func total() -> Int { a + b }
      }
      """, by: "await Task.yield(); b += 1", "b += 1; await Task.yield()", rule: "Linearizable")
  }

  func testLinearizableNumbersObjectsAsTheyAreFound() throws {
    try assertFixed(
      """
      final class Node {
        let value: Bool
        let next: Node?
        init(_ value: Bool, _ next: Node?) { self.value = value; self.next = next }
      }
      /// @linearizable
      actor Stack {
        private var top: Node?
        func push(_ value: Bool) async { let old = top; await Task.yield(); top = Node(value, old) }
      }
      """, by: "let old = top; await Task.yield()", "await Task.yield(); let old = top",
      rule: "Linearizable")
  }

  func testLinearizableWaitsForTheTasksOfACall() throws {
    try assertFixed(
      """
      /// @linearizable
      actor Work {
        private var count = 0
        private func one() async { let old = count; await Task.yield(); count = old + 1 }
        func add() async { async let a: Void = one(); await a; Task { await one() } }
      }
      """, by: "let old = count; await Task.yield()", "await Task.yield(); let old = count",
      rule: "Linearizable", calls: 1)
  }

  func testLinearizableIsRefusedWhereItCannotCompare() {
    assertRefused("/// @linearizable\nstruct Point { var x = 0 }", "above an actor or a class")
    assertRefused(
      """
      final class Item {}
      /// @linearizable
      actor Shelf {
        private var items: [Int: Item] = [:]
        func put(_ id: Int) async { await Task.yield(); items[id] = Item() }
      }
      """, "@linearizable can't compare a Dictionary<Int, Item>")
  }

  private let awaitedShop = """
    actor Shop {
      private(set) var left = 1
      private(set) var sold = 0
      func buy() async { if left == 0 { return }; await Task.yield(); left -= 1; sold += 1 }
      private func half() async -> Int { sold }
      func total() async -> Int { await half() }
      func check() async throws -> Int { sold }
      func same<T>(_ value: T) async -> T { value }
      func add() -> Int { sold += 1; return sold }
      func slow() async -> Int { await Task.yield(); return sold }
      lazy var limit = 1
    }

    """

  func testRuleAwaitsWhatAnActorAnswers() throws {
    for answer in [
      "await shop.sold", "await shop.total()", "(try? await shop.check()) ?? 0",
      "await shop.same(0) + shop.total()",
    ] {
      let shop = awaitedShop.replacingOccurrences(of: "sold += 1; return sold", with: "sold")
      try assertFixed(
        shop + """
          /// @always
          func once(_ shop: Shop) async -> Bool { \(answer) <= 1 }
          """, by: "left -= 1; sold += 1", "if left > 0 { left -= 1; sold += 1 }", rule: "once",
        calls: 2)
    }
  }

  func testRuleAwaitsTwoActorsFromTheMainActor() throws {
    let market = """
      actor Shop {
        private var left = 1
        private var sold = 0
        func buy() async { if left == 0 { return }; await Task.yield(); left -= 1; sold += 1 }
        func total() async -> Int { sold }
      }
      @MainActor final class Market {
        private let first = Shop()
        private let second = Shop()
        init() {}
        func buy() async { await first.buy() }
        func sum() async -> Int { await first.total() + second.total() }
        METHOD
      }

      """
    let method = market.replacingOccurrences(
      of: "METHOD", with: "/// @always\n  func ok() async -> Bool { await sum() <= 1 }")
    let free =
      market.replacingOccurrences(of: "METHOD", with: "")
      + "/// @always\nfunc ok(_ market: Market) async -> Bool { await market.sum() <= 1 }"
    for source in [method, free] {
      try assertFixed(
        source, by: "left -= 1; sold += 1", "if left > 0 { left -= 1; sold += 1 }", rule: "ok",
        calls: 2)
    }
  }

  func testRulesAboutTheFutureAndPlainValuesAwait() throws {
    try assertFixed(
      """
      actor Shop {
        private var asked = false
        private var sold = false
        func buy() async { asked = true; await Task.yield(); if !asked { sold = true } }
        func hasAsked() async -> Bool { asked }
        func hasSold() async -> Bool { sold }
      }
      /// @leadsTo isSold
      func isAsked(_ shop: Shop) async -> Bool { await shop.hasAsked() }
      func isSold(_ shop: Shop) async -> Bool { await shop.hasSold() }
      """, by: "if !asked { sold = true }", "sold = true", rule: "isAsked")
    try assertFixed(
      """
      func half(_ n: Int) async -> Int { n / 2 }
      func cut(_ n: Int) -> Int { n / 1 }
      /// @contract cut
      func cuts(_ n: Int, _ result: Int) async -> Bool { await half(n) == result }
      """, by: "n / 1", "n / 2", rule: "cuts")
  }

  func testViewMergesStatesWhereNothingRuns() throws {
    for head in ["actor Shop", "@MainActor final class Shop"] {
      let plain = """
        \(head) {
          private(set) var left = 1
          private(set) var sold = 0
          private var log = 0
          init() {}
          func buy() async {
            if left == 0 { return }
            await Task.yield()
            if left > 0 { left -= 1; sold += 1 }
          }
          func note(_ again: Bool) { log = again ? (log + 1) % 3 : 0 }
          /// @always
          func once() -> Bool { sold <= 1 }
        }

        """
      let source =
        plain
        + "/// @view\nfunc key(_ shop: Shop) async -> [Int] { [await shop.left, await shop.sold] }"
      XCTAssertLessThan(try check(source).distinctStates, try check(plain).distinctStates)
      try assertFixed(
        source.replacingOccurrences(of: "if left > 0", with: "if left >= 0"),
        by: "if left >= 0", "if left > 0", rule: "once", calls: 2)
    }
  }

  /// The view leaves out `limit`, which code that waits reads when it goes on.
  func testViewKeepsWhatRunningCodeReads() throws {
    let sell = "if sold < limit { sold += 1 }"
    for buy in [
      "func buy() async { await Task.yield(); \(sell) }",
      "func buy() { Task { await Task.yield(); \(sell) } }",
      "func buy() async { async let one: Void = go(); await one }\n  private func go() async { await Task.yield(); \(sell) }",
      "func buy() async { let (s, c) = AsyncStream<Int>.makeStream(); Task { await Task.yield(); c.finish() }; for await _ in s {}; \(sell) }",
    ] {
      try assertFixed(
        """
        actor Shop {
          private var sold = 0
          private var limit = 1
          func setLimit(_ isHigh: Bool) { limit = isHigh ? 2 : 1 }
          \(buy)
          /// @always
          func once() -> Bool { sold <= 1 }
          /// @view
          func key() -> Int { sold }
        }
        """, by: "isHigh ? 2 : 1", "1", rule: "once", calls: 2)
    }
  }

  func testViewKeepsWhichCallsRanForLinearizable() throws {
    try assertFixed(
      """
      /// @linearizable
      actor Counter {
        private var count = 0
        private var log = 0
        func next() async -> Int { log = (log + 1) % 2; let n = count; await Task.yield(); count = (n + 1) % 3; return n }
        /// @view
        func key() -> Int { count }
      }
      """, by: "let n = count; await Task.yield()", "await Task.yield(); let n = count",
      rule: "Linearizable", calls: 2)
  }

  func testViewRefusals() {
    let source = """
      final class Note: Sendable { let text = 1 }
      actor Shop {
        private(set) var sold = 0
        let note = Note()
        func buy() async { await Task.yield(); sold = 1 }
        /// @always
        func once() -> Bool { sold <= 1 }
        EXTRA
      }

      """
    for (extra, view, reason) in [
      ("", "func key(_ shop: isolated Shop) -> Note { shop.note }", "returns an object"),
      ("", "func key(_ shop: Shop) async -> Int { await Task.yield(); return 1 }", "waits at"),
      (
        "/// @eventually\n  func ends() -> Bool { sold == 1 }",
        "func key(_ shop: isolated Shop) -> Int { shop.sold }",
        "can hide what a rule about the future looks for"
      ),
    ] {
      assertRefused(
        source.replacingOccurrences(of: "EXTRA", with: extra) + "/// @view\n" + view, reason)
    }
  }

  func testRuleRefusesAnAwaitThatWaitsOrChangesState() {
    for (body, reason) in [
      ("await shop.slow() <= 1", "ok(_:) awaits Shop.slow(), which waits at static Task<>.yield()"),
      ("await Task.yield(); return true", "ok(_:) waits at static Task<>.yield()"),
      ("await MainActor.run { true }", "ok(_:) waits at static MainActor.run"),
      ("let task = Task { true }; return await task.value", "ok(_:) starts a task"),
      ("let f: @Sendable () async -> Bool = { true }; return await f()", "awaits a closure"),
      ("await shop.add() <= 9", "ok(_:) awaits Shop.add(), which changes state"),
      ("await shop.limit <= 9", "ok(_:) awaits Shop.limit.getter, which changes state"),
    ] {
      assertRefused(
        awaitedShop + "/// @always\nfunc ok(_ shop: Shop) async -> Bool { \(body) }", reason)
    }
    assertRefused(
      """
      actor Shop {
        private(set) var sold = 0
        func buy() async { if await ok(self) { sold = 1 } }
      }
      /// @always
      func ok(_ shop: Shop) async -> Bool { await shop.sold <= 1 }
      """, "ok(_:) is an async rule that Shop.buy() calls")
  }

  func testEveryKindOfActionTakesPartInTheSchedule() throws {
    try assertFixed(
      """
      actor Shop {
        fileprivate var stock = 1
        fileprivate var sold = 0
        fileprivate func take() { stock -= 1; sold += 1 }
      }
      func buy(_ shop: isolated Shop) async {
        if shop.stock > 0 { await Task.yield(); shop.take() }
      }
      /// @always
      func neverOversold(_ shop: isolated Shop) -> Bool { shop.sold <= 1 }
      """, by: "await Task.yield(); shop.take()", "shop.take(); await Task.yield()",
      rule: "neverOversold")
    try assertFixed(
      """
      enum Shop {
        @MainActor static var stock = 1
        @MainActor static func buy() async { if stock > 0 { await Task.yield(); stock -= 1 } }
      }
      /// @always
      @MainActor func neverNegative() -> Bool { Shop.stock >= 0 }
      """, by: "await Task.yield(); stock -= 1", "stock -= 1; await Task.yield()",
      rule: "neverNegative")
    try assertFixed(
      """
      actor Till {
        private var cash = 1
        private(set) var low = 0
        func pay() async { if cash > 0 { await Task.yield(); cash -= 1; low = min(low, cash) } }
      }
      @MainActor final class Shop {
        let till = Till()
        private(set) var seen = 0
        init() {}
        func look() async { seen = await till.low }
      }
      /// @always
      @MainActor func neverNegative(_ shop: Shop) -> Bool { shop.seen >= 0 }
      """, by: "await Task.yield(); cash -= 1", "cash -= 1; await Task.yield()",
      rule: "neverNegative")
    try assertFixed(
      """
      nonisolated(unsafe) var low = 0
      actor Bank {
        private var cash = 1
        func pay() async { if cash > 0 { await Task.yield(); cash -= 1; low = min(low, cash) } }
      }
      let bank = Bank()
      func rest() async { await Task.yield() }
      /// @always
      func neverNegative() -> Bool { low >= 0 }
      """, by: "await Task.yield(); cash -= 1", "cash -= 1; await Task.yield()",
      rule: "neverNegative")
    assertRefused(
      """
      nonisolated(unsafe) var seen = 0
      actor Bank { func pay() async { seen -= 1 } }
      func look() async { seen += 1 }
      /// @always
      func valid() -> Bool { seen >= 0 }
      """, "Bank.pay() can overlap other calls, so it can't be left out")
  }

  func testLatestSearchWins() throws {
    try assertFixed(
      """
      @MainActor final class Search {
        private var task: Task<Void, Never>?
        private var latest = 0
        private var isFresh = true
        init() {}
        private func ask(_ n: Int) async -> Int { await Task.yield(); return n }
        func type() {
          latest += 1
          let n = latest
          task?.cancel()
          task = Task {
            let answer = await ask(n)
            _ = 0
            isFresh = answer == latest
          }
        }
        /// @always
        func latestWins() -> Bool { isFresh }
      }
      """, by: "_ = 0", "if Task.isCancelled { return }", rule: "latestWins")
  }

  func testCancelledSleepCanEndEitherWay() throws {
    let source = """
      actor Saver {
        private var task: Task<Void, Error>?
        private var isOpen = true
        private var wasLate = false
        private var threw = false
        func edit() {
          if !isOpen { return }
          task?.cancel()
          task = Task {
            do { try await Task.sleep(nanoseconds: 1) } catch { threw = true; throw error }
            _ = 0
            if !isOpen { wasLate = true }
          }
        }
        func close() { isOpen = false; task?.cancel() }
        /// @always
        func neverSavesLate() -> Bool { RULE }
      }
      """
    let late = source.replacingOccurrences(of: "RULE", with: "!wasLate")
    try assertFixed(
      late, by: "_ = 0", "try Task.checkCancellation()", rule: "neverSavesLate", calls: 1)
    XCTAssertEqual(
      try check(source.replacingOccurrences(of: "RULE", with: "!threw"), calls: 1).violation?.name,
      "neverSavesLate")
  }

  func testOnlyStructuredTasksInheritCancellation() throws {
    try assertFixed(
      """
      actor Parent {
        private var sawCancel = false
        private func work() async { await Task.yield(); if Task.isCancelled { sawCancel = true } }
        func run() async {
          let task = Task { async let child: Void = work(); await child }
          await Task.yield()
          task.cancel()
          await task.value
        }
        /// @always
        func isUnseen() -> Bool { !sawCancel }
      }
      """, by: "async let child: Void = work(); await child", "await Task { await work() }.value",
      rule: "isUnseen", calls: 1)
  }

  func testCancellationCanArriveAfterTheTaskStarts() throws {
    let source = """
      actor Scope {
        private var ended = 0
        private func work() async {
          do { try await Task.sleep(nanoseconds: 1); ended = 1 } catch { ended = 2 }
        }
        func run(_ waits: Bool) async { async let child: Void = work(); if waits { await child } }
        /// @always
        func rule() -> Bool { ended != RESULT }
      }
      """
    for result in ["1", "2"] {
      XCTAssertEqual(
        try check(
          source.replacingOccurrences(of: "RESULT", with: result)
            .replacingOccurrences(of: "if waits { await child }", with: "_ = waits"), calls: 1
        ).violation?.name, "rule")
    }
    XCTAssertEqual(
      try check(
        source.replacingOccurrences(of: "RESULT", with: "2")
          .replacingOccurrences(of: "if waits { await child }", with: "await child"), calls: 1
      ).status, .success)
  }

  func testRepeatedCancellationChecksAreNotCovered() throws {
    let source = """
      var done = 0
      private func work() async {
        for _ in 0..<2 { if Task.isCancelled { return }; done += 1 }
      }
      func run() async { let task = Task { await work() }; task.cancel(); await task.value }
      /// @always
      func valid() -> Bool { done >= 0 }
      """
    let note = "NOT COVERED by this result: a cancellation that arrives between two checks"
    XCTAssertTrue(
      try compile(source).notes.contains { $0.hasPrefix(note) && $0.contains("work()") })
    let once = source.replacingOccurrences(of: "for _ in 0..<2 { if", with: "do { if")
    XCTAssertFalse(try compile(once).notes.contains { $0.hasPrefix(note) })
  }

  func testTaskGroupReturnsChildrenAsTheyFinish() throws {
    try assertFixed(
      """
      actor Sum {
        private var result = 0
        private func part(_ n: Int) async -> Int { await Task.yield(); return n }
        func run() async {
          result = await withTaskGroup(of: Int.self) { group in
            group.addTask { await self.part(1) }
            group.addTask { await self.part(2) }
            var sum = 0
            for await n in group { sum = sum * 2 + n }
            return sum
          }
        }
        /// @always
        func isTheSame() -> Bool { result == 0 || result == 4 || result == 3 }
      }
      """, by: "sum = sum * 2 + n", "sum += n", rule: "isTheSame", calls: 1)
  }

  func testThrowingTaskGroupCancelsAndWaits() throws {
    let source = """
      struct Fault: Error {}
      actor Loads {
        private var log = 0
        private func work(_ n: Int) async {
          do { try await Task.sleep(nanoseconds: 1); log += n } catch { log += 10 * n }
        }
        func run() async {
          log = 0
          do {
            try await withThrowingTaskGroup(of: Void.self) { group in
              group.addTask { await self.work(1) }
              group.addTask { await self.work(2) }
              BODY
            }
            log += 200
          } catch { log += 100 }
        }
        /// @always
        func rule() -> Bool { log != RESULT }
      }
      """
    func status(_ body: String, _ result: Int) throws -> CheckStatus {
      try check(
        source.replacingOccurrences(of: "BODY", with: body)
          .replacingOccurrences(of: "RESULT", with: "\(result)"), calls: 1
      ).status
    }
    // Compiled Swift reaches each of these results, and none of those further down.
    for (body, result) in [
      ("", 203), ("throw Fault()", 130), ("throw Fault()", 103), ("group.cancelAll()", 230),
      ("group.addTask { throw Fault() }", 203),
      ("group.addTask { throw Fault() }; try await group.waitForAll()", 103),
    ] {
      XCTAssertEqual(try status(body, result), .invariantViolation, "\(body) \(result)")
    }
    for (body, result) in [
      ("", 230), ("throw Fault()", 100), ("throw Fault()", 203),
      ("group.addTask { throw Fault() }", 103),
      ("group.addTask { throw Fault() }; try await group.waitForAll()", 203),
    ] {
      XCTAssertEqual(try status(body, result), .success, "\(body) \(result)")
    }
  }

  func testCancelledGroupStartsNoMoreTasks() throws {
    try assertFixed(
      """
      actor Race {
        private var extra = 0
        func run() async {
          await withTaskGroup(of: Void.self) { group in
            group.cancelAll()
            group.addTask { await self.add() }
            if !group.isCancelled { await self.add() }
          }
        }
        private func add() { extra += 1 }
        /// @always
        func startsNone() -> Bool { extra == 0 }
      }
      """, by: "group.addTask {", "_ = group.addTaskUnlessCancelled {", rule: "startsNone", calls: 1
    )
  }

  func testAsyncFunctionCanReturnByAddress() throws {
    try assertFixed(
      """
      private protocol Source: Sendable { associatedtype Item; func get() async -> Item }
      private struct One: Source { func get() async -> Int { 1 } }
      private func fetch<S: Source>(_ source: S) async -> S.Item { await source.get() }
      var total = 0
      func load() async { let old = total; let one = await fetch(One()); total = old + one; calls += 1 }
      private var calls = 0
      /// @always
      func countsAll() -> Bool { total == calls }
      """, by: "total = old + one", "total += one", rule: "countsAll")
  }

  func testContinuationHandsALockOver() throws {
    try assertFixed(
      """
      actor Lock {
        private var isHeld = false
        private var waiters: [CheckedContinuation<Void, Never>] = []
        private var inside = 0
        private func lock() async {
          if !isHeld { isHeld = true; return }
          await withCheckedContinuation { waiters.append($0) }
        }
        private func unlock() {
          isHeld = false
          if !waiters.isEmpty { waiters.removeFirst().resume() }
        }
        func work() async { await lock(); inside += 1; await Task.yield(); inside -= 1; unlock() }
        /// @always
        func isAlone() -> Bool { inside <= 1 }
      }
      """, by: "isHeld = false\n    if !waiters.isEmpty { waiters",
      "if waiters.isEmpty { isHeld = false } else { waiters", rule: "isAlone")
  }

  func testDroppedContinuationIsReported() throws {
    try assertFixed(
      """
      actor Gate {
        private var waiter: CheckedContinuation<Int, Never>?
        private var got = 0
        func wait() async {
          _ = 0
          got = await withCheckedContinuation { waiter = $0 }
        }
        func open() { waiter?.resume(returning: 1); waiter = nil }
        /// @always
        func valid() -> Bool { got <= 1 }
      }
      """, by: "_ = 0", "if waiter != nil { return }", rule: "ContinuationsAreResumed")
  }

  func testSecondResumeStops() throws {
    let source = """
      actor Gate {
        private var waiter: UnsafeContinuation<Int, Never>?
        private var got = 0
        func wait() async {
          if waiter != nil { return }
          got = await withUnsafeContinuation { waiter = $0 }
        }
        func open() { waiter?.resume(returning: 1); waiter = nil }
        /// @always
        func valid() -> Bool { got <= 1 }
      }
      """
    XCTAssertEqual(try check(source).status, .success)
    let twice = try check(source.replacingOccurrences(of: "; waiter = nil", with: ""))
    XCTAssertEqual(twice.status, .error)
    XCTAssertTrue(twice.failure?.message.contains("resumed more than once") == true)
  }

  func testThrowingContinuation() throws {
    let source = """
      struct Fault: Error {}
      actor Line {
        private var waiters: [Int: CheckedContinuation<Int, any Error>] = [:]
        private var next = 0
        private var sum = 0
        private var faults = 0
        func wait() async {
          let id = next
          next += 1
          do { sum += try await withCheckedThrowingContinuation { waiters[id] = $0 } } catch { faults += 1 }
        }
        func now() async { sum += await withCheckedContinuation { $0.resume(returning: 0) } }
        func pass() { waiters.removeValue(forKey: 0)?.resume(returning: 1) }
        func fail() { waiters.removeValue(forKey: 1)?.resume(throwing: Fault()) }
        /// @always
        func rule() -> Bool { sum <= 1 && faults <= LIMIT }
      }
      """
    for (limit, status) in [("0", CheckStatus.invariantViolation), ("1", .success)] {
      XCTAssertEqual(
        try check(source.replacingOccurrences(of: "LIMIT", with: limit)).status, status)
    }
  }

  func testLocksInAsyncPrograms() throws {
    try assertFixed(
      """
      import Foundation
      final class Store: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        private var calls = 0
        init() {}
        private func read() -> Int { lock.withLock { count } }
        private func write(_ value: Int) { lock.lock(); count = value; calls += 1; lock.unlock() }
        private func bump() { lock.withLock { count += 1; calls += 1 } }
        func add() async { let old = read(); await Task.yield(); write(old + 1) }
        /// @always
        func countsAll() -> Bool { lock.withLock { count == calls } }
      }
      """, by: "let old = read(); await Task.yield(); write(old + 1)",
      "await Task.yield(); bump()", rule: "countsAll")
  }

  func testLockThatIsHeldIsNotTaken() throws {
    for body in [
      "func add() { lock.lock(); lock.withLock { count += 1 }; lock.unlock() }",
      "func add() async { lock.lock(); await Task.yield(); count += 1; lock.unlock() }",
    ] {
      let result = try check(
        """
        import Foundation
        final class Store: @unchecked Sendable {
          private let lock = NSLock()
          private var count = 0
          init() {}
          \(body)
          /// @always
          func valid() -> Bool { count >= 0 }
        }
        """)
      XCTAssertEqual(result.status, .error, body)
      XCTAssertTrue(
        result.failure?.message.contains("taking a lock that is held") == true, body)
    }
  }

  /// Checks as the command does, with fewer values and calls when the search is too long.
  private func search(_ source: String) throws -> (result: CheckResult, notes: [String]) {
    var model = try compile(source, calls: nil)
    var options = CheckOptions(source: .text(model.module), config: .text(model.config))
    options.allowsWideIntegers = true
    options.loadModule = { $0 == silLibraryModuleName ? silLibraryModule : nil }
    let result = try checkSilSearch(
      options, narrowed: model.narrowed.first, check: parallelCheck,
      isRestarting: { next, _ in model = next },
      bounded: { _ in })
    return (result, model.notes)
  }

  func testLongSearchTriesFewerValues() throws {
    let source = """
      @MainActor final class Search {
        private(set) var shown = 0
        private var latest = 0
        init() {}
        private func fetch(_ n: Int) async -> Int { await Task.yield(); return n }
        func type(_ n: Int) {
          latest = n
          Task { let r = await fetch(n); if r == latest { shown = r } }
        }
        /// @always
        func isFresh() -> Bool { shown == 0 || shown == latest || latest != RESULT }
      }
      """
    let correct = try search(source.replacingOccurrences(of: "RESULT", with: "9"))
    XCTAssertEqual(correct.result.status, .success)
    XCTAssertTrue(
      correct.notes.contains(
        "NOT COVERED by this result: other values of Search.type(_:), tried with only -1, 0 and 2"),
      "\(correct.notes)")
    XCTAssertLessThan(correct.result.distinctStates, 1500)
    // The answer for one value is shown after another one is typed.
    let stale = try search(source.replacingOccurrences(of: "RESULT", with: "2"))
    XCTAssertEqual(stale.result.violation?.name, "isFresh")
  }

  func testGivenCallsAreKept() throws {
    let source = """
      actor Counter {
        private var count = 0
        func add() async { await Task.yield(); count += 1 }
        /// @always
        func valid() -> Bool { count >= 0 }
      }
      """
    XCTAssertTrue(try compile(source, calls: 2).narrowed.isEmpty)
    XCTAssertFalse(try compile(source, calls: nil).narrowed.isEmpty)
  }

  func testRulesAboutTheFutureFollowStartedCalls() throws {
    let load = """
      @MainActor var isLoading = false
      @MainActor var isDone = false
      @MainActor private func fetch() async { await Task.yield() }
      /// @fair
      @MainActor func load() async {
        if isLoading || isDone { return }
        isLoading = true
        await fetch()
        isDone = true
      }
      /// TAG
      @MainActor func RULE() -> Bool { SHOWN }
      @MainActor func loaded() -> Bool { isDone }
      """
    func rule(_ tag: String, _ name: String, _ shown: String) -> String {
      load.replacingOccurrences(of: "TAG", with: tag).replacingOccurrences(of: "RULE", with: name)
        .replacingOccurrences(of: "SHOWN", with: shown)
    }
    let eventually = rule("@eventually", "finishes", "isDone")
    XCTAssertEqual(try check(eventually).status, .success)
    // Nothing makes a call start, but one that started goes on.
    let unfair = eventually.replacingOccurrences(of: "/// @fair\n", with: "")
    XCTAssertEqual(try check(unfair).violation?.name, "finishes")
    let leads = rule("@leadsTo loaded", "loading", "isLoading")
      .replacingOccurrences(of: "/// @fair\n", with: "")
    try assertFixed(
      leads.replacingOccurrences(of: "isDone = true", with: "if !isLoading { isDone = true }"),
      by: "if !isLoading { isDone = true }", "isDone = true", rule: "loading")
  }

  func testRuleAboutTheFutureSeesTasksAndEveryCall() throws {
    try assertFixed(
      """
      actor Seat {
        private var isTaken = false
        func sit() {
          if isTaken { return }
          isTaken = true
          Task { await Task.yield(); if !isTaken { isTaken = false } }
        }
        /// @alwaysEventually
        func isFree() -> Bool { !isTaken }
      }
      """, by: "if !isTaken { isTaken = false }", "isTaken = false", rule: "isFree")
    let endless = try check(
      """
      actor Counter {
        private var count = 0
        func add() async { await Task.yield(); count += 1 }
        /// @eventuallyAlways
        func valid() -> Bool { count >= 0 }
      }
      """)
    XCTAssertEqual(endless.status, .error)
    XCTAssertTrue(
      endless.failure?.message.contains("liveness requires a finite state graph") == true)
  }

  func testStreamsEndAsInCompiledSwift() throws {
    let source = """
      struct Fault: Error {}
      actor Hub {
        private var got = 0
        func run(_ fails: Bool) async {
          got = 0
          let (stream, sender) = AsyncThrowingStream.makeStream(of: Int.self)
          let task = Task {
            sender.yield(1)
            await Task.yield()
            sender.yield(2)
            sender.finish(throwing: fails ? Fault() : nil)
          }
          do { for try await n in stream { got += n }; got += 10 } catch { got += 20 }
          await task.value
        }
        func cancel() async {
          got = 0
          let (stream, sender) = AsyncStream.makeStream(of: Int.self)
          let task = Task { () -> Int in var sum = 0; for await n in stream { sum += n }; return sum }
          await Task.yield()
          task.cancel()
          sender.yield(5)
          got = 100 + (await task.value)
        }
        /// @always
        func rule() -> Bool { got != RESULT }
      }
      """
    // One value never overtakes another, so only 11 is impossible. Compiled Swift reaches 105 too, in 8
    // of 50,933 rounds.
    for (result, status) in [
      (13, CheckStatus.invariantViolation), (23, .invariantViolation), (100, .invariantViolation),
      (105, .invariantViolation), (12, .invariantViolation), (11, .success),
    ] {
      XCTAssertEqual(
        try check(source.replacingOccurrences(of: "RESULT", with: "\(result)"), calls: 1).status,
        status, "\(result)")
    }
  }

  func testReaderOfAStreamLetsOtherCallsIn() throws {
    try assertFixed(
      """
      actor Hub {
        private var sender: AsyncStream<Bool>.Continuation?
        private var sum = 0
        private var added = 0
        func listen() async {
          if sender != nil { return }
          let stream = AsyncStream<Bool> { sender = $0 }
          for await _ in stream { let old = sum; await Task.yield(); sum = old + 1; added += 1 }
        }
        func send() { sender?.yield(true) }
        func add() { sum += 1; added += 1 }
        /// @always
        func countsAll() -> Bool { sum == added }
      }
      """, by: "let old = sum; await Task.yield(); sum = old + 1",
      "await Task.yield(); sum += 1", rule: "countsAll")
  }

  func testStreamsNeverDropAValue() throws {
    for (policy, count, message) in [
      (".bufferingNewest(1)", 1, "an AsyncStream that drops values"),
      (".unbounded", 11, "more than 10 values that wait in an AsyncStream"),
    ] {
      let result = try check(
        """
        var sum = 0
        func run() async {
          let stream = AsyncStream(Int.self, bufferingPolicy: \(policy)) { sender in
            for n in 0..<\(count) { sender.yield(n) }
            sender.finish()
          }
          for await n in stream { sum = n }
        }
        /// @always
        func valid() -> Bool { sum >= 0 }
        """, calls: 1)
      XCTAssertEqual(result.status, .error, policy)
      XCTAssertTrue(result.failure?.message.contains(message) == true, policy)
    }
  }

  func testReaderCanWaitBetweenTwoValuesOfOneStep() throws {
    // The sender sends the last value and finishes in one step, on another thread. Two overlapping
    // calls reach 11 in compiled Swift, once in 400,000 rounds.
    let source = """
      actor Hub {
        private var got = 0
        func run() async {
          got = 0
          let (stream, sender) = AsyncStream.makeStream(of: Int.self)
          let task = Task { sender.yield(1); await Task.yield(); sender.yield(2); sender.finish() }
          for await n in stream { got += n }
          got += 10
          await task.value
        }
        /// @always
        func rule() -> Bool { got != 11 }
      }
      """
    XCTAssertEqual(try check(source).violation?.name, "rule")
    XCTAssertEqual(try check(source, calls: 1).status, .success)
  }

  func testMixedSendersAreNotCovered() throws {
    let source = """
      actor Hub {
        private let sender: AsyncStream<Int>.Continuation
        private let stream: AsyncStream<Int>
        private var sum = 0
        init() { (stream, sender) = AsyncStream.makeStream(of: Int.self) }
        func send() { sender.yield(1); sender.yield(2) }
        /// @always
        func valid() -> Bool { sum == 0 }
      }
      """
    let note =
      "NOT COVERED by this result: values of two senders that mix within one step of Hub.send()"
    XCTAssertTrue(try compile(source).notes.contains(note))
    let once = source.replacingOccurrences(of: "sender.yield(1); ", with: "")
    XCTAssertFalse(try compile(once).notes.contains(note))
  }
}
