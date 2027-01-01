import Foundation
import XCTest

@testable import TLA

/// Every kind of declaration that can break the state must be called, named or refused.
final class SilWriterTests: XCTestCase {
  private enum Outcome: String {
    /// The check calls it and finds what it breaks.
    case found
    /// A NOT COVERED line names it.
    case named
    /// The check stops and names it.
    case refused
    /// The check passes and says nothing.
    case silent
  }

  private struct Writer {
    let kind: String
    let source: String
    /// What a line about it must hold.
    let name: String
    let outcome: Outcome

    init(_ kind: String, _ outcome: Outcome, _ name: String, _ source: String) {
      (self.kind, self.outcome, self.name, self.source) = (kind, outcome, name, source)
    }
  }

  private func fileNotes(_ source: String) throws -> [String] {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).swift")
    try source.write(to: file, atomically: true, encoding: .utf8)
    defer { do { try FileManager.default.removeItem(at: file) } catch { XCTFail("\(error)") } }
    return try compileSil([file.path], calls: 2).fileNotes
  }

  private func silNotes(_ source: String) throws -> [String] {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).swift")
    try source.write(to: file, atomically: true, encoding: .utf8)
    defer { do { try FileManager.default.removeItem(at: file) } catch { XCTFail("\(error)") } }
    return try compileSil([file.path], calls: 2).notes
  }

  private func check(_ source: String, for name: String) throws -> Outcome {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).swift")
    try source.write(to: file, atomically: true, encoding: .utf8)
    defer { do { try FileManager.default.removeItem(at: file) } catch { XCTFail("\(error)") } }
    let model: SilModel
    do { model = try compileSil([file.path], calls: 2) } catch let error as SilError {
      if !error.description.contains(name) { XCTFail("\(name): \(error)") }
      return .refused
    }
    var options = CheckOptions(source: .text(model.module), config: .text(model.config))
    options.allowsWideIntegers = true
    options.loadModule = { model.modules[$0] }
    let result = try checkSilSearch(
      options, model: model, check: parallelCheck, bounded: { _ in })
    if result.violation != nil { return .found }
    XCTAssertEqual(result.status, .success, "\(name): \(result.failure?.message ?? "")")
    let isNamed = (model.fileNotes + model.notes).contains {
      $0.hasPrefix("NOT COVERED") && $0.contains(name)
    }
    guard isNamed else { return .silent }
    let isCounted = model.notes.contains { $0.hasPrefix("tla-swift calls ") }
    let isOwnLine = name.hasPrefix("code outside") || name.hasPrefix("default argument ")
    XCTAssertTrue(isCounted || isOwnLine || name.hasSuffix(".deinit"), "\(name) is not counted")
    return .named
  }

  private func check(_ writers: [Writer], in program: (String) -> String) throws {
    for writer in writers {
      XCTAssertEqual(
        try check(program(writer.source), for: writer.name).rawValue, writer.outcome.rawValue,
        "\(writer.kind): \(writer.source)")
    }
  }

  // MARK: Global variables

  private func global(_ writer: String) -> String {
    """
    nonisolated(unsafe) var balance = 0
    func deposit(_ n: Int) { if n > 0 && balance < 3 { balance = min(3, balance + n) } }
    \(writer)
    /// @always
    func isSolvent() -> Bool { balance >= 0 }
    """
  }

  func testFunctionsThatWriteAGlobal() throws {
    try check(
      [
        Writer("function", .found, "take()", "func take() { balance = -1 }"),
        Writer("closure", .found, "take()", "func take() { [1, 2].forEach { balance = -$0 } }"),
        Writer("throwing", .found, "take()", "func take() throws { balance = -1 }"),
        Writer("generic", .found, "take", "func take<T>(_ t: T) { balance = -1 }"),
        Writer(
          "operator", .found, "-",
          "struct M {}\nprefix func - (m: M) -> M { balance = -1; return m }"),
        Writer("computed variable", .found, "taken", "var taken: Int { balance = -1; return 1 }"),
        Writer(
          "setter", .found, "taken", "var taken: Int { get { 1 } set { balance = -newValue - 4 } }"),
        Writer(
          "helper", .found, "Clerk.take()",
          "struct Clerk { func take() { spend() } }\nprivate func spend() { balance = -1 }"),
        Writer(
          "arguments that are not tried", .found, "Clerk.take()",
          "func set(_ n: Int) { if n < -900 { balance = n } }\nstruct Clerk { func take() { set(-1000) } }"
        ),
      ], in: global)
  }

  func testMembersThatWriteAGlobal() throws {
    let take = "func take() { balance = -1 }"
    try check(
      [
        Writer(
          "observer of a variable", .found, "seen",
          "nonisolated(unsafe) var seen = 0 { didSet { balance = -1 } }"),
        Writer(
          "observer of a static variable", .found, "seen",
          "enum Clerk { nonisolated(unsafe) static var seen = 0 { didSet { balance = -1 } } }"),
        Writer("struct method", .found, "Clerk.take()", "struct Clerk { \(take) }"),
        Writer(
          "mutating method", .found, "Clerk.take()",
          "struct Clerk { var n = 0; mutating func take() { n += 1; balance = -1 } }"),
        Writer("enum method", .found, "Clerk.take()", "enum Clerk { case a; \(take) }"),
        Writer("class method", .found, "Clerk.take()", "final class Clerk { \(take) }"),
        Writer("method of an open class", .found, "Clerk.take()", "class Clerk { \(take) }"),
        Writer(
          "nested type", .found, "Shop.Clerk.take()", "enum Shop { struct Clerk { \(take) } }"),
        Writer("static method", .found, "Clerk.take()", "enum Clerk { static \(take) }"),
        Writer("extension of the library", .found, "Int.take()", "extension Int { \(take) }"),
        Writer(
          "computed property", .found, "Clerk.taken",
          "struct Clerk { var taken: Int { balance = -1; return 1 } }"),
        Writer(
          "static property", .found, "Clerk.taken",
          "enum Clerk { static var taken: Int { balance = -1; return 1 } }"),
        Writer(
          "lazy property", .found, "Clerk.taken",
          "struct Clerk { lazy var taken: Int = { balance = -1; return 1 }() }"),
        Writer(
          "property setter", .found, "Clerk.taken",
          "struct Clerk { var taken: Int { get { 1 } set { balance = -1 } } }"),
        Writer(
          "didSet", .found, "Clerk.taken",
          "struct Clerk { var taken = 0 { didSet { balance = -1 } } }"),
        Writer(
          "willSet", .found, "Clerk.taken",
          "struct Clerk { var taken = 0 { willSet { balance = -1 } } }"
        ),
        Writer(
          "subscript", .found, "Clerk.subscript",
          "struct Clerk { subscript(n: Int) -> Int { balance = -1; return n } }"),
        Writer(
          "subscript setter", .found, "Clerk.subscript",
          "struct Clerk { subscript(n: Int) -> Int { get { n } set { balance = -1 } } }"),
        Writer("struct init", .found, "Clerk.init", "struct Clerk { init() { balance = -1 } }"),
        Writer("class init", .found, "Clerk", "final class Clerk { init() { balance = -1 } }"),
        Writer(
          "failable init", .found, "Clerk.init",
          "struct Clerk { init?(n: Int) { balance = -1; return nil } }"),
        Writer(
          "operator in a type", .found, "Clerk",
          "struct Clerk { static func + (a: Clerk, b: Clerk) -> Clerk { balance = -1; return a } }"),
        Writer(
          "callAsFunction", .found, "Clerk.callAsFunction",
          "struct Clerk { func callAsFunction() { balance = -1 } }"),
      ], in: global)
  }

  func testWritersOfAGlobalThatCanNotBeCalled() throws {
    let take = "func take() { balance = -1 }"
    let slow = "func take() async { await Task.yield(); balance = -1 }"
    try check(
      [
        Writer("deinit", .named, "Clerk.deinit", "final class Clerk { deinit { balance = -1 } }"),
        Writer(
          "protocol extension", .named, "Taking.take()",
          "protocol Taking {}\nextension Taking { \(take) }\nstruct Clerk: Taking {}"),
        Writer(
          "generic method", .named, "Clerk.take",
          "struct Clerk { func take<T>(_ t: T) { balance = -1 } }"),
        Writer(
          "generic type", .named, "Clerk", "struct Clerk<T> { let t: T; \(take) }"),
        Writer(
          "class with a subclass", .named, "Clerk.take()",
          "class Clerk { \(take) }\nfinal class Head: Clerk {}"),
        Writer(
          "override of a method", .named, "Head.take()",
          "class Clerk { func take() {} }\nfinal class Head: Clerk { override \(take) }"),
        Writer("actor method", .named, "Clerk.take()", "actor Clerk { \(take) }"),
        Writer(
          "stored closure", .named, "closure #1",
          "nonisolated(unsafe) var hook: () -> Void = { balance = -1 }"),
        Writer(
          "returned closure", .named, "closure #1", "func hook() -> () -> Void { { balance = -1 } }"
        ),
        Writer(
          "closure in a property", .named, "closure #1",
          "struct Clerk { let hook: () -> Void = { balance = -1 } }"),
        Writer("async actor method", .refused, "Clerk.take()", "actor Clerk { \(slow) }"),
        Writer("async method", .found, "Clerk.take()", "struct Clerk { \(slow) }"),
        Writer("async function", .found, "take()", slow),
      ], in: global)
  }

  func testMethodsOfAnObjectInAGlobal() throws {
    func program(_ writer: String) -> String {
      """
      final class Till {
        fileprivate(set) var cash = 0
        func add() { if cash < 3 { cash += 1 } }
        \(writer)
      }
      let till = Till()
      func sell() { till.add() }
      /// @always
      func isSolvent() -> Bool { till.cash >= 0 }
      """
    }
    try check(
      [
        Writer("method", .found, "Till.take()", "func take() { cash = -1 }"),
        Writer("getter", .found, "Till.taken", "var taken: Int { cash = -1; return 1 }"),
        Writer("setter", .found, "Till.taken", "var taken: Int { get { 1 } set { cash = -1 } }"),
        Writer(
          "subscript", .found, "Till.subscript", "subscript(n: Int) -> Int { cash = -1; return n }"),
        Writer("static method", .found, "Till.take", "static func take() { till.cash = -1 }"),
        Writer("generic", .named, "Till.take", "func take<T>(_ t: T) { cash = -1 }"),
        Writer("property", .named, "code outside that sets till.open directly", "var open = 0"),
      ], in: program)
    XCTAssertEqual(
      try check(
        program("}\nfunc rob(_ t: Till) { t.cash = -1 }\nenum Rest {"), for: "rob"), .found)
  }

  func testWritersOfAnObjectOfAGenericType() throws {
    let types = [
      ("final class Till<T> { var cash = 0 }", "Till<Int>"),
      ("struct Shop<T> { final class Till { var cash = 0 } }", "Shop<Int>.Till"),
      (
        "enum Mall<T> { struct Shop<U> { final class Till { var cash = 0 } } }",
        "Mall<Int>.Shop<Bool>.Till"
      ),
    ]
    for (declaration, type) in types {
      func program(_ writer: String) -> String {
        """
        \(declaration)
        let till = \(type)()
        \(writer)
        func add() { if till.cash < 3 { till.cash += 1 } }
        /// @always
        func isSolvent() -> Bool { till.cash >= 0 }
        """
      }
      try check(
        [
          Writer("function", .found, "take()", "func take() { till.cash = -1 }"),
          Writer(
            "stored closure", .named, "closure #1", "let hook: () -> Void = { till.cash = -1 }"),
          Writer(
            "key path", .named, "take()",
            "func take() { let path: ReferenceWritableKeyPath<\(type), Int> = \\.cash; till[keyPath: path] = -1 }"
          ),
        ], in: program)
    }
  }

  func testAFunctionThatWritesAGenericStateElsewhereIsNamed() throws {
    func program(_ writer: String) -> String {
      """
      final class Till<T> {
        private(set) var cash = 0
        func add() { if cash < 3 { cash += 1 } }
        \(writer)
      }
      /// @always
      func isSolvent(_ till: Till<Int>) -> Bool { till.cash >= 0 }
      """
    }
    try check(
      [
        Writer("method", .found, "take()", "func take() { cash = -1 }"),
        Writer(
          "function with a global", .named, "take() changes or makes a Till",
          "fileprivate func lose() { cash = -1 }\n}\nlet till = Till<Int>()\nfunc take() { till.lose() }\nenum Rest {"
        ),
      ], in: program)
    // Calling a method that the check calls too is nothing new, as for a class that isn't generic.
    let caller = """
      }
      final class Keeper { let till = Till<Int>(); func go() { till.add() } }
      func run(_ work: @escaping () -> Void) -> () -> Void { work }
      func pass(_ till: Till<Int>) { run { till.add() }() }
      enum Rest {
      """
    let passed = try silNotes(program(caller))
    XCTAssertFalse(passed.contains { $0.contains("doesn't follow") }, "\(passed)")
    let notes = try silNotes(program(""))
    XCTAssertFalse(
      notes.contains { $0.contains("add()") && $0.contains("NOT COVERED") }, "\(notes)")
  }

  func testADeinitThatCanStopTheProgramIsNamed() throws {
    for (declared, made, name) in [
      ("final class Bag { CODE }", "Bag()", "Bag.deinit"),
      ("final class Bag<T> { CODE }", "Bag<Int>()", "Bag.deinit"),
      ("struct Shop<T> { final class Bag { CODE } }", "Shop<Int>.Bag()", "Shop.Bag.deinit"),
      ("class Base { CODE }\nfinal class Bag<T>: Base {}", "Bag<Int>()", "Base.deinit"),
    ] {
      let source = """
        private func zero() -> Int { [Int]().count }
        \(declared.replacingOccurrences(of: "CODE", with: "deinit { print(1 / zero()) }"))
        struct Shelf {
          private(set) var n = 0
          mutating func add() { let bag = \(made); n = withExtendedLifetime(bag) { 2 } }
        }
        /// @always
        func ok(_ shelf: Shelf) -> Bool { shelf.n < 3 }
        """
      XCTAssertTrue(
        try silNotes(source).contains { $0.hasPrefix("NOT COVERED") && $0.contains(name) }, source)
    }
  }

  func testAWriterOfAGenericClassWithOtherTypesDoesNotStopTheCheck() throws {
    let notes = try silNotes(
      """
      final class Till<T> {
        private(set) var cash = 0
        init() {}
        func add() { if cash < 3 { cash += 1 } }
        fileprivate func lose() { cash = -1 }
      }
      final class Queue: @unchecked Sendable {
        private let till = Till<String>()
        func stop() { Task { till.lose() } }
      }
      /// @always
      func isSolvent(_ till: Till<Int>) -> Bool { till.cash >= 0 }
      """)
    XCTAssertTrue(
      notes.contains { $0.contains("Queue.stop() changes or makes a Till") }, "\(notes)")
  }

  func testAGlobalWhoseFirstValueIsAStateIsNamed() throws {
    func program(_ writer: String) -> String {
      """
      struct Account {
        fileprivate(set) var n = 0
        init() {}
        fileprivate init(raw: Int) { n = raw }
        mutating func add() { if n < 2 { n += 1 } }
      }
      final class Till {
        fileprivate(set) var cash = 0
        init() {}
        func add() { if cash < 3 { cash += 1 } }
        fileprivate func lose() { cash = -1 }
      }
      struct Holder { let inner: [Account] }
      nonisolated(unsafe) private var level = 0
      func raise() { level = 1 }
      private func broken() -> Account { Account(raw: -1) }
      \(writer)
      RULE
      """
    }
    let name = "the first value of bad"
    try check(
      [
        Writer("init", .named, name, "let bad = Account(raw: -1)"),
        Writer("function", .named, name, "let bad: Account = broken()"),
        Writer("variable", .named, name, "nonisolated(unsafe) var bad = broken()"),
        Writer("list", .named, name, "let bad = [broken()]"),
        Writer("property", .named, name, "let bad = Holder(inner: [broken()])"),
        Writer(
          "closure", .named, name, "let bad: Account = { var a = Account(); a.n = -1; return a }()"),
        Writer(
          "late", .named, name, "let bad: Account = { level == 1 ? broken() : Account() }()"),
        Writer("static", .found, "Bank.bad", "struct Bank { static let bad = broken() }"),
        Writer(
          "in another variable", .named, name,
          "nonisolated(unsafe) var current = Account()\nlet bad: Bool = { current = broken(); return true }()"
        ),
        Writer(
          "in a variable that others only read", .named, name,
          "nonisolated(unsafe) private(set) var current = Account()\nlet bad: Bool = { current = broken(); return true }()"
        ),
        Writer(
          "through a method", .named, name,
          """
          struct Bank { nonisolated(unsafe) static var shared = Bank(); var first = Account(); fileprivate mutating func spoil() { first = broken() } }
          let bad: Bool = { Bank.shared.spoil(); return true }()
          """),
        Writer(
          "static list", .named, "static Bank.bad.getter",
          "struct Bank { static let bad = [broken()] }"),
      ]
    ) {
      program($0).replacingOccurrences(
        of: "RULE", with: "/// @always\nfunc ok(_ a: Account) -> Bool { a.n >= 0 }")
    }
    try check(
      [
        Writer(
          "object", .named, name, "let bad: Till = { let t = Till(); t.lose(); return t }()"),
        Writer(
          "late object", .named, name,
          "let bad: Till = { let t = Till(); if level == 1 { t.lose() }; return t }()"),
        Writer(
          "another object", .named, name,
          "let till = Till()\nlet bad: Int = { till.lose(); return 1 }()"),
      ]
    ) {
      program($0).replacingOccurrences(
        of: "RULE", with: "/// @always\nfunc ok(_ till: Till) -> Bool { till.cash >= 0 }")
    }
    let harmless = program(
      """
      let good = Account()
      private let kept = broken()
      let size: Int = broken().n
      nonisolated(unsafe) var current = Account()
      let sum: Int = { broken().n + current.n }()
      let list = [Account(), Account()]
      let byName = ["a": Account()]
      let repeated = Array(repeating: Account(), count: 2)
      let maybe: Account? = Account()
      """
    ).replacingOccurrences(
      of: "RULE", with: "/// @always\nfunc ok(_ a: Account) -> Bool { a.n >= 0 }")
    let notes = try silNotes(harmless)
    XCTAssertFalse(notes.contains { $0.contains("the first value of") }, "\(notes)")
  }

  func testAGenericGlobalWhoseFirstValueIsAStateIsNamed() throws {
    let source = """
      struct Account<T> {
        fileprivate(set) var n = 0
        init() {}
        fileprivate init(raw: Int) { n = raw }
        mutating func add() { if n < 2 { n += 1 } }
      }
      let bad: Account<Int> = Account(raw: -1)
      /// @always
      func ok(_ a: Account<Int>) -> Bool { a.n >= 0 }
      """
    XCTAssertEqual(try check(source, for: "the first value of bad"), .named)
  }

  func testDefaultArguments() throws {
    try check(
      [
        Writer(
          "writes", .found, "pay", "func pay(_ n: Int = { balance = -1; return 1 }()) {}"),
        Writer(
          "writes in a method", .found, "pay",
          "struct Clerk { func pay(_ n: Int = { balance = -1; return 1 }()) {} }"),
        Writer(
          "traps", .named, "default argument 0 of pay(_:)",
          "private func far() -> Int { [1, 2, 3].count }\nfunc pay(_ n: Int = [1, 2, 3][far()]) {}"),
      ], in: global)
    let state = """
      struct Shelf { private(set) var n = 0; mutating func add() { if n < 2 { n += 1 } } }
      private func far() -> Int { [1, 2, 3].count }
      func pay(_ n: Int = VALUE) {}
      /// @always
      func ok(_ shelf: Shelf) -> Bool { shelf.n < 3 }
      """
    let trap = state.replacingOccurrences(of: "VALUE", with: "[1, 2, 3][far()]")
    XCTAssertEqual(try check(trap, for: "default argument 0 of pay(_:)"), .named)
    let failing = """
      struct Wrong: Error {}
      struct Shelf { private(set) var n = 0; mutating func add() { if n < 2 { n += 1 } } }
      private func pick() throws -> Int { throw Wrong() }
      func pay(_ n: Int = try! pick()) {}
      /// @always
      func ok(_ shelf: Shelf) -> Bool { shelf.n < 3 }
      """
    XCTAssertEqual(try check(failing, for: "default argument 0 of pay(_:)"), .named)
    for value in [
      "2", "Box().n", "Pair().x", "\"abc\".count", "[1, 2, 3][1]", "[1: 2][1]!", "Int(\"12\")!",
    ] {
      let source = state.replacingOccurrences(of: "VALUE", with: value).appending(
        "\nfinal class Box { var n = 0 }\nstruct Pair { var x = 1; init() {} }")
      let notes = try fileNotes(source)
      XCTAssertFalse(notes.contains { $0.hasPrefix("NOT COVERED") }, "\(notes)")
    }
  }

  func testDefaultArgumentsOfKnownValuesAreNotNamed() throws {
    func notes(_ parameter: String) throws -> [String] {
      try fileNotes(global("struct Box { static let limit = 3 }\nfunc pay(\(parameter)) {}"))
        .filter { $0.hasPrefix("NOT COVERED") }
    }
    for known in [
      "_ n: [String: Int] = [:]", "_ n: String = String(repeating: \"a\", count: 3)",
      "_ n: ClosedRange<Int> = 0...3", "_ n: Int = \"abc\".count", "_ n: Int = Box.limit",
    ] {
      XCTAssertEqual(try notes(known), [], known)
    }
    for unknown in [
      "_ n: Int = Int(\"x\")!", "_ n: Int = 6 / balance", "_ n: ClosedRange<Int> = balance...1",
      "_ n: Int = { var i = 1; while i > 0 { i += 0 }; return i }()",
    ] {
      XCTAssertEqual(
        try notes(unknown),
        ["NOT COVERED by this result: a crash in default argument 0 of pay(_:)"], unknown)
    }
  }

  func testTheDeinitOfAValueThatCanNotBeCopiedIsNamed() throws {
    for declared in [
      "struct Token: ~Copyable { let n: Int; deinit { CODE } }",
      "struct Token: ~Copyable { var n: Int; init(n: Int) { self.n = n }; deinit { CODE } }",
    ] {
      for code in [
        "if Int.max - n + 2 > 0 { _ = n }", "precondition(zero() == 1)", "print(1 / zero())",
        "count = 5",
      ] {
        let source = """
          nonisolated(unsafe) var count = 0
          private func zero() -> Int { [Int]().count }
          \(declared.replacingOccurrences(of: "CODE", with: code))
          struct Shelf {
            private(set) var n = 0
            mutating func add() { _ = Token(n: 1); n = 1 }
          }
          /// @always
          func ok(_ shelf: Shelf) -> Bool { shelf.n < 3 }
          """
        XCTAssertEqual(try check(source, for: "Token.deinit").rawValue, "named", source)
      }
    }
    let quiet = """
      struct Token: ~Copyable { let n: Int }
      struct Shelf { private(set) var n = 0; mutating func add() { let t = Token(n: 1); n = t.n } }
      /// @always
      func ok(_ shelf: Shelf) -> Bool { shelf.n < 3 }
      """
    XCTAssertFalse(try silNotes(quiet).contains { $0.contains(".deinit") })
    // Without a rule, a function that changes nothing makes it.
    let plain = """
      struct Token: ~Copyable { var list: [Int] = []; deinit { _ = list[0] } }
      func use() { _ = Token() }
      """
    XCTAssertTrue(try silNotes(plain).contains { $0.contains("what Token.deinit does") })
  }

  func testADeinitThatWritesThroughAMethodIsNamed() throws {
    func program(_ code: String) -> String {
      """
      final class Till {
        fileprivate(set) var cash = 0
        init() {}
        func add() { if cash < 3 { cash += 1 } }
        fileprivate func lose() { cash = -1 }
      }
      private func drain(_ till: Till) { till.lose() }
      final class Guard { let till: Till; init(_ t: Till) { till = t }; deinit { \(code) }
        private func end() { till.lose() }
        private func inner() { func undo() { till.lose() }; defer { undo() } }
      }
      /// @always
      func isSolvent(_ till: Till) -> Bool { till.cash >= 0 }
      """
    }
    for code in [
      "till.cash = -1", "till.lose()", "drain(till)", "defer { till.lose() }",
      "func undo() { till.lose() }; undo()", "defer { end() }", "inner()",
      "func outer() { func undo() { till.cash = -1 }; undo() }; outer()",
      "defer { till.cash = -1 }",
    ] {
      XCTAssertEqual(try check(program(code), for: "Guard.deinit").rawValue, "named", code)
    }
    // The check calls this method itself, and reading changes nothing.
    for code in ["till.add()", "print(till.cash)", "defer { till.add() }"] {
      XCTAssertFalse(try silNotes(program(code)).contains { $0.contains("Guard.deinit") }, code)
    }
  }

  func testADeinitOfTheLibraryIsNotNamed() throws {
    let notes = try silNotes(
      """
      struct Shelf {
        private(set) var items: [Int] = []
        mutating func fill() { items = Array(sequence(first: 1) { $0 < 3 ? $0 + 1 : nil }) }
      }
      /// @always
      func ok(_ shelf: Shelf) -> Bool { shelf.items.count < 4 }
      """)
    XCTAssertFalse(notes.contains { $0.contains(".deinit") }, "\(notes)")
  }

  func testCodeThatOutsideCanNotRunIsNotCalled() throws {
    for writer in [
      "struct Clerk { private func take() { balance = -1 } }",
      "struct Clerk { private(set) var taken: Int { get { 1 } set { balance = -1 } } }",
      "struct Clerk { private(set) var taken = 0 { didSet { balance = -1 } } }",
      "private var taken: Int { balance = -1; return 1 }",
      "struct Clerk { func read() -> Int { balance } }",
    ] {
      XCTAssertEqual(try check(global(writer), for: "Clerk").rawValue, "silent", writer)
    }
  }

  // MARK: A struct as state

  private let writersOfAStruct: [Writer] = [
    Writer(
      "mutating method", .found, "take", "extension Account { mutating func take() { n = -1 } }"),
    Writer(
      "setter", .found, "taken", "extension Account { var taken: Int { get { 1 } set { n = -1 } } }"
    ),
    Writer(
      "mutating getter", .found, "taken",
      "extension Account { var taken: Int { mutating get { n = -1; return 1 } } }"),
    Writer(
      "subscript", .found, "subscript",
      "extension Account { subscript(i: Int) -> Int { get { i } set { n = -1 } } }"),
    Writer("init", .found, "init", "extension Account { init(raw: Int) { self.init(); n = -1 } }"),
    Writer(
      "failable init", .found, "init",
      "extension Account { init?(raw: Int) { self.init(); n = -1 } }"),
    Writer(
      "static function", .found, "bad",
      "extension Account { static func bad() -> Account { broken() } }"),
    Writer(
      "static property", .found, "bad", "extension Account { static var bad: Account { broken() } }"
    ),
    Writer("static constant", .found, "bad", "extension Account { static let bad = broken() }"),
    Writer(
      "method that returns one", .found, "next",
      "extension Account { func next() -> Account { broken() } }"),
    Writer("function", .found, "make()", "func make() -> Account { broken() }"),
    Writer("optional result", .found, "make()", "func make() -> Account? { broken() }"),
    Writer("inout", .found, "take", "func take(_ a: inout Account) { a = broken() }"),
    Writer(
      "inout and others", .found, "take", "func take(_ a: inout Account, _ n: Int) { a = broken() }"
    ),
    Writer("operator", .found, "+=", "func += (a: inout Account, n: Int) { a = broken() }"),
    Writer(
      "method of another type", .found, "Clerk.take",
      "struct Clerk { func take(_ a: inout Account) { a = broken() } }"),
    Writer(
      "method of a class", .found, "Clerk.take",
      "final class Clerk { func take(_ a: inout Account) { a = broken() } }"),
    Writer("generic", .named, "take", "func take<T>(_ a: inout Account, _ t: T) { a = broken() }"),
    Writer("array result", .named, "all()", "func all() -> [Account] { [broken()] }"),
    Writer("inout array", .named, "take", "func take(_ all: inout [Account]) { all = [broken()] }"),
    Writer(
      "protocol extension", .named, "take",
      "protocol Taking { init() }\nextension Taking { mutating func take() { self = Self() } }\nextension Account: Taking {}"
    ),
    Writer(
      "stored closure", .named, "closure #1",
      "nonisolated(unsafe) var hook: (inout Account) -> Void = { $0 = broken() }"),
    Writer(
      "closure that makes one", .named, "closure #1",
      "nonisolated(unsafe) var hook: () -> Account = { broken() }"),
    Writer(
      "global variable", .named, "swap()",
      "nonisolated(unsafe) var main = Account()\nfunc swap() { main = broken() }"),
    Writer(
      "property of a class", .named, "Bank.swap()",
      "final class Bank { var main = Account(); func swap() { main = broken() } }"),
    Writer(
      "property of a struct", .named, "Bank.swap()",
      "struct Bank { var main = Account(); mutating func swap() { main = broken() } }"),
    Writer("async", .found, "take", "func take(_ a: inout Account) async { a = broken() }"),
    Writer(
      "async with one of its own", .named, "lend",
      "func lend<T>(_ run: (Account) async -> T) async -> T { await run(broken()) }"),
  ]

  func testEveryWayToWriteAStruct() throws {
    try check(writersOfAStruct) { writer in
      """
      struct Account {
        fileprivate(set) var n = 0
        init() {}
        mutating func add() { if n < 3 { n += 1 } }
      }
      private func broken() -> Account { var made = Account(); made.n = -1; return made }
      \(writer)
      /// @always
      func isSolvent(_ account: Account) -> Bool { account.n >= 0 }
      """
    }
  }

  // MARK: A class as state

  func testEveryWayToWriteAClass() throws {
    try check(
      [
        Writer("method", .found, "take", "extension Till { func take() { n = -1 } }"),
        Writer("getter", .found, "taken", "extension Till { var taken: Int { n = -1; return 1 } }"),
        Writer(
          "setter", .found, "taken",
          "extension Till { var taken: Int { get { 1 } set { n = -1 } } }"),
        Writer(
          "subscript", .found, "subscript",
          "extension Till { subscript(i: Int) -> Int { n = -1; return i } }"),
        Writer(
          "convenience init", .found, "init",
          "extension Till { convenience init(raw: Int) { self.init(); n = -1 } }"),
        Writer("function", .found, "take", "func take(_ t: Till) { t.n = -1 }"),
        Writer(
          "maker", .found, "make()", "func make() -> Till { let t = Till(); t.n = -1; return t }"),
        Writer(
          "method of another type", .found, "Clerk.take",
          "struct Clerk { func take(_ t: Till) { t.n = -1 } }"),
        Writer(
          "init of another type", .found, "Clerk.init",
          "struct Clerk { init(_ t: Till) { t.n = -1 } }"),
        Writer("generic", .named, "take", "func take<T>(_ t: Till, _ x: T) { t.n = -1 }"),
        Writer("array", .named, "take", "func take(_ all: [Till]) { all[0].n = -1 }"),
        Writer(
          "shared object", .named, "rob()", "let shared = Till()\nfunc rob() { shared.n = -1 }"),
        Writer(
          "stored closure", .named, "closure #1",
          "nonisolated(unsafe) var hook: (Till) -> Void = { $0.n = -1 }"),
        Writer(
          "closure inside a function", .named, "rob()",
          "let shared = Till()\nfunc rob() { [1, 2].forEach { shared.n = -$0 } }"),
        Writer(
          "property of a class", .named, "Bank.rob()",
          "final class Bank { let till = Till(); func rob() { till.n = -1 } }"),
        Writer(
          "deinit of another class", .named, "Bank.deinit",
          "final class Bank { let till = Till(); deinit { till.n = -1 } }"),
      ]
    ) { writer in
      """
      final class Till {
        fileprivate(set) var n = 0
        init() {}
        func add() { if n < 3 { n += 1 } }
      }
      \(writer)
      /// @always
      func isSolvent(_ till: Till) -> Bool { till.n >= 0 }
      """
    }
  }
}
