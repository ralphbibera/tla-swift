import Foundation
import XCTest

@testable import TLA

/// The names and reasons that a check prints are those of the program, not of its translation.
final class SilMessageTests: XCTestCase {
  private func compile(_ text: String) throws -> [SilModel] {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).swift")
    try text.write(to: file, atomically: true, encoding: .utf8)
    defer { do { try FileManager.default.removeItem(at: file) } catch { XCTFail("\(error)") } }
    return try compileSilGroups([file.path], calls: 2)
  }

  private func check(_ model: SilModel) throws -> CheckResult {
    var options = CheckOptions(source: .text(model.module), config: .text(model.config))
    options.allowsWideIntegers = true
    options.programView = model.view
    options.loadModule = { model.modules[$0] }
    return try checkSilSearch(options, model: model, check: parallelCheck, bounded: { _ in })
  }

  private func lines(_ text: String) throws -> String {
    try compile(text).flatMap { $0.fileNotes + $0.notes }.joined(separator: "\n")
  }

  private func findCrash(_ text: String) throws -> String? {
    for model in try compile(text) {
      if let message = try check(model).crashMessage {
        return message.split(separator: "\n").last.map(String.init)
      }
    }
    return nil
  }

  func testAStepOfAnOverrideHasItsWholeName() throws {
    let models = try compile(
      """
      class Parser {
        fileprivate(set) var tokens: [String] = []
        func push(_ token: String) {}
        func clear() {}
      }
      final class Strict: Parser {
        override func push(_ token: String) { tokens.append(token) }
        override func clear() { tokens = ["", "", ""] }
      }
      /// @always
      func isShort(_ parser: Parser) -> Bool { parser.tokens.count != LIMIT }
      """.replacingOccurrences(of: "LIMIT", with: "1"))
    let trace = try XCTUnwrap(check(models[0]).violation?.trace)
    XCTAssertEqual(trace.last?.label, "Strict_push(\"a\")")
  }

  func testAFailedPreconditionOfAHelperIsNamed() throws {
    func queue(_ body: String) -> String {
      """
      struct Queue {
        private(set) var items: [Int] = []
        private(set) var served = 0
        init() {}
        mutating func serve() { served += 1; \(body) }
        private func first(_ n: Int) -> Int {
          precondition(n > 0, "none left"); return n
        }
        private mutating func take() {
          precondition(!items.isEmpty, "empty"); items.removeFirst()
        }
        private func tried(_ n: Int) throws -> Int {
          precondition(n > 0, "too few"); if n > 5 { throw CancellationError() }; return n
        }
        private func both(_ n: Int) -> Int {
          precondition(n > -9, "first"); precondition(n > 0, "second"); return n
        }
        private func outer(_ n: Int) -> Int { precondition(n < 9); return first(n) }
        private var head: Int { precondition(!items.isEmpty, "no head"); return 1 }
      }
      /// @always
      func fine(_ queue: Queue) -> Bool { queue.served < 99 }
      """
    }
    for (body, text) in [
      ("take()", "empty"), ("served = first(0)", "none left"),
      ("served = (try? tried(0)) ?? 1", "too few"), ("served = both(0)", "second"),
      ("served = outer(0)", "none left"), ("served = head", "no head"),
      ("served = [0].map { first($0) }[0]", "none left"),
    ] {
      XCTAssertEqual(
        try findCrash(queue(body)),
        "\"Swift traps: Precondition failed: \(text) in Queue.serve()\"", body)
    }
  }

  func testAFailedPreconditionOfAnAwaitedHelperIsNamed() throws {
    XCTAssertEqual(
      try findCrash(
        """
        actor Queue {
          private(set) var served = 0
          init() {}
          func serve() async { served = await first(served) }
          private func first(_ n: Int) async -> Int { precondition(n > 0, "none left"); return n }
        }
        /// @always
        func fine(_ queue: Queue) async -> Bool { await queue.served < 99 }
        """), "\"Swift traps: Precondition failed: none left in Queue.serve()\"")
  }

  func testNoNameOfTheLibraryIsListed() throws {
    let found = try lines(
      """
      final class Item { let name: String; init(_ name: String) { self.name = name } }
      struct Cart {
        private(set) var items: [Item] = []
        private(set) var first: Item? = nil
        init() {}
        mutating func add(_ name: String) {
          if items.count < 2 { items.append(Item(name)); first = items[0] }
        }
      }
      @_specialize(exported: true, where T == Int)
      public func twice<T>(_ value: T) -> [T] { [value, value] }
      func plain(_ n: Int) -> Int { n &+ 1 }
      /// @always
      func fits(_ cart: Cart) -> Bool { cart.items.count < 3 }
      """)
    XCTAssertFalse(found.contains("specialized"), found)
    XCTAssertFalse(found.contains("_ArrayBuffer"), found)
    XCTAssertTrue(found.contains("twice<A>(_:)"), found)
    XCTAssertTrue(found.contains("plain(_:)"), found)
  }

  func testTheFirstUseOfAGlobalHasItsName() throws {
    let found = try lines(
      """
      nonisolated(unsafe) private(set) var issued = 0
      private func next() -> Int { issued += 1; return issued }
      let admin: Int = next()
      func register() -> Int { issued < 3 ? next() : 0 }
      func isAdmin(_ id: Int) -> Bool { id == admin }
      /// @always
      func hasOne() -> Bool { issued >= 0 }
      """)
    XCTAssertTrue(found.contains("actions: register(), isAdmin(_:), admin\n"), found)
  }

  func testCodeOfOneActorCanNotRunInParallel() throws {
    let limiter = """
      LOCK
      actor Limiter {
        private(set) var inside = 0
        private var waiters: [CheckedContinuation<Void, Never>] = []
        private var seen: [Int: Int] = [:]
        func enter() async {
          if inside >= 1 { await withCheckedContinuation { waiters.append($0) } }
          inside += 1
        }
        func leave() {
          guard inside > 0 else { return }
          inside -= 1
          seen = [:]
          if !waiters.isEmpty { waiters.removeFirst().resume() }
          USE
        }
      }
      /// @always
      func fits(_ limiter: Limiter) async -> Bool { await limiter.inside <= 9 }
      """
    func notes(_ lock: String, _ use: String) throws -> String {
      try lines(
        limiter.replacingOccurrences(of: "LOCK", with: lock)
          .replacingOccurrences(of: "USE", with: use))
    }
    XCTAssertFalse(try notes("", "").contains("run in parallel"))
    let shared = try notes("nonisolated(unsafe) var total: [Int] = []", "total = []")
    XCTAssertTrue(shared.contains("can run in parallel in Limiter.leave()"), shared)
  }
}
