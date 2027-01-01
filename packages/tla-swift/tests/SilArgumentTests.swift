import Foundation
import XCTest

@testable import TLA

final class SilArgumentTests: XCTestCase {
  private func check(_ text: String) throws -> (result: CheckResult, notes: [String]) {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).swift")
    try text.write(to: file, atomically: true, encoding: .utf8)
    defer { do { try FileManager.default.removeItem(at: file) } catch { XCTFail("\(error)") } }
    let model = try compileSil([file.path], calls: 3)
    var options = CheckOptions(source: .text(model.module), config: .text(model.config))
    options.allowsWideIntegers = true
    options.loadModule = { model.modules[$0] }
    let start = "NOT COVERED by this result: "
    return (
      try checkSilSearch(
        options, narrowed: model.narrowed.first, strict: model.strict.first, check: parallelCheck,
        bounded: { _ in }),
      model.notes.filter { $0.hasPrefix(start) }.map { String($0.dropFirst(start.count)) }
    )
  }

  private func check(
    _ body: String, rule: String
  ) throws -> (result: CheckResult, notes: [String]) {
    try check("var n = 0\n\(body)\n/// @always\nfunc ok() -> Bool { \(rule) }\n")
  }

  func testEachKindOfClosureIsTried() throws {
    for (body, wrong) in [
      ("func f(_ g: () -> Int) { n = g() }", "n != 3"),
      ("func f(_ g: @autoclosure () -> Bool) { n = g() ? 1 : 0 }", "n != 1"),
      ("func f(_ g: (Int) -> Bool) { if g(3), !g(2) { n = 1 } }", "n != 1"),
      ("func f(_ g: (Int, String) -> Int) { n = g(0, \"a\") - g(2, \"\") }", "n != 3"),
      ("func f(_ g: (String?) -> Int?) { if g(nil) == nil, g(\"a\") != nil { n = 1 } }", "n != 1"),
      ("func f(_ g: ((Int) -> Int)?) { n = g?(1) ?? 9 }", "n != 9"),
      ("func f(_ g: ((Int) -> Int)?) { n = g?(1) ?? 9 }", "n != 3"),
      ("func f(_ g: ((Int) -> Int)?) { if let g { n = [1].map(g)[0] } }", "n != 3"),
      ("func f(_ g: (Int) throws -> Void) { do { try g(1) } catch { n = 1 } }", "n != 1"),
      ("func f(_ g: (inout Int) throws -> Void) rethrows { try g(&n) }", "n != -3"),
      ("func f(_ g: (Int) -> Int) { n = [1, 2].map { g($0) + 1 }.reduce(0, +) }", "n != 8"),
    ] {
      XCTAssertEqual(try check(body, rule: wrong).result.violation?.name, "ok", body)
      XCTAssertEqual(try check(body, rule: "n > -20").result.status, .success, body)
    }
  }

  func testAClosureGivesTheSameResultForTheSameArgument() throws {
    let source = "func f(_ g: (Int) -> Int) { n = g(1) == g(1) ? 0 : 1 }"
    XCTAssertEqual(try check(source, rule: "n == 0").result.status, .success)
  }

  func testTheClosuresThatAreTriedAreNamed() throws {
    let result = try check(
      """
      func whole(_ g: (Int) -> Bool) { if g(1) { n = 1 } }
      func some(_ g: (Int, Int) throws -> Int) rethrows { n = try g(1, 2) }
      func none(_ g: () -> Void) { g() }
      func change(_ g: (inout Int) -> Void) { g(&n) }
      """, rule: "true")
    XCTAssertEqual(
      result.notes,
      [
        "other values of whole(_:), tried with (Int) -> Bool as closures that are tables of their first argument and change nothing",
        "other values of some(_:), tried with (Int, Int) throws -> Int as closures that always return the same value or are tables of their first argument with rows for -1, 0 and 2 and results from -1, 0 and 2, and change nothing, or throw",
        "other values of none(_:), tried with () -> () as closures that change nothing",
        "other values of change(_:), tried with (inout Int) -> () as closures that always set the same value or are tables of the old value of their argument with rows for -1, 0 and 2 and results from -1, 0 and 2, and change nothing else",
      ])
  }

  func testClosuresThatNoTableStandsForAreRefusedByName() throws {
    let result = try check(
      """
      func step() { n = 1 }
      func wait(_ g: (inout Int) async -> Void) { n = 2 }
      func both(_ g: (inout Int) -> Bool) { if g(&n) { n = 2 } }
      func all(_ g: [(Int) -> Int]) { n = g.count }
      func sort(_ g: (Int, Int) -> Bool) { n = [2, 1].sorted(by: g)[0] }
      """, rule: "n < 2")
    XCTAssertEqual(result.result.status, .success)
    XCTAssertEqual(
      result.notes,
      [
        "wait(_:) takes a closure of type (inout Int) async -> (), and it is async and changes an argument",
        "both(_:) takes a closure of type (inout Int) -> Bool, and it changes an argument and takes or returns something else",
        "sort(_:): an order that code outside passes in is not translated yet",
        "all(_:) takes a Array<(Int) -> Int>, and tla-swift doesn't know which values to try: a closure inside Array is not translated yet",
      ])
  }

  func testAStoredClosureIsCalledLater() throws {
    let source = """
      final class Button {
        private var onTap: ((Int) throws -> Int)?
        private(set) var taps = 0
        private(set) var isTapping = false
        init() {}
        func watch(_ action: @escaping (Int) throws -> Int) { onTap = action }
        func tap() throws { START; taps = try onTap?(taps) ?? 0; isTapping = false }
      }
      /// @always
      func ok(_ button: Button) -> Bool { !button.isTapping }
      """
    let broken = source.replacingOccurrences(of: "START", with: "isTapping = true")
    let correct = source.replacingOccurrences(
      of: "START", with: "isTapping = true; defer { isTapping = false }")
    XCTAssertEqual(try check(broken).result.violation?.trace.count, 3)
    XCTAssertEqual(try check(correct).result.status, .success)
  }

  private let counter = """
    final class Counter {
      private(set) var n: Int
      init(n: Int) { self.n = n }
      init?(text: String) { if text.isEmpty { return nil }; n = 9 }
      func up() { n += 1 }
    }

    """

  func testObjectsAreMadeByEachInit() throws {
    for (parameter, body) in [
      ("Counter", "n = c.n"), ("Counter?", "n = c?.n ?? 0"),
      ("Pair", "if c.isOn { n = c.counter.n }"),
    ] {
      let source =
        counter + "struct Pair { let counter: Counter; var isOn = false }\n"
        + "func f(_ c: \(parameter)) { \(body) }"
      for value in [3, 9] {
        let found = try check(source, rule: "n != \(value)")
        XCTAssertEqual(found.result.violation?.name, "ok", "\(parameter) \(value)")
      }
      XCTAssertEqual(try check(source, rule: "n < 10").result.status, .success, parameter)
    }
  }

  func testOneObjectIsTwoArguments() throws {
    let source = counter + "func f(_ a: Counter, _ b: Counter) { a.up(); if a.n == b.n { n = 1 } }"
    XCTAssertEqual(
      try check(source, rule: "n == 0").result.violation?.trace.last?.action, "f")
    let distinct =
      counter + "func f(_ a: Counter, _ b: Counter) { if a !== b { n = a === b ? 1 : 0 } }"
    XCTAssertEqual(try check(distinct, rule: "n == 0").result.status, .success)
  }

  func testAnObjectOfAnEarlierCallIsPassedAgain() throws {
    let source = counter + "func f(_ c: Counter) { if c.n < 5 { c.up() }; n = c.n }"
    XCTAssertEqual(try check(source, rule: "n != 5").result.violation?.trace.count, 3)
    XCTAssertEqual(try check(source, rule: "n < 10").result.status, .success)
  }

  func testAnObjectThatOnlyTheProgramHasIsNotPassed() throws {
    let source = """
      final class Item { init() {} }
      final class Shop {
        ACCESS let own = Item()
        private(set) var isOwn = false
        init() {}
        func buy(_ item: Item) { isOwn = item === own }
        func trade(_ other: Shop) { if other === self { isOwn = true } }
      }
      /// @always
      func ok(_ shop: Shop) -> Bool { !shop.isOwn }
      """
    let hidden = source.replacingOccurrences(of: "ACCESS", with: "private")
      .replacingOccurrences(of: "if other === self { isOwn = true }", with: "")
    XCTAssertEqual(try check(hidden).result.status, .success)
    let readable = hidden.replacingOccurrences(of: "private let", with: "let")
    XCTAssertEqual(try check(readable).result.violation?.trace.count, 2)
    let itself = source.replacingOccurrences(of: "ACCESS", with: "private")
    XCTAssertEqual(try check(itself).result.violation?.trace.count, 2)
  }

  func testTheObjectsThatAreTriedAreNamed() throws {
    let result = try check(
      """
      final class Item { init() {} }
      var last: Item?
      func keep(_ item: Item) { last = item }
      """, rule: "true")
    XCTAssertEqual(
      result.notes,
      [
        "other values of keep(_:), tried with Item as one of up to 3 new objects, or one of the first 4 that earlier calls took or returned, or that code outside reads from last, which only these calls change"
      ])
  }

  func testObjectsThatCannotBeMadeAreRefusedByName() throws {
    let result = try check(
      """
      class Animal { var n = 0; init() {} }
      final class Dog: Animal {}
      final class Hidden { private init() {} }
      final class Item { var n = 1; init() {} }
      actor Clerk { init() {} }
      enum Slot { case empty, full(Item) }
      func step() { n = 1 }
      func a(_ x: Dog) { n = 2 }
      func b(_ x: Hidden) { n = 2 }
      func c(_ x: [Item]) { n = 2 }
      func d(_ x: Slot) { n = 2 }
      func e(_ x: Clerk) { n = 2 }
      """, rule: "n < 2")
    XCTAssertEqual(result.result.status, .success)
    let unknown = "and tla-swift doesn't know which values to try:"
    XCTAssertEqual(
      result.notes,
      [
        "a(_:) takes a Dog, \(unknown) Dog has a superclass or subclasses",
        "b(_:) takes a Hidden, \(unknown) every init of Hidden is private or generic",
        "c(_:) takes a Array<Item>, \(unknown) it holds a Item, and only a struct can do that yet",
        "d(_:) takes a Slot, \(unknown) it holds a Item, and only a struct can do that yet",
        "e(_:) takes a Clerk, \(unknown) Clerk is an actor",
      ])
  }

  func testOverlappingAccessesStopTheProgram() throws {
    let source = """
      final class Box { var v = 0; init() {} }
      func flip(_ a: Box, _ b: Box) { GUARD swap(&a.v, &b.v) }
      """
    let broken = try check(source.replacingOccurrences(of: "GUARD", with: ""), rule: "true")
    XCTAssertEqual(
      broken.result.failure?.message.contains("Swift traps: overlapping accesses to v"), true)
    let correct = try check(
      source.replacingOccurrences(of: "GUARD", with: "if a !== b {") + "}", rule: "true")
    XCTAssertEqual(correct.result.status, .success)
    let closure = try check(
      """
      func step() { n = 1 }
      private func hold(_ x: inout Int, _ body: () -> Void) { body(); x = 1 }
      func go() { hold(&n) { n = 5 } }
      """, rule: "true")
    XCTAssertEqual(
      closure.notes,
      [
        "go(): hold(_:_:) is given n by address and also uses it directly, which Swift can stop at"
      ])
  }

  func testASampleStructComesFromEachInit() throws {
    let source = """
      struct Even {
        let n: Int
        init() { n = 0 }
        init?(_ n: Int) { if n % 2 != 0 { return nil }; self.n = n }
        init(text: String) { n = text.count + 10 }
      }
      func f(_ e: Even) { n = e.n }
      """
    for value in [2, 11] {
      XCTAssertEqual(try check(source, rule: "n != \(value)").result.violation?.name, "ok")
    }
    let correct = try check(source, rule: "n != 1 && n != 3")
    XCTAssertEqual(correct.result.status, .success)
    XCTAssertEqual(correct.notes, [])
  }

  private let shapes = """
    protocol Shape { var area: Int { get } }
    struct Circle: Shape { var r = 1; var area: Int { r * 100 } }
    final class Blob: Shape {
      private var n = 0
      init() {}
      var area: Int { if n < 2 { n += 1 }; return n }
    }
    enum Kind: Shape { case line, box(Int); var area: Int { if case .box = self { return 7 }; return 0 } }

    """

  func testEachConformingTypeIsTried() throws {
    for body in [
      "func f(_ s: any Shape) { n = s.area }", "func f(_ s: some Shape) { n = s.area }",
      "func f<S: Shape>(_ s: S) { n = s.area }",
      "func f<S>(_ s: S, _ x: Int) where S: Shape, S: Sendable { n = s.area }",
      "func f<S: Shape>(_ s: S?) throws { if let s { n = s.area } }",
    ] {
      let isSendable = body.contains("Sendable")
      let source =
        isSendable
        ? shapes.replacingOccurrences(of: "final class", with: "struct").replacingOccurrences(
          of: "if n < 2 { n += 1 }; return n", with: "2") : shapes
      for value in [300, 2, 7] {
        XCTAssertEqual(
          try check(source + body, rule: "n != \(value)").result.violation?.name, "ok",
          "\(body) \(value)")
      }
      XCTAssertEqual(try check(source + body, rule: "n != 6").result.status, .success, body)
    }
  }

  func testTheTypesOfAGenericCallAreNamed() throws {
    let result = try check(
      shapes + """
        protocol Unused {}
        func step() { n = 0 }
        func add<S: Shape>(_ s: S) { n = s.area }
        func same<T: Equatable>(_ a: T, _ b: T) { n = a == b ? 1 : 0 }
        func a(_ x: some Unused) { n = 1000 }
        func b(_ x: any Unused) { n = 1000 }
        func c<S: Sequence>(_ x: S) where S.Element == Int { n = 1000 }
        """, rule: "n < 1000")
    XCTAssertEqual(result.result.status, .success)
    XCTAssertEqual(
      result.notes,
      [
        "other values of add(_:) with Blob, tried with Blob as one of up to 3 new objects, or one of the first 4 that earlier calls took or returned, which only these calls change",
        "a<A>(_:) is generic, and the program has no type for Unused",
        "c<A>(_:) is generic in a way that is not translated yet",
        "b(_:) takes a any Unused, and tla-swift doesn't know which values to try: no type of the program conforms to it",
        "add<A>(_:) with other types than Blob or Circle or Kind",
        "same<A>(_:_:) with other types than Int",
      ])
  }

  func testAPreconditionInAGenericCallForbidsTheCall() throws {
    let source = "func half<N: Comparable>(_ a: N, _ b: N) { precondition(a < b); n += 1 }"
    let result = try check(source, rule: "n < 9")
    XCTAssertNil(result.result.failure)
    XCTAssertEqual(
      try check(
        source.replacingOccurrences(of: "precondition(a < b)", with: "if a < b { fatalError() }"),
        rule: "true"
      ).result.status, .error)
  }

  func testSettersWithCodeAreCalled() throws {
    let source = """
      KIND Grid {
        private var cells = [0, 0]
        var open = 0
        init() {}
        subscript(_ i: Int) -> Int {
          get { GUARD ? cells[i] : 0 }
          set { if GUARD { cells[i] = newValue } }
        }
        var first: Int { get { self[0] } set { self[0] = newValue * 5 } }
      }
      /// @always
      func ok(_ grid: Grid) -> Bool { RULE }
      """
    func grid(_ kind: String, _ rule: String, guard isInside: String) throws -> CheckResult {
      let result = try check(
        source.replacingOccurrences(of: "KIND", with: kind)
          .replacingOccurrences(of: "RULE", with: rule)
          .replacingOccurrences(of: "GUARD", with: isInside))
      XCTAssertEqual(result.notes, ["code outside that sets open directly"], kind)
      return result.result
    }
    let isInside = "cells.indices.contains(i)"
    for kind in ["struct", "final class"] {
      XCTAssertEqual(
        try grid(kind, "grid[1] != 3", guard: isInside).violation?.trace.last?.action,
        "set_subscript", kind)
      XCTAssertEqual(
        try grid(kind, "grid.first != 15", guard: isInside).violation?.trace.last?.action,
        "set_first", kind)
      XCTAssertEqual(try grid(kind, "grid[1] < 4", guard: isInside).status, .success, kind)
      XCTAssertEqual(try grid(kind, "true", guard: "i < 2").status, .error, kind)
    }
  }

  func testABoundHoldsTheLargestUnsignedNumbers() throws {
    for (type, value) in [("UInt8", 255), ("UInt8", 128), ("UInt16", 65535), ("UInt32", 7)] {
      let source = "/// @values(\(value))\nfunc f(_ x: \(type)) { if x == \(value) { n = Int(x) } }"
      XCTAssertEqual(try check(source, rule: "n != \(value)").result.violation?.name, "ok", type)
      XCTAssertEqual(try check(source, rule: "n < \(value + 1)").result.status, .success, type)
    }
  }

  func testTheLimitsOfSmallIntegersAreTried() throws {
    for (type, value) in [
      ("Int8", -128), ("Int8", 127), ("Int16", -32768), ("Int16", 32767), ("UInt8", 255),
      ("UInt16", 65535),
    ] {
      let source = "func f(_ x: \(type), _ all: [\(type)]) { n = VALUE == \(value) ? 1 : 0 }"
      for place in ["x", "(all.last ?? 0)"] {
        let result = try check(
          source.replacingOccurrences(of: "VALUE", with: place), rule: "n == 0")
        XCTAssertEqual(result.result.violation?.name, "ok", "\(type) \(place)")
      }
    }
    let sum = "func f(_ x: UInt8) { n = Int(x &+ 1) }"
    XCTAssertEqual(try check(sum, rule: "n < 5").result.status, .success)
    XCTAssertEqual(
      try check(sum.replacingOccurrences(of: "&+", with: "+"), rule: "n < 5").result.status, .error)
  }

  func testAsyncCallsTakeClosuresAndConformingTypes() throws {
    let shop = """
      var stock = 1
      var sold = 0
      func buy(_ isAllowed: (Int) -> Bool) async {
        let seen = stock
        guard seen > 0, isAllowed(seen) else { return }
        SELL
      }
      /// @always
      func ok() -> Bool { sold <= 1 }
      """
    let sell = "stock = seen - 1; sold += 1"
    let race = shop.replacingOccurrences(of: "SELL", with: "await Task.yield(); \(sell)")
    XCTAssertEqual(try check(race).result.violation?.name, "ok")
    let safe = shop.replacingOccurrences(of: "SELL", with: "\(sell); await Task.yield()")
    XCTAssertEqual(try check(safe).result.status, .success)
    let generic = """
      protocol Price { var cents: Int { get } }
      struct Flat: Price { let cents: Int }
      func pay(_ price: some Price) async { await Task.yield(); n = price.cents }
      """
    XCTAssertEqual(try check(generic, rule: "n != 3").result.violation?.name, "ok")
    XCTAssertEqual(try check(generic, rule: "n < 4").result.status, .success)
  }

  func testAsyncCallsThatTakeOtherArgumentsAreRefusedByName() throws {
    let item = "final class Item { var n = 0; init() {} }\n"
    for (body, reason) in [
      (
        item + "func take(_ i: Item) async { await Task.yield(); n = i.n }",
        "take(_:) can overlap other calls, so it can't be left out, but it takes a Item"
      ),
      ("func run(_ f: [() -> Void]) async { await Task.yield(); f[0]() }", "run(_:)"),
    ] {
      XCTAssertThrowsError(try check(body, rule: "true")) { error in
        XCTAssertTrue("\(error)".contains(reason), "\(error)")
      }
    }
    let beside = try check(
      item + "func take(_ i: Item) { n = 9 }\nfunc rest() async { await Task.yield(); n = 1 }",
      rule: "n < 2")
    XCTAssertEqual(beside.result.status, .success)
    XCTAssertTrue(
      beside.notes.contains {
        $0.hasPrefix("take(_:) takes a Item") && $0.contains("together with async calls")
      }, "\(beside.notes)")
  }

  func testAContractIsCheckedWithClosuresAndConformingTypes() throws {
    let twice = """
      func twice(_ f: (Int) -> Int, _ x: Int) -> Int { BODY }
      /// @contract twice
      func isTwice(_ f: (Int) -> Int, _ x: Int, _ result: Int) -> Bool { result == f(f(x)) }
      """
    let correct = twice.replacingOccurrences(of: "BODY", with: "f(f(x))")
    XCTAssertEqual(try check(correct).result.status, .success)
    let broken = twice.replacingOccurrences(of: "BODY", with: "x == 3 ? f(x) : f(f(x))")
    XCTAssertEqual(try check(broken).result.violation?.name, "isTwice")
    let object = """
      final class Item { var n = 0; init() {} }
      func read(_ i: Item) -> Int { n = i.n; return n }
      /// @contract read
      func isRead(_ i: Item, _ result: Int) -> Bool { result == 0 }
      """
    XCTAssertThrowsError(try check("var n = 0\n" + object)) { error in
      XCTAssertTrue("\(error)".contains("read(_:) has a contract and takes objects"), "\(error)")
    }
  }

  func testAProofCoversOrRefusesTheCallsThatTheCheckerMakes() async throws {
    try requireSolver()
    let grid = """
      protocol Step { var size: Int { get } }
      struct Hop: Step { let size: Int }
      final class Box { var v = 0; init() {} }
      struct Grid {
        private(set) var n = 0
        init() {}
        mutating func add(_ x: Int) { if x > 0 { n += x } }
        CALL
      }
      /// @always
      func isPositive(_ grid: Grid) -> Bool { grid.n >= 0 }
      """
    let setter = "subscript(i: Int) -> Int { get { n } set { if GUARD { n = newValue } } }"
    let correct = try await isTestProved(
      grid.replacingOccurrences(
        of: "CALL", with: setter.replacingOccurrences(of: "GUARD", with: "newValue > 0")))
    XCTAssertTrue(correct)
    let broken = try await isTestProved(
      grid.replacingOccurrences(
        of: "CALL", with: setter.replacingOccurrences(of: "GUARD", with: "true")))
    XCTAssertFalse(broken)
    for (call, name) in [
      ("mutating func run(_ f: (Int) -> Int) { n = f(n) }", "Grid.run(_:)"),
      ("mutating func move(_ s: some Step) { n = s.size }", "Grid.move<A>(_:)"),
      ("mutating func read(_ b: Box) { n = b.v }", "Grid.read(_:)"),
    ] {
      XCTAssertThrowsError(try makeTestProof(grid.replacingOccurrences(of: "CALL", with: call))) {
        XCTAssertTrue("\($0)".contains(name), "\($0)")
      }
    }
  }

  func testAProofOfAStepNamesAGenericFunctionThatItLeavesOut() throws {
    let proof = try makeTestProof(
      """
      struct Count { private(set) var n = 0; init() {}; mutating func up() { n += 1 } }
      func reset<T>(_ count: inout Count, _ t: T) { count = Count() }
      /// @always
      func grows(_ before: Count, _ after: Count) -> Bool { after.n >= before.n }
      """)
    XCTAssertTrue(
      proof.notes.contains("NOT COVERED by this result: reset<A>(_:_:) is generic"),
      "\(proof.notes)")
  }

  func testAnEmptyViewOfADictionaryIsGivenToAnInit() throws {
    for view in ["Keys", "Values"] {
      let source = """
        struct Bag {
          private(set) var count: Int
          init(_ items: Dictionary<Int, Int>.VIEW) { count = items.count }
          mutating func add() { count += 1 }
        }
        /// @always
        func ok(_ bag: Bag) -> Bool { bag.count RULE }
        """.replacingOccurrences(of: "VIEW", with: view)
      let right = try check(source.replacingOccurrences(of: "RULE", with: ">= 0"))
      XCTAssertEqual(right.result.status, .success, view)
      let wrong = try check(source.replacingOccurrences(of: "RULE", with: "!= 0"))
      XCTAssertEqual(wrong.result.violation?.name, "ok", view)
    }
  }

  func testIteratorsAndLazyViewsOfTheLibraryHaveTheirFields() throws {
    let body = """
      func one() {
        var items = CollectionOfOne(3).makeIterator()
        n = items.next() ?? 0
        if items.next() != nil { n = 9 }
      }
      func lazy() { n = [1, 2].lazy.elements.count }
      """
    XCTAssertEqual(try check(body, rule: "n != 9").result.status, .success)
    XCTAssertEqual(try check(body, rule: "n != 3").result.violation?.name, "ok")
    XCTAssertEqual(try check(body, rule: "n != 2").result.violation?.name, "ok")
  }
}
