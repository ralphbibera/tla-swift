import Foundation
import XCTest

@testable import TLA

/// Files that are checked for crashes in functions that change nothing.
final class SilCrashTests: XCTestCase {
  private func compile(_ text: String) throws -> SilModel { try compileAll(text)[0] }

  private func compileAll(_ text: String) throws -> [SilModel] {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).swift")
    try text.write(to: file, atomically: true, encoding: .utf8)
    defer { do { try FileManager.default.removeItem(at: file) } catch { XCTFail("\(error)") } }
    return try compileSilGroups([file.path], calls: nil)
  }

  /// The result and the notes, with those of a search that started again.
  private func check(_ model: SilModel) throws -> (result: CheckResult, notes: String) {
    var options = CheckOptions(source: .text(model.module), config: .text(model.config))
    options.allowsWideIntegers = true
    options.programView = model.view
    options.loadModule = { $0 == silLibraryModuleName ? silLibraryModule : nil }
    var last = model
    let result = try checkSilSearch(
      options, model: model, check: parallelCheck, isRestarting: { next, _ in last = next },
      bounded: { _ in })
    return (result, last.notes.joined(separator: "\n"))
  }

  /// The crash in words, or nil when the check passes.
  private func findCrash(_ text: String) throws -> String? {
    for one in try compileAll(text) {
      if let message = try check(one).result.crashMessage {
        return message.split(separator: "\n").last.map(String.init)
      }
    }
    return nil
  }

  private func assertCrash(
    _ text: String, _ expected: String, fixed: (String, String), line: UInt = #line
  ) throws {
    XCTAssertEqual(try findCrash(text), "\"Swift traps: \(expected)\"", line: line)
    let repaired = text.replacingOccurrences(of: fixed.0, with: fixed.1)
    XCTAssertNotEqual(repaired, text, line: line)
    XCTAssertNil(try findCrash(repaired), line: line)
  }

  func testFunctionWithoutStateIsCalledWithEachValue() throws {
    let text = "func firstTwo(_ xs: [Int]) -> Int { xs.count > 9 ? 0 : xs[0] + xs[1] }"
    try assertCrash(
      text, "Index out of range in firstTwo(<<>>)", fixed: ("xs.count > 9", "xs.count < 2"))
    let result = try check(compile(text)).result
    XCTAssertEqual(result.status, .assumptionViolation)
    try assertCrash(
      "func share(_ total: Int, among people: Int) -> Int { people == 9 ? 0 : total / people }",
      "Fatal error: Division by zero in share(-3, among: 0)", fixed: ("== 9", "== 0"))
  }

  /// The results of the typed engine, which may not hand over, and of the whole check.
  private func checkTyped(_ text: String) throws -> (typed: CheckResult?, general: CheckResult) {
    let model = try compile(text)
    var options = CheckOptions(source: .text(model.module), config: .text(model.config))
    options.allowsWideIntegers = true
    options.loadModule = { $0 == silLibraryModuleName ? silLibraryModule : nil }
    let search = try StateSearch(options, nil, nil, 0, Clock { 0 })
    let typed = try withLargeStack { try runTypedTierIfEligible(search: search) }
    options.isTypedTierDisabled = true
    return (typed, try parallelCheck(options))
  }

  func testReadersKeepTheTypedSearch() throws {
    let readers = [
      ("Int", "(cells.max() ?? 0) - (cells.min() ?? 0)"),
      ("[Int]", "cells.sorted { $0 > $1 }"),
      ("Int", "cells.max { $0 < $1 } ?? 0"),
      ("Int", "cells.firstIndex(of: 1) ?? 9"),
      ("Int", "Dictionary(grouping: cells) { $0 }.count"),
      ("Double", "Double(cells[0]) / 2"),
      ("Int", "var n = 0; for c in cells where c > 0 { n += c }; return n"),
      ("Int", "whole(cells[0])"),
    ]
    for (type, body) in readers {
      let (typed, general) = try checkTyped(
        """
        struct Grid {
          private(set) var cells = [0, 0]
          mutating func set(_ i: Int, _ v: Int) { if i >= 0, i < 2, v >= 0 { cells[i] = v } }
          func read() -> \(type) { \(body) }
          private func whole(_ n: Int) -> Int { precondition(n >= 0, "negative"); return n }
        }
        """)
      XCTAssertEqual(typed?.status, .success, body)
      XCTAssertEqual(typed?.distinctStates, general.distinctStates, body)
      XCTAssertEqual(typed?.generatedStates, general.generatedStates, body)
      XCTAssertEqual(typed?.depth, general.depth, body)
    }
  }

  func testCrashOfAReaderWithoutTypedCodeIsFound() throws {
    try assertCrash(
      """
      struct Grid {
        private(set) var cells = [1, 1]
        mutating func set(_ i: Int, _ v: Int) { if i >= 0, i < 2 { cells[i] = v } }
        func share() -> Int { 6 / cells.sorted { $0 > $1 }[0] }
      }
      """, "Fatal error: Division by zero in Grid.share()", fixed: ("6 /", "6 +"))
  }

  /// What the checker can't follow is no crash of the program, and doesn't end as one.
  func testRefusalIsNoCrash() throws {
    let text = "/// @neverThrows\nfunc name(_ on: Bool) throws -> String { \"\\u{212A}\" }"
    try assertRefused(text)
    let crash = try check(compile("func half(_ n: Int) -> Int { 6 / n }")).result
    XCTAssertEqual(crash.status, .assumptionViolation)
  }

  private func assertRefused(_ source: String) throws {
    let result = try check(compile(source)).result
    XCTAssertEqual(result.status, .error)
    XCTAssertEqual(result.failure?.exitCode, ExitStatus.error)
    let said = result.crashMessage ?? "none"
    XCTAssertTrue(said.contains("\"tla-swift can't model") && !said.contains("traps"), said)
  }

  #if canImport(Darwin)
    func testAMemoryPressureHandlerIsNoCrash() throws {
      let source = """
        import Foundation
        final class Counter {
          private var n = 0
          private let pressure: DispatchSourceMemoryPressure
          init() {
            pressure = DispatchSource.makeMemoryPressureSource(eventMask: [.warning], queue: .main)
            pressure.activate()
          }
          func add() { n = min(n + 1, 3) }
        }
        """
      let own = try XCTUnwrap(check(compile(source)).result.failure)
      XCTAssertTrue(own.message.contains("tla-swift can't"), own.message)
      XCTAssertTrue(own.message.contains("memory pressure"), own.message)
      XCTAssertFalse(own.message.contains("traps"), own.message)
      XCTAssertEqual(own.exitCode, ExitStatus.error)
      try assertRefused(
        source
          + "\nnonisolated(unsafe) var n = 0\nfunc go() { let c = Counter(); c.add(); n = 1 }\n"
          + "/// @always\nfunc ok() -> Bool { n < 2 }")
      let cache = """
        import Foundation
        final class Cache {
          private var n = 0
          private var source: DispatchSourceMemoryPressure?
          init(observes: Bool) {
            if observes { source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning]) }
          }
          func add() { n += 1; precondition(n < 3) }
        }
        """
      let optional = try check(compile(cache))
      XCTAssertTrue(optional.notes.contains("NOT COVERED by this result: initialization that"))
      XCTAssertEqual(
        try findCrash(cache), "\"Swift traps: Precondition failed in Cache.add()\"")
      let strict = cache.replacingOccurrences(
        of: "{\n    if", with: "{\n    precondition(observes); if")
      XCTAssertEqual(
        try findCrash(strict)?.hasPrefix("\"Swift traps: Precondition failed in Cache.init("), true)
    }
  #endif

  /// The library calls these with a new hasher, which is no state of the program.
  func testHashIsCalledWithANewHasher() throws {
    let item = """
      final class Item: Hashable {
        let id: String
        private var hits = 0
        init(id: String) { self.id = id }
        func add() { hits = 1 }
        func hash(into hasher: inout Hasher) { hasher.combine(id) }
        static func == (a: Item, b: Item) -> Bool { a.id == b.id }
      }
      """
    let (result, notes) = try check(compile(item))
    XCTAssertEqual(result.status, .success, result.crashMessage ?? "")
    XCTAssertFalse(notes.contains("stand-in") || notes.contains("hasher"), notes)
    XCTAssertFalse(notes.contains("hashValue"), notes)
    for (body, call) in [
      (
        "precondition(hits == 0); hasher.combine(id)",
        "Precondition failed in Item.hash(into: Hasher())"
      ),
      ("if hits == 1 { fatalError() }", "Fatal error in Item.hash(into: Hasher())"),
    ] {
      let text = item.replacingOccurrences(of: "hasher.combine(id)", with: body)
      XCTAssertEqual(try findCrash(text), "\"Swift traps: \(call)\"")
    }
    let count = """
      struct Count: Hashable {
        private(set) var n = 0
        mutating func up() { if n < 3 { n += 1 } }
        func hash(into hasher: inout Hasher) { hasher.combine([1, 2, 3][n]) }
      }
      """
    XCTAssertEqual(
      try findCrash(count), "\"Swift traps: Index out of range in Count.hash(into: Hasher())\"")
    XCTAssertNil(try findCrash(count.replacingOccurrences(of: "3][n]", with: "3, 4][n]")))
    XCTAssertEqual(
      try findCrash(
        "struct P: Hashable { let x = 1; func hash(into h: inout Hasher) { fatalError() } }"),
      "\"Swift traps: Fatal error in P.hash(into: Hasher()) on [x |-> 1]\"")
  }

  /// A rule that makes an object of its own reads no state.
  func testRuleWithItsOwnObject() throws {
    let text = """
      final class Cell { var n = 0; func set(_ k: Int) { n = k } }
      /// @always
      func keeps(_ k: Int) -> Bool { let c = Cell(); c.set(k); return c.n == k }
      """
    let right = try check(compile(text))
    XCTAssertEqual(right.result.status, .success)
    XCTAssertTrue(right.notes.contains("state: none"), right.notes)
    let wrong = try check(compile(text.replacingOccurrences(of: "n = k", with: "n = min(k, 2)")))
    XCTAssertEqual(wrong.result.violation?.trace.last?.label, "keeps(3)")
    let shared = text.replacingOccurrences(of: "let c = Cell();", with: "let c = shared;")
    XCTAssertThrowsError(try compile("let shared = Cell()\n" + shared)) { error in
      XCTAssertTrue("\(error)".contains("changes Cell.n"), "\(error)")
    }
  }

  func testViolationNamesTheValueOfARule() throws {
    let text = """
      enum Size { case small, large }
      private(set) var n = 0
      func add() { if n < 3 { n += 1 } }
      /// @always
      func fits(_ k: Int, in size: Size) -> Bool { k + n < (size == .small ? 5 : 9) }
      """
    let result = try check(compile(text)).result
    XCTAssertEqual(result.status, .invariantViolation)
    XCTAssertEqual(result.violation?.trace.count, 3)
    XCTAssertEqual(result.violation?.message, "fits(3, in: \"small\") is false")
  }

  func testGlobalStateIsReadInEveryState() throws {
    let text = """
      var items = [1, 2]
      func drop() { if !items.isEmpty { items.removeLast() } }
      func newest() -> Int { items.count > 5 ? 0 : items[items.count - 1] }
      """
    try assertCrash(
      text, "Index out of range in newest()", fixed: ("items.count > 5", "items.isEmpty"))
    let failure = try XCTUnwrap(check(compile(text)).result.failure)
    XCTAssertEqual(failure.trace.count, 3)
    XCTAssertEqual(failure.exitCode, 14)
    try assertCrash(
      text.replacingOccurrences(of: "func newest() -> Int", with: "var newest: Int"),
      "Index out of range in newest", fixed: ("items.count > 5", "items.isEmpty"))
  }

  func testEachKindOfReaderOfATypeIsCalled() throws {
    let text = """
      struct Stack {
        private(set) var items = [1]
        init() {}
        mutating func pop() { if !items.isEmpty { items.removeLast() } }
        READER
      }
      """
    for (reader, crash) in [
      ("func top() -> Int { items.count > 5 ? 0 : items[0] }", "Stack.top()"),
      (
        "func top(_ a: Bool, by b: Bool) -> Int { items.count > 5 ? 0 : items[0] }",
        "Stack.top(FALSE, by: FALSE)"
      ),
      ("var top: Int { items.count > 5 ? 0 : items[0] }", "Stack.top"),
      ("subscript(_ a: Bool) -> Int { items.count > 5 ? 0 : items[0] }", "Stack[FALSE]"),
      (
        "static func top(_ s: Stack) -> Int { s.items.count > 5 ? 0 : s.items[0] }",
        "Stack.top(the state)"
      ),
    ] {
      let source = text.replacingOccurrences(of: "READER", with: reader)
      let guarded = source.replacingOccurrences(of: "items.count > 5", with: "items.isEmpty")
      XCTAssertEqual(
        try findCrash(source), "\"Swift traps: Index out of range in \(crash)\"", reader)
      XCTAssertNil(try findCrash(guarded), reader)
    }
  }

  func testGenericAndClassStateNeedNoRule() throws {
    try assertCrash(
      """
      struct Bag<Item> {
        private var items: [Item] = []
        init() {}
        mutating func add(_ item: Item) { if items.count < 2 { items.append(item) } }
        var newest: Item? { items.count > 5 ? nil : items[items.count - 1] }
      }
      """, "Index out of range in Bag.newest", fixed: ("items.count > 5", "items.isEmpty"))
    try assertCrash(
      """
      final class History {
        private var entries: [Int] = []
        private var index = 0
        init() {}
        func push() { entries = [1]; index = 0 }
        func undo() { if index >= 0 { index -= 1 } }
        func current() -> Int { entries.isEmpty ? 0 : entries[index] }
      }
      """, "Index out of range in History.current()", fixed: ("index >= 0", "index > 0"))
  }

  func testARuleDoesNotHideACrashInAReader() throws {
    let text = """
      struct Stack {
        private(set) var items = [1, 2]
        init() {}
        mutating func pop() { if !items.isEmpty { items.removeLast() } }
        func top() -> Int { items.count > 5 ? 0 : items[items.count - 1] }
      }
      /// @always
      func isSmall(_ stack: Stack) -> Bool { stack.items.count < 3 }
      """
    try assertCrash(
      text, "Index out of range in Stack.top()", fixed: ("items.count > 5", "items.isEmpty"))
    let (_, notes) = try check(compile(text))
    XCTAssertTrue(notes.contains("called in every state to find a crash: Stack.top()"), notes)
  }

  func testARuleAboutPlainValuesDoesNotHideACrash() throws {
    let text = """
      func pick(_ index: Int) -> Int { [1, 2, 3][index] }
      func share(_ n: Int) -> Int { n == 9 ? 0 : 4 / n }
      /// @always
      /// @range(0...2)
      func isSmall(_ index: Int) -> Bool { pick(index) < 9 }
      """
    try assertCrash(
      text, "Fatal error: Division by zero in share(0)", fixed: ("n == 9", "n == 0"))
    // The rule chose the values for this one.
    let notes = try compile(text).notes
    XCTAssertTrue(
      notes.contains("called only by the rules, with their values: pick(_:)"), "\(notes)")
  }

  func testAReaderAddsNoStates() throws {
    let text = """
      struct Meter {
        private(set) var total = 0
        init() {}
        mutating func add(_ n: Int) { if n > 0, total < 5 { total += n } }
        READER
      }
      /// @always
      func isPositive(_ meter: Meter) -> Bool { meter.total >= 0 }
      """
    let (without, _) = try check(compile(text.replacingOccurrences(of: "READER", with: "")))
    let (with, _) = try check(
      compile(
        text.replacingOccurrences(
          of: "READER", with: "func ahead(_ a: Int, _ s: String) -> Int { total + a + s.count }")))
    XCTAssertEqual(with.status, .success)
    XCTAssertEqual(with.generatedStates, without.generatedStates)
    XCTAssertEqual(with.distinctStates, without.distinctStates)
  }

  func testAPreconditionIsAPromiseOfTheCaller() throws {
    let text = """
      func half(_ n: Int) -> Int { precondition(n > 0); return 10 / n }
      """
    let (result, notes) = try check(compile(text))
    XCTAssertEqual(result.status, .success)
    XCTAssertTrue(notes.contains("not called when a precondition forbids it: half(_:)"), notes)
    // The caller breaks its promise here.
    XCTAssertEqual(
      try findCrash(text + "\nfunc twice(_ n: Int) -> Int { half(n) &* 2 }"),
      "\"Swift traps: Precondition failed in twice(-3)\"")
  }

  func testAPreconditionThatForbidsEveryValueIsReported() throws {
    let model = try compile("func half(_ n: Int) -> Int { precondition(n > 100); return 10 / n }")
    var printed: [String] = []
    var options = CheckOptions(source: .text(model.module), config: .text(model.config))
    options.allowsWideIntegers = true
    options.programView = model.view
    options.loadModule = { $0 == silLibraryModuleName ? silLibraryModule : nil }
    options.onPrint = { printed.append($0) }
    XCTAssertEqual(try parallelCheck(options).status, .success)
    XCTAssertTrue(
      printed.contains { $0.contains("NOT COVERED by this result: half(_:)") }, "\(printed)")
  }

  func testAThrownErrorIsNotACrash() throws {
    let (result, notes) = try check(
      compile(
        """
        enum ParseError: Error { case empty }
        func parse(_ text: String) throws -> Int {
          if text.isEmpty { throw ParseError.empty }
          return 10 / text.count
        }
        """))
    XCTAssertEqual(result.status, .success)
    XCTAssertTrue(
      notes.contains("an error that these throw does not fail the check: parse(_:)"), notes)
  }

  func testAReaderThatCanNotBeFollowedIsNamed() throws {
    let text = """
      import Foundation
      struct Label {
        private(set) var size = 0
        init() {}
        mutating func grow() { if size < 2 { size += 1 } }
        func text() -> String { size == 1 ? "a b".capitalized : "a" }
        func share() -> Int { size > 5 ? 0 : 4 / size }
      }
      /// @always
      func isSmall(_ label: Label) -> Bool { label.size < 3 }
      """
    XCTAssertEqual(
      try findCrash(text), "\"Swift traps: Fatal error: Division by zero in Label.share()\"")
    let fixed = text.replacingOccurrences(of: "size > 5", with: "size == 0")
    let (result, notes) = try check(compile(fixed))
    XCTAssertEqual(result.status, .success)
    XCTAssertTrue(
      notes.contains("NOT COVERED by this result: a crash in Label.text: the library function"),
      notes)
    XCTAssertFalse(notes.contains("crash in Label.share"), notes)
  }

  func testARecursionWithoutAnEndDoesNotHideOtherCrashes() throws {
    let endless = "func down(_ n: Int) -> Int { n == 0 ? 0 : down(n - 1) &+ 1 }\n"
    let share = "func share(_ n: Int) -> Int { n == 9 ? 0 : 4 / n }"
    XCTAssertEqual(
      try findCrash(endless + share),
      "\"Swift traps: Fatal error: Division by zero in share(0)\"")
    let (result, notes) = try check(
      compile(endless + share.replacingOccurrences(of: "== 9", with: "== 0")))
    XCTAssertEqual(result.status, .success)
    XCTAssertTrue(
      notes.contains("NOT COVERED by this result: a crash in down: its calls nest too deeply"),
      notes)
    let rule = "\n/// @always\nfunc isSame(_ n: Int) -> Bool { n == n }"
    XCTAssertTrue(
      try compile(endless + rule).notes.contains { $0.hasPrefix("tried: isSame with n: -3...3") })
  }

  func testReadersTakeObjectsAndClosures() throws {
    try assertCrash(
      """
      func apply(_ change: (Int) -> Int, to n: Int) -> Int {
        let made = change(n)
        return made == 9 ? 0 : 10 / made
      }
      """, "Fatal error: Division by zero in apply([constant |-> 0], to: -3)",
      fixed: ("made == 9", "made == 0"))
    try assertCrash(
      """
      final class Cart {
        let prices: [Int]
        init(_ prices: [Int]) { self.prices = prices }
      }
      func first(_ cart: Cart) -> Int { cart.prices.count > 9 ? 0 : cart.prices[0] }
      """, "Index out of range in first(the state)",
      fixed: ("cart.prices.count > 9", "cart.prices.isEmpty"))
  }

  func testACrashInAnAsyncCallIsNamed() throws {
    let text = """
      actor Store {
        private var items = [1]
        init() {}
        func clear() { items = [] }
        func first(_ isLate: Bool) async -> Int {
          if isLate { await Task.yield() }
          return items.count > 9 ? 0 : items[0]
        }
      }
      """
    let crash = try XCTUnwrap(findCrash(text))
    XCTAssertEqual(crash, "\"Swift traps: Index out of range in Store.first(FALSE)\"")
    let late = text.replacingOccurrences(
      of: "return items", with: "if !isLate { return 0 }; return items")
    try assertCrash(
      late, "Index out of range in Store.first(_:) after an await",
      fixed: ("items.count > 9", "items.isEmpty"))
    try assertCrash(
      """
      actor Counter {
        private var count = 0
        init() {}
        func up() async { if count < 3 { count += 1 } }
        func share() -> Int { count == 9 ? 0 : 4 / count }
      }
      """, "Fatal error: Division by zero in Counter.share()",
      fixed: ("count == 9", "count == 0"))
  }

  func testACrashInATaskIsNamed() throws {
    try assertCrash(
      """
      @MainActor var count = 0
      @MainActor func start() { Task { @MainActor in count = [1, 0, 1][count == 9 ? 0 : count + 1] } }
      @MainActor func up() { if count < 2 { count += 1 } }
      """, "Index out of range in a task that the program started",
      fixed: ("count == 9", "count == 2"))
  }

  func testEachSubjectIsCheckedOnItsOwn() throws {
    let models = try compileAll(
      """
      var count = 0
      func step() { if count < 2 { count += 1 } }
      struct Stack {
        private(set) var items = [1]
        init() {}
        mutating func pop() { if !items.isEmpty { items.removeLast() } }
      }
      private struct Hidden { var n = 0; mutating func add() { n += 1 } }
      func add(_ a: Int, _ b: Int) -> Int { a + b }
      """)
    XCTAssertEqual(
      models.map(\.subject), [.globals, .type("Stack"), .functions])
  }

  func testSeveralFilesWithoutARuleAreCheckedTogether() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID())")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer {
      do { try FileManager.default.removeItem(at: directory) } catch { XCTFail("\(error)") }
    }
    let stack = """
      struct Stack {
        private(set) var items = [1]
        init() {}
        mutating func pop() { if !items.isEmpty { items.removeLast() } }
      }
      """
    let top = "extension Stack { func top() -> Int { items.isEmpty ? 0 : items[0] } }"
    let share = "func share(_ n: Int) -> Int { n == 9 ? 0 : 4 / n }"
    let files = try [("Stack", stack), ("Top", top), ("Share", share)].map { name, text in
      let file = directory.appendingPathComponent("\(name).swift")
      try text.write(to: file, atomically: true, encoding: .utf8)
      return file.path
    }
    let safe = TLA.check(try TLA.compile(files: Array(files.prefix(2))))
    XCTAssertEqual(safe.status, .success)
    let result = TLA.check(try TLA.compile(files: files))
    XCTAssertEqual(result.status, .assumptionViolation)
    XCTAssertTrue(result.violation?.message?.contains("in share(0)") == true, "\(result)")
  }

  func testATagLimitsTheValuesWithoutARule() throws {
    let share = "func share(_ n: Int) -> Int { 4 / n }"
    XCTAssertEqual(
      try findCrash(share), "\"Swift traps: Fatal error: Division by zero in share(0)\"")
    XCTAssertNil(try findCrash("/// @range(1...3)\n" + share))
    XCTAssertThrowsError(try compile("/// @range(1...3)\nprivate " + share + "\nfunc one() {}"))
  }

  /// Each of these crashes when Swift runs it, and no call of a function reaches it.
  func testCodeThatIsNotCalledIsNamed() throws {
    let bag = """
      struct Bag<T> {
        var xs: [T] = []
        init() {}
        mutating func add(_ x: T) { if xs.isEmpty { xs.append(x) } }
      }

      """
    for (code, part) in [
      (
        "struct P { var x = 1; var y: Int { get { x } set { x = [1][newValue] } } }",
        "when code outside sets P.y"
      ),
      (
        "struct P { init() {}; var x = 1 { didSet { fatalError() } } }",
        "when code outside sets P.x"
      ),
      (
        "struct P { init() {}; subscript(i: Int) -> Int { get { i } set { fatalError() } } }",
        "when code outside sets P.subscript"
      ),
      ("var g = 1 { didSet { fatalError() } }", "when code outside sets g"),
      ("let run: (Int) -> Int = { [1][$0] }", "in the closure that run holds"),
      (
        "enum K { static let run: (Int) -> Int = { [1][$0] } }",
        "in the closure that static K.run holds"
      ),
      (
        "struct P { init() {}; let run: (Int) -> Int = { [1][$0] } }",
        "in the closure that P.run holds"
      ),
      ("let table: Int = [1][3]", "in the first value of table"),
      (
        bag + "func first(_ b: Bag<String>) -> String { b.xs[0] }",
        "in first(_:), which takes a Bag<String>"
      ),
      (
        bag + "func first<T>(_ b: Bag<T>) -> T { b.xs[0] }", "in first<A>(_:), which takes a Bag<T>"
      ),
      (
        "struct P<A> { let xs: [A]; init(_ xs: [A]) { self.xs = xs }; func one() -> A { xs[0] } }",
        "in a function that changes nothing: P.one() is generic"
      ),
      (
        "func change(_ xs: inout [Int]) { xs[3] = 1 }",
        "in a function that changes nothing: change(_:) takes an inout parameter"
      ),
      (
        "func later(_ n: Int) async -> Int { 4 / n }",
        "in a function that changes nothing: later(_:) is async"
      ),
    ] {
      let notes = try compileAll(code + "\nfunc fine(_ n: Int) -> Int { n / 7 }").flatMap(\.notes)
      XCTAssertTrue(
        notes.contains("NOT COVERED by this result: a crash \(part)"), "\(code)\n\(notes)")
    }
  }

  func testADefaultArgumentIsEvaluated() throws {
    let text = "func pick(_ n: Int = [1][3]) -> Int { n / 7 }"
    XCTAssertEqual(
      try findCrash(text), "\"Swift traps: Index out of range in default argument 0 of pick(_:)\"")
    XCTAssertNil(try findCrash(text.replacingOccurrences(of: "[3]", with: "[0]")))
    // The compiler drops this one, because only code outside uses it.
    XCTAssertEqual(
      try findCrash("public " + text),
      "\"Swift traps: Index out of range in default argument 0 of pick(_:)\"")
    XCTAssertNil(try findCrash("public " + text.replacingOccurrences(of: "[3]", with: "[0]")))
  }

  func testAFileWhoseFunctionsAreAllLeftOutIsRefused() {
    for text in [
      "func later(_ n: Int) async -> Int { 4 / n }",
      "struct Hidden { private init() {}; func bad() -> Int { [1][3] } }",
    ] {
      XCTAssertThrowsError(try compile(text)) {
        XCTAssertTrue("\($0)".contains("no function can be called"), "\($0)")
      }
    }
  }

  /// How often the notes of all checks list each function, as called or as left out.
  private func countMentions(_ names: [String], _ models: [SilModel]) -> [String: Int] {
    let lines = models.flatMap { $0.fileNotes + $0.notes }.filter { note in
      ["actions:", "called ", "not called", "NOT COVERED"].contains(where: note.hasPrefix)
        && !note.contains("other values of") && !note.contains("a precondition forbids")
    }
    return Dictionary(
      uniqueKeysWithValues: names.map { name in
        (name, lines.reduce(0) { $0 + $1.components(separatedBy: name).count - 1 })
      })
  }

  private let severalStates = """
    struct Stack {
      private(set) var items = [1]
      init() {}
      mutating func pop() { if !items.isEmpty { items.removeLast() } }
      func top() -> Int { items.isEmpty ? 0 : items[0] }
    }
    /// @always
    func isSmall(_ stack: Stack) -> Bool { stack.items.count < 2 }
    var count = 0
    func step() { if count < 2 { count += 1 } }
    var next: Int { count + 1 }
    /// @always
    func isLow() -> Bool { count < 3 }
    func half(_ n: Int) -> Int { n / 2 }
    /// @always
    func isLess(_ n: Int) -> Bool { n < 1 || half(n) < n }
    func alone(_ n: Int) -> Int { 4 / (n * n + 1) }
    struct Point {
      let x: Int
      func inverse() -> Int { 4 / (x * x + 1) }
    }

    """

  func testEachFunctionOfAFileWithSeveralStatesIsListedOnce() throws {
    let names = [
      "Stack.pop()", "Stack.top()", "step()", "next", "half(_:)", "alone(_:)", "Point.inverse()",
    ]
    func check(_ text: String, line: UInt = #line) throws {
      let models = try compileAll(text)
      for (name, count) in countMentions(names, models) {
        XCTAssertEqual(count, 1, "\(name)\n\(models.map { $0.fileNotes + $0.notes })", line: line)
      }
      for model in models {
        XCTAssertEqual(try self.check(model).result.status, .success, line: line)
      }
    }
    try check(severalStates)
    // Without rules about one of the states, its functions still have to be listed.
    for rule in ["isSmall(_ stack", "isLow()", "isLess(_ n"] {
      let start = "/// @always\nfunc \(rule)"
      XCTAssertTrue(severalStates.contains(start))
      let text = severalStates.replacingOccurrences(of: start, with: "private func \(rule)")
      let models = try compileAll(text)
      for (name, count) in countMentions(names.filter { !$0.hasPrefix("Stack") }, models) {
        XCTAssertEqual(count, 1, "\(rule) \(name)\n\(models.map { $0.fileNotes + $0.notes })")
      }
      let stack =
        rule.hasPrefix("isSmall") ? ["the functions of Stack"] : ["Stack.pop()", "Stack.top()"]
      for (name, count) in countMentions(stack, models) {
        XCTAssertEqual(count, 1, "\(rule) \(name)\n\(models.map { $0.fileNotes + $0.notes })")
      }
    }
  }

  func testACrashThatNoRuleReachesIsFoundBesideSeveralRules() throws {
    for (safe, broken, crash) in [
      ("4 / (n * n + 1)", "4 / n", "alone(0)"),
      ("4 / (x * x + 1)", "4 / x", "Point.inverse() on [x |-> 0]"),
      ("items.isEmpty ? 0 : items[0]", "items[0]", "Stack.top()"),
      ("{ count + 1 }", "{ 4 / count }", "next"),
    ] {
      let text = severalStates.replacingOccurrences(of: safe, with: broken)
      XCTAssertNotEqual(text, severalStates)
      let found = try findCrash(text)
      XCTAssertTrue(found?.hasSuffix(" in \(crash)\"") == true, found ?? "none")
    }
  }

  private let overlap = """
    struct Pair {
      var left = 1
      mutating func add(_ change: () -> Void) { change(); left = 2 }
    }
    var pair = Pair()
    func clash() { pair.add { pair.left += 1 } }

    """

  func testAFunctionWithOverlappingAccessesIsNamed() throws {
    let models = try compileAll(
      overlap + "func share(_ n: Int) -> Int { n == 0 ? 0 : 4 / n }")
    let notes = models.flatMap(\.notes)
    XCTAssertTrue(
      notes.contains { $0.contains("NOT COVERED") && $0.contains("clash()") }, "\(notes)")
    XCTAssertFalse(notes.contains { $0.hasPrefix("actions:") && $0.contains("clash") })
  }

  func testAFileWithOnlyOverlappingAccessesIsRefused() {
    let text = overlap.replacingOccurrences(of: "  mutating", with: "  fileprivate mutating")
      .replacingOccurrences(of: "struct Pair", with: "private struct Pair")
      .replacingOccurrences(of: "var pair", with: "private var pair")
    XCTAssertThrowsError(try compile(text)) {
      XCTAssertTrue("\($0)".contains("no crash to look for"), "\($0)")
      XCTAssertTrue("\($0)".contains("clash()"), "\($0)")
    }
  }

  func testAViewModelIsCheckedWithoutARule() throws {
    for (header, mark, base) in [
      ("import Observation\n@Observable", "", ""),
      ("import Combine\n", "@Published ", ": ObservableObject"),
    ] {
      let text = """
        \(header) final class Cart\(base) {
          \(mark)private(set) var prices = [3]
          \(mark)var note = ""
          init() {}
          func remove() { if !prices.isEmpty { prices.removeLast() } }
          var first: Int { prices.count > 9 ? 0 : prices[0] }
        }
        """
      #if os(Linux)
        if !base.isEmpty { continue }
      #endif
      try assertCrash(
        text, "Index out of range in Cart.first", fixed: ("prices.count > 9", "prices.isEmpty"))
      let notes = try compileAll(text).flatMap(\.notes)
      XCTAssertTrue(notes.contains { $0.contains("Cart.remove()") }, "\(notes)")
      for made in ["access", "withMutation", "_prices", "$prices", "objectWillChange"] {
        XCTAssertFalse(
          notes.contains { $0.hasPrefix("called") && $0.contains(made) }, "\(made) \(notes)")
      }
    }
  }

  func testASettablePropertyAndASharedObjectAreNamedOnce() throws {
    let notes = try compileAll(
      """
      import Observation
      @Observable final class Feed {
        static let shared = Feed()
        private(set) var posts = 0
        var selected: Int?
        init() {}
        func add() { if posts < 2 { posts += 1 } }
      }
      """
    ).flatMap(\.notes)
    XCTAssertEqual(notes.filter { $0.contains("selected") }.count, 1, "\(notes)")
    XCTAssertFalse(notes.contains { $0.contains("first value of") }, "\(notes)")
  }

  func testArgumentsReadLikeTheProgram() throws {
    XCTAssertEqual(
      try findCrash(
        """
        struct Item { var id = 1; var tag: String? = nil }
        /// @symmetric
        enum Size { case big, small }
        func pick(_ item: Item, _ size: Size?) -> Int {
          item.tag == nil && size != nil ? [1][3] : 0
        }
        """),
      #""Swift traps: Index out of range in pick([id |-> -3, tag |-> nil], "big")""#)
  }

  func testALoopInvariantIsTestedInAFunctionThatOnlyReads() throws {
    let plain = """
      func sum(_ count: Int) -> Int {
        var made = 0
        var i = 0
        while i < count { made += i; i += 1 }
        return made
      }
      /// @loopInvariant sum
      func isEarly(i: Int) -> Bool { i < 3 }
      """
    let stack = """
      struct Stack {
        private(set) var size = 2
        init() {}
        mutating func grow() { if size < 3 { size += 1 } }
        func sum() -> Int {
          var made = 0
          var i = 0
          while i < size { made += i; i += 1 }
          return made
        }
      }
      /// @loopInvariant sum
      func isEarly(i: Int) -> Bool { i < 3 }

      """
    let rule = "/// @always\nfunc isSmall(_ stack: Stack) -> Bool { stack.size < 4 }"
    let other = "\nvar count = 0\nfunc step() { if count < 2 { count += 1 } }"
    let message = "\"the @loopInvariant isEarly(i:) is false at the start of a turn of "
    for (text, place) in [
      (plain, "sum(_:) in sum(3)"), (stack, "Stack.sum() in Stack.sum()"),
      (stack + rule, "Stack.sum() in Stack.sum()"), (plain + other, "sum(_:) in sum(3)"),
    ] {
      XCTAssertEqual(try findCrash(text), message + place + "\"", text)
      let held = text.replacingOccurrences(of: "{ i < 3 }", with: "{ i < 4 }")
      XCTAssertNil(try findCrash(held), text)
      let notes = try compileAll(held).flatMap { $0.fileNotes + $0.notes }
      XCTAssertFalse(notes.contains { $0.contains("no call reaches its loop") }, "\(notes)")
      XCTAssertFalse(notes.contains { $0.hasPrefix("called") && $0.contains("isEarly") })
    }
  }

  func testAFamilyOfClassesIsCheckedOnce() throws {
    let text = """
      class Shape {
        private(set) var sides = 0
        init() {}
        func add() { if sides < 3 { sides += 1 } }
        var share: Int { sides == 0 ? 0 : 4 / sides }
      }
      final class Square: Shape {
        private var items = [1]
        override var share: Int { 4 }
        var first: Int { items[0] }
        func clear() { if items.count > 9 { items = [] } }
      }
      """
    let models = try compileAll(text)
    XCTAssertEqual(models.map(\.subject), [.type("Shape")])
    // `first` must not run on an object that has no items.
    XCTAssertEqual(try check(models[0]).result.status, .success)
    try assertCrash(
      text.replacingOccurrences(of: "items.count > 9", with: "sides == 2"),
      "Index out of range in Square.first", fixed: ("items[0]", "items.first ?? 0"))
    XCTAssertEqual(
      try findCrash(text.replacingOccurrences(of: "sides == 0 ? 0 : 4", with: "4")),
      "\"Swift traps: Fatal error: Division by zero in Shape.share\"")
    let rule = "\n/// @always\nfunc isSmall(_ square: Square) -> Bool { square.sides < 4 }"
    let notes = try compileAll(text + rule).flatMap(\.fileNotes)
    XCTAssertEqual(
      notes,
      [
        "not called, because no rule is about what they use: the functions of Shape on an object that isn't a Square"
      ])
  }

  func testATypeThatHoldsItselfIsTried() throws {
    try assertCrash(
      """
      indirect enum Tree {
        case leaf
        case node(Tree)
        func depth() -> Int {
          switch self {
          case .leaf: return 0
          case .node(let inner): return inner.depth() == 9 ? 0 : [1][inner.depth() + 1]
          }
        }
      }
      """, "Index out of range in Tree.depth() on [node |-> \"leaf\"]",
      fixed: ("== 9", ">= 0"))
  }

  func testAFileWithNothingToCallIsRefused() {
    XCTAssertThrowsError(try compile("private func add(_ a: Int) -> Int { a + 1 }")) {
      XCTAssertTrue("\($0)".contains("no rule to check"), "\($0)")
    }
  }
}
