import Foundation
import XCTest

@testable import TLA

/// Errors that `-strictThrows` and `/// @neverThrows` forbid.
final class SilThrowTests: XCTestCase {
  private let error = "enum Failure: Error { case low, high(Int) }\n"

  private func withFile<Result>(_ text: String, _ body: (String) throws -> Result) throws -> Result
  {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).swift")
    try text.write(to: file, atomically: true, encoding: .utf8)
    defer { do { try FileManager.default.removeItem(at: file) } catch { XCTFail("\(error)") } }
    return try body(file.path)
  }

  /// What fails the check, in words, or nil when it passes.
  private func findFailure(_ text: String, isStrict: Bool) throws -> String? {
    let models = try withFile(error + text) {
      try compileSilGroups([$0], calls: nil, isStrictAboutThrows: isStrict)
    }
    for one in models {
      var options = CheckOptions(source: .text(one.module), config: .text(one.config))
      options.allowsWideIntegers = true
      options.programView = one.view
      options.loadModule = { $0 == silLibraryModuleName ? silLibraryModule : nil }
      let result = try checkSilSearch(options, model: one, check: parallelCheck, bounded: { _ in })
      if let message = result.crashMessage ?? result.violation?.message ?? result.violation?.name {
        return message.split(separator: "\n").last.map {
          $0.trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        }
      }
    }
    return nil
  }

  /// `text` holds TAG where the tag goes. It throws only with a strict check or with the tag.
  private func assertThrows(_ text: String, _ expected: String, line: UInt = #line) throws {
    let plain = text.replacingOccurrences(of: "TAG", with: "")
    let tagged = text.replacingOccurrences(of: "TAG", with: "/// @neverThrows")
    XCTAssertNil(try findFailure(plain, isStrict: false), line: line)
    XCTAssertEqual(
      try findFailure(plain, isStrict: true), "Swift throws \(expected)", line: line)
    if tagged != plain {
      XCTAssertEqual(
        try findFailure(tagged, isStrict: false), "Swift throws \(expected)", line: line)
    }
  }

  private let account = """
    struct Account {
      private(set) var balance = 1
      init() {}
      mutating func take() { if balance > 0 { balance -= 1 } }
      MEMBER
    }
    """

  func testAFunctionWithoutState() throws {
    try assertThrows(
      """
      TAG
      func parse(_ n: Int) throws -> Int { if n == 2 { throw Failure.high(n) }; return n }
      """, "Failure.high in parse(2)")
  }

  func testAGenericFunction() throws {
    try assertThrows(
      """
      TAG
      func first<T>(_ all: [T]) throws -> T {
        if all.isEmpty { throw Failure.low }
        return all[0]
      }
      """, "Failure.low in first(<<>>)")
  }

  func testTypedThrows() throws {
    try assertThrows(
      """
      TAG
      func parse(_ n: Int) throws(Failure) -> Int { if n == 2 { throw .low }; return n }
      """, "Failure.low in parse(2)")
  }

  func testAReaderThatCanNotCrash() throws {
    let text = account.replacingOccurrences(
      of: "MEMBER",
      with:
        "TAG\n  func check() throws -> Bool { if balance == 0 { throw Failure.low }; return true }")
    try assertThrows(text, "Failure.low in Account.check()")
  }

  func testAGetterAndASubscript() throws {
    for (member, call) in [
      (
        "var left: Int { get throws { if balance == 0 { throw Failure.low }; return 1 } }",
        "Account.left"
      ),
      (
        "subscript(a: Bool) -> Int { get throws { if balance == 0 { throw Failure.low }; return 1 } }",
        "Account[FALSE]"
      ),
    ] {
      try assertThrows(
        account.replacingOccurrences(of: "MEMBER", with: member), "Failure.low in \(call)")
    }
  }

  func testAnActionAndAFunctionOfGlobalVariables() throws {
    try assertThrows(
      account.replacingOccurrences(
        of: "MEMBER",
        with:
          "TAG\n  mutating func pay() throws { if balance == 0 { throw Failure.low }; balance = 0 }"
      ),
      "Failure.low in Account.pay()")
    try assertThrows(
      """
      var count = 0
      TAG
      func step() throws { if count == 2 { throw Failure.low }; count += 1 }
      """, "Failure.low in step()")
  }

  func testAnInitOfTheState() throws {
    try assertThrows(
      """
      struct Tank {
        private(set) var level: Int
        TAG
        init(level: Int) throws { if level == 2 { throw Failure.low }; self.level = level }
        mutating func drain() { level = 0 }
      }
      """, "Failure.low in Tank.init(level: 2)")
  }

  func testAContractDoesNotAllowTheError() throws {
    try assertThrows(
      """
      TAG
      func half(_ n: Int) throws -> Int { if n == 2 { throw Failure.low }; return n / 2 }
      /// @contract half
      func halves(_ n: Int, _ result: Result<Int, Error>) -> Bool {
        switch result {
        case .success(let made): return made == n / 2
        case .failure: return n == 2
        }
      }
      """, "Failure.low in half(2)")
  }

  func testTheTagHoldsOutsideTheValuesOfARule() throws {
    let text = """
      TAG
      func half(_ n: Int) throws -> Int { if n == 2 { throw Failure.low }; return n / 2 }
      /// @always
      /// @range(0...1)
      func isSmall(_ n: Int) -> Bool { ((try? half(n)) ?? 9) < 2 }
      """
    XCTAssertEqual(
      try findFailure(
        text.replacingOccurrences(of: "TAG", with: "/// @neverThrows"), isStrict: false),
      "Swift throws Failure.low in half(2)")
    let notes = try withFile(error + text.replacingOccurrences(of: "TAG", with: "")) {
      try compileSil([$0], calls: nil, isStrictAboutThrows: true).notes
    }
    XCTAssertTrue(
      notes.contains("called only by the rules, with their values: half(_:)"), "\(notes)")
  }

  func testAFileWithRulesAboutSeveralStates() throws {
    let states = """
      struct Stack {
        private(set) var items = [1]
        init() {}
        mutating func pop() { if !items.isEmpty { items.removeLast() } }
        TOP
        func top() throws -> Int { if items.isEmpty { throw Failure.low }; return items[0] }
      }
      /// @always
      func isSmall(_ stack: Stack) -> Bool { stack.items.count < 2 }
      var count = 0
      STEP
      func step() throws { if count == 2 { throw Failure.high(2) }; count += 1 }
      /// @always
      func isLow() -> Bool { count < 3 }
      struct Point {
        let x: Int
        PLAIN
        func inverse() throws -> Int { if x == 2 { throw Failure.low }; return x }
      }
      /// @always
      func isLess(_ n: Int) -> Bool { n - 1 < n }
      """
    func tag(_ mark: String) -> String {
      ["TOP", "STEP", "PLAIN"].reduce(states) {
        $0.replacingOccurrences(of: $1, with: $1 == mark ? "/// @neverThrows" : "")
      }
    }
    XCTAssertNil(try findFailure(tag(""), isStrict: false))
    for (mark, expected) in [
      ("TOP", "Failure.low in Stack.top()"), ("STEP", "Failure.high in step()"),
      ("PLAIN", "Failure.low in Point.inverse() on [x |-> 2]"),
    ] {
      XCTAssertEqual(try findFailure(tag(mark), isStrict: false), "Swift throws \(expected)")
    }
    XCTAssertEqual(
      try findFailure(tag(""), isStrict: true), "Swift throws Failure.low in Stack.top()")
  }

  func testATagOnAFunctionWithOverlappingAccessesIsRefused() {
    let text = """
      struct Pair {
        var left = 1
        mutating func add(_ change: () throws -> Void) rethrows { try change(); left = 2 }
      }
      var pair = Pair()
      /// @neverThrows
      func clash() throws { try pair.add { pair.left += 1; throw Failure.low } }
      func reset() { pair.left = 1 }
      """
    XCTAssertThrowsError(try findFailure(text, isStrict: false)) {
      XCTAssertTrue("\($0)".contains("@neverThrows on clash is not checked"), "\($0)")
    }
  }

  func testAnOverrideKeepsThePromise() throws {
    try assertThrows(
      """
      class Shape {
        private(set) var sides = 0
        init() {}
        func add() { if sides < 2 { sides += 1 } }
        TAG
        func area() throws -> Int { 1 }
      }
      final class Square: Shape {
        override func area() throws -> Int { if sides == 2 { throw Failure.low }; return 2 }
      }
      """, "Failure.low in Square.area()")
  }

  func testAViewModel() throws {
    try assertThrows(
      """
      import Observation
      @Observable final class Cart {
        private(set) var prices = [3]
        init() {}
        TAG
        func remove() throws {
          if prices.isEmpty { throw Failure.low }
          prices.removeLast()
        }
      }
      """, "Failure.low in Cart.remove()")
  }

  func testARecordedCallThatThrowsIsNotAllowed() throws {
    let text = """
      TAG
      func half(_ n: Int) throws -> Int { if n == 2 { throw Failure.low }; return n / 2 }
      /// @contract half
      func halves(_ n: Int, _ result: Result<Int, Error>) -> Bool {
        switch result {
        case .success(let made): return made == n / 2
        case .failure: return n == 2
        }
      }
      """
    let trace =
      #"{}"# + "\n" + #"{"action": "half", "args": [2], "throws": "low", "state": {}}"#
    for (mark, isAllowed) in [("", true), ("/// @neverThrows", false)] {
      let steps = try parseObservedTrace(trace, "trace")
      let model = try withFile(error + text.replacingOccurrences(of: "TAG", with: mark)) {
        try compileSil([$0], calls: nil, trace: steps)
      }
      var options = CheckOptions(source: .text(model.module), config: .text(model.config))
      options.allowsWideIntegers = true
      options.programView = model.view
      options.loadModule = { $0 == silLibraryModuleName ? silLibraryModule : nil }
      let verdict = try validateTrace(options, steps).verdict
      if case .contracts = verdict {
        XCTAssertTrue(isAllowed)
      } else {
        XCTAssertFalse(isAllowed, "\(verdict)")
      }
    }
  }

  func testAnAsyncCallThatThrowsAfterAnAwait() throws {
    try assertThrows(
      """
      actor Store {
        private var isOpen = true
        init() {}
        func close() { isOpen = false }
        TAG
        func load() async throws -> Int {
          await Task.yield()
          if !isOpen { throw Failure.low }
          return 1
        }
      }
      """, "Failure.low in Store.load() after an await")
  }

  func testAnErrorThatIsHandledIsNotThrown() throws {
    let text = """
      private func parse(_ n: Int) throws -> Int { if n == 2 { throw Failure.low }; return n }
      func safe(_ n: Int) -> Int { (try? parse(n)) ?? 0 }
      TAG
      func sure(_ n: Int) throws -> Int { do { return try parse(n) } catch { return 0 } }
      """
    XCTAssertNil(try findFailure(text.replacingOccurrences(of: "TAG", with: ""), isStrict: true))
    XCTAssertNil(
      try findFailure(
        text.replacingOccurrences(of: "TAG", with: "/// @neverThrows"), isStrict: false))
    XCTAssertEqual(
      try findFailure(
        text.replacingOccurrences(of: "TAG", with: "")
          .replacingOccurrences(of: "(try? parse(n)) ?? 0", with: "try" + "! parse(n)"),
        isStrict: false),
      "Swift traps: Fatal error: 'try\u{21}' expression unexpectedly raised an error in safe(2)")
  }

  func testOnlyTheClosureOfARethrowingFunctionThrows() throws {
    let text = "func twice(_ change: (Int) throws -> Int) rethrows -> Int { try change(1) &+ 1 }"
    XCTAssertNil(try findFailure(text, isStrict: true))
    let notes = try withFile(text) {
      try compileSil([$0], calls: nil, isStrictAboutThrows: true).notes
    }
    XCTAssertTrue(
      notes.contains { $0.hasPrefix("these throw only when the closure") && $0.contains("twice") },
      "\(notes)")
    XCTAssertThrowsError(try findFailure("/// @neverThrows\n" + text, isStrict: false)) {
      XCTAssertTrue("\($0)".contains("rethrows"), "\($0)")
    }
  }

  func testATagThatIsNotCheckedIsRefused() {
    let always = "\n/// @always\nfunc ok(_ a: Account) -> Bool { a.balance < 9 }"
    let state = account.replacingOccurrences(of: "MEMBER", with: "")
    for (text, reason) in [
      (
        "/// @neverThrows\nfunc one(_ n: Int) throws {}\nfunc one(_ s: String) throws {}",
        "must name one function"
      ),
      ("/// @neverThrows\nfunc one(_ n: Int) -> Int { n }", "needs a function that can throw"),
      (
        "/// @neverThrows\nprivate func one() throws {}\nfunc two(_ n: Int) -> Int { n + 1 }",
        "needs a function that can throw"
      ),
      (
        "/// @neverThrows\nfunc one(_ n: Int) throws -> Int { n }\n" + state + always,
        "@neverThrows on one is not checked"
      ),
      (
        "/// @neverThrows\nfunc one(_ n: Int) async throws -> Int { n }\nfunc two(_ n: Int) -> Int { n + 1 }",
        "@neverThrows on one is not checked"
      ),
    ] {
      XCTAssertThrowsError(try findFailure(text, isStrict: false), text) {
        XCTAssertTrue("\($0)".contains(reason), "\($0)")
      }
    }
  }

  func testATaggedFunctionThatCanNotBeFollowedFailsTheCheck() throws {
    let failure = try findFailure(
      """
      import Foundation
      /// @neverThrows
      func name(_ n: Int) throws -> String { n == 2 ? "a b".capitalized : "a" }
      """, isStrict: false)
    XCTAssertTrue(failure?.contains("capitalized") == true, failure ?? "none")
  }

  func testAProofSaysThatItDoesNotCoverTheTag() throws {
    let text = """
      /// @neverThrows
      func half(_ n: Int) throws -> Int { n / 2 }
      /// @always
      func same(_ n: Int) -> Bool { n == n }
      """
    let notes = try withFile(error + text) { try makeSilProof([$0], name: "Program").notes }
    XCTAssertTrue(notes.contains("NOT COVERED by this result: @neverThrows on half"), "\(notes)")
  }

  func testATaskWhoseErrorNothingReadsIsNamed() throws {
    let text = """
      var done = 0
      func start() { Task { if done == 1 { throw Failure.low }; done = 1 } }
      """
    let note =
      "NOT COVERED by this result: an error that a task throws, when nothing reads its value"
    let strict = try withFile(error + text) {
      try compileSil([$0], calls: nil, isStrictAboutThrows: true).notes
    }
    XCTAssertTrue(strict.contains(note), "\(strict)")
  }
}
