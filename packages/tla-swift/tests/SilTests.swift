import XCTest

@testable import TLA

final class SilTests: XCTestCase {
  private var directory = URL(fileURLWithPath: "/")

  override func setUpWithError() throws {
    directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("tla-sil-tests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  }

  override func tearDownWithError() throws {
    try FileManager.default.removeItem(at: directory)
  }

  private func check(_ source: String, calls: Int = 4) throws -> CheckResult {
    let file = directory.appendingPathComponent("Source.swift")
    try source.write(to: file, atomically: true, encoding: .utf8)
    let model = try compileSil([file.path], calls: calls)
    var options = CheckOptions(source: .text(model.module), config: .text(model.config))
    options.allowsWideIntegers = true
    options.loadModule = { model.modules[$0] }
    return try parallelCheck(options)
  }

  func testRefinementChecksInitialStateAndStepsAndAllowsStuttering() throws {
    let spec = directory.appendingPathComponent("Abstract.tla")
    try """
    ---- MODULE Abstract ----
    EXTENDS Naturals
    VARIABLE n
    Init == n = 0
    Next == n' = n + 1
    ====
    """.write(to: spec, atomically: true, encoding: .utf8)
    let source = """
      struct Bank {
        var balance = 0
        var flag = false
        mutating func toggle() { flag.toggle() }
        mutating func add() { if balance < 4 { balance += 1 } }
      }
      struct Snapshot { let n: Int }
      /// @refines Abstract.tla
      func conforms(_ bank: Bank) -> Snapshot { Snapshot(n: bank.balance) }
      """
    let result = try check(source)
    XCTAssertEqual(result.status, .success)
    XCTAssertEqual(result.distinctStates, 10)
    let wrongStep = source.replacingOccurrences(of: "+= 1", with: "+= 2")
    XCTAssertEqual(try check(wrongStep).violation?.trace.count, 2)
    let wrongStart = source.replacingOccurrences(of: "balance = 0", with: "balance = 1")
    XCTAssertEqual(try check(wrongStart).violation?.trace.count, 1)
    try """
    ---- MODULE Abstract ----
    EXTENDS Naturals
    VARIABLE n
    CONSTANT Step
    Begin == n = 0
    Move == n' = n + Step
    Spec == Begin /\\ [][Move]_n
    ====
    """.write(to: spec, atomically: true, encoding: .utf8)
    try "SPECIFICATION Spec\nCONSTANT Step = 2\n".write(
      to: directory.appendingPathComponent("Abstract.cfg"), atomically: true, encoding: .utf8)
    XCTAssertEqual(try check(wrongStep).status, .success)
    XCTAssertEqual(try check(source).violation?.trace.count, 2)
    let missing = source.replacingOccurrences(of: "n:", with: "other:")
    XCTAssertThrowsError(try check(missing)) { error in
      XCTAssertTrue(String(describing: error).contains("fields: n"))
    }
  }

  func testSymmetricEnumWorksWithAndWithoutView() throws {
    let source = """
      /// @symmetric
      enum User { case alice, bob, carol }
      struct Store {
        var current: User?
        mutating func select(_ u: User) { current = u }
      }
      /// @always
      func valid(_ store: Store) -> Bool { true }
      """
    XCTAssertEqual(
      try check(source.replacingOccurrences(of: "/// @symmetric", with: "")).distinctStates, 4)
    XCTAssertEqual(try check(source).distinctStates, 2)
    let view = source + "\n/// @view\nfunc key(_ store: Store) -> User? { store.current }"
    XCTAssertEqual(try check(view).distinctStates, 2)
    let bad = source.replacingOccurrences(of: "{ true }", with: "{ store.current == nil }")
    XCTAssertEqual(try check(bad).violation?.name, "valid")
    let payload = source.replacingOccurrences(of: "case alice", with: "case alice(Int)")
    XCTAssertThrowsError(try check(payload)) { error in
      XCTAssertTrue(String(describing: error).contains("no payloads"))
    }
  }

  func testViewMergesEquivalentStatesAndChecksNewKeys() throws {
    let source = """
      struct Meter {
        var timestamp = 0
        var on = false
        mutating func tick() { timestamp += 1; on.toggle() }
      }
      /// @view
      func active(_ meter: Meter) -> Bool { meter.on }
      /// @always
      func valid(_ meter: Meter) -> Bool { meter.on || !meter.on }
      """
    let result = try check(source)
    XCTAssertEqual(result.status, .success)
    XCTAssertEqual(result.distinctStates, 2)
    let bad = source.replacingOccurrences(of: "meter.on || !meter.on", with: "!meter.on")
    XCTAssertEqual(try check(bad).violation?.name, "valid")
    let duplicate = source + "\n/// @view\nfunc second(_ m: Meter) -> Bool { m.on }"
    XCTAssertThrowsError(try check(duplicate)) { error in
      XCTAssertTrue(String(describing: error).contains("only one @view"))
    }
    let mutating = source.replacingOccurrences(
      of: "active(_ meter: Meter)", with: "active(_ meter: inout Meter)")
    XCTAssertThrowsError(try check(mutating)) { error in
      XCTAssertTrue(String(describing: error).contains("inout"))
    }
  }

  func testTraceFollowsCompiledSwiftActions() throws {
    let source = directory.appendingPathComponent("Counter.swift")
    try """
    struct Counter {
      var count = 0
      mutating func bump() { count += 1 }
    }
    /// @always
    func safe(_ counter: Counter) -> Bool { counter.count < 2 }
    """.write(to: source, atomically: true, encoding: .utf8)
    let trace = directory.appendingPathComponent("calls.json")
    try #"[{},{"action":"bump"},{"action":"bump"}]"#.write(
      to: trace, atomically: true, encoding: .utf8)
    let java = JavaProperties(systemProperties: OrderedMap(), libraries: [directory.path])
    XCTAssertEqual(try checkSpecs([source.path, "--trace", trace.path], java), 12)
  }

  func testSplitKeepsBracketsAndQuotesWhole() {
    XCTAssertEqual(
      silSplit("%1 : $(A, B), \"a, b\", $Dictionary<K, V>, (C) -> D"),
      ["%1 : $(A, B)", "\"a, b\"", "$Dictionary<K, V>", "(C) -> D"])
    XCTAssertEqual(silValues("%12, \"%3\", %4 : $T"), [12, 4])
  }

  func testReadsTheNameOfALibraryFunctionWhereItIsUsed() throws {
    let module = try parseSil(
      """
      sil_stage canonical
      // step()
      sil @step : $@convention(thin) () -> () {
      bb0:
        // function_ref StringProtocol.capitalized.getter
        %0 = function_ref @other : $@convention(thin) () -> ()
        %1 = function_ref @unnamed : $@convention(thin) () -> ()
      }
      """)
    XCTAssertEqual(module.externalNames, ["@other": "StringProtocol.capitalized.getter"])
  }

  func testCasesOnOneLineAreSeparate() throws {
    let module = try parseSil("sil_stage canonical\nenum Phase {\n  case a, b(Int), c\n}\n")
    XCTAssertEqual(module.nominals["Phase"]?.cases.map(\.name), ["a", "b", "c"])
  }

  func testTypeInRuleIsTheStateAndTokensComeFromEarlierCalls() throws {
    let source = """
      struct Form {
        struct Token { fileprivate let id: Int }
        private var next = 0
        private(set) var failed = 0
        mutating func begin() -> Token { next += 1; return Token(id: next) }
        mutating func fail(_ token: Token) { failed = token.id }
      }
      /// @always
      func ruleHolds(_ form: Form) -> Bool { return form.failed < 2 }
      """
    let result = try check(source)
    XCTAssertEqual(result.violation?.name, "ruleHolds")
    XCTAssertEqual(result.violation?.trace.count, 4)
    XCTAssertEqual(
      try check(source.replacingOccurrences(of: "< 2", with: "< 9")).status, .success)
  }

  func testFixedWidthLoopsClassesAndArraysMatchSwift() throws {
    let source = """
      final class Box { var value = 0 }
      var byte: UInt8 = 200
      var total = 0
      var items: [Int] = [1, 2]
      var box = Box()
      func step() {
        if total != 0 { return }
        byte = byte &+ 100
        for item in items { items.append(item) }
        for index in 0..<3 { total += index }
        let same = box
        same.value = items.count
      }
      /// @always
      func ruleHolds() -> Bool { return !(byte == 44 && total == 3 && box.value == 4) }
      """
    XCTAssertEqual(try check(source).violation?.name, "ruleHolds")
  }

  func testStringCaseMapping() throws {
    let source = """
      var text = "aZ-7"
      func step() { text = text.uppercased().lowercased() }
      /// @always
      func valid() -> Bool { text != "az-7" }
      """
    XCTAssertEqual(try check(source).violation?.name, "valid")
    let uppercase = source.replacingOccurrences(of: ".lowercased()", with: "")
      .replacingOccurrences(of: "az-7", with: "AZ-7")
    XCTAssertEqual(try check(uppercase).violation?.name, "valid")
    let nonASCII = source.replacingOccurrences(of: "aZ-7", with: "ß")
    XCTAssertEqual(try check(nonASCII).status, .error)
  }

  func testTrapFailsAndUnknownLibraryCallIsNamed() throws {
    let result = try check(
      """
      var items: [Int] = [1]
      func step() { items[0] = items[3] }
      /// @always
      func ruleHolds() -> Bool { return true }
      """)
    XCTAssertEqual(result.status, .error)
    XCTAssertThrowsError(
      try check(
        """
        import Foundation
        var text = "a"
        func step() { text = text.capitalized }
        /// @always
        func ruleHolds() -> Bool { return true }
        """)
    ) { error in
      XCTAssertTrue("\(error)".contains("capitalized"), "\(error)")
    }
  }

  func testKeyPathThatCanNotBeFollowedIsRefused() throws {
    for (path, message) in [("\\P.same?.id", "optional_chain"), ("\\P.[0]", "gettable_property")] {
      XCTAssertThrowsError(
        try check(
          """
          struct P { var id = 1
            var same: P? { self }
            subscript(i: Int) -> Int { id + i } }
          var n = 0
          func step() { let path = \(path); n = P()[keyPath: path]\(path.contains("?") ? " ?? 0" : "") }
          /// @always
          func ruleHolds() -> Bool { return true }
          """)
      ) { error in
        XCTAssertTrue("\(error)".contains("a key path with \(message)"), "\(error)")
      }
    }
  }

  func testOnlyFieldsThatOutsideCodeCanSetAreReported() throws {
    let source = """
      struct Form {
        private(set) var hidden = 0
        var open = 0
        mutating func step() { hidden = 1 }
      }
      /// @always
      func ruleHolds(_ form: Form) -> Bool { return form.hidden < 2 }
      """
    let file = directory.appendingPathComponent("Source.swift")
    try source.write(to: file, atomically: true, encoding: .utf8)
    let notes = try compileSil([file.path], calls: 3).notes.joined(separator: "\n")
    XCTAssertTrue(notes.contains("code outside that sets open directly"), notes)
  }

  func testRuleWithTwoStatesComparesBeforeAndAfter() throws {
    let source = """
      struct Clock {
        private(set) var time = 0
        mutating func set(_ value: Int) { if value >= time { time = value } }
      }
      /// @always
      func ruleHolds(_ before: Clock, _ after: Clock) -> Bool { return after.time >= before.time }
      """
    XCTAssertEqual(try check(source).status, .success)
    let broken = try check(
      source.replacingOccurrences(of: "if value >= time { time = value }", with: "time = value"))
    XCTAssertEqual(broken.violation?.name, "ruleHolds")
  }

  func testSampleValuesMayUseArraysAndCancelledTasks() throws {
    let source = """
      enum Seat: CaseIterable { case one, two }
      struct Member {
        let seat: Seat
        init(index: Int) { seat = index < 0 ? Seat.allCases[0] : Seat.allCases[1] }
      }
      struct Room {
        private(set) var last: Member?
        private var work: Task<Void, Never>?
        init() {}
        mutating func join(_ member: Member) { work?.cancel(); work = nil; last = member }
      }
      /// @always
      func ruleHolds(_ room: Room) -> Bool { return room.last?.seat != .two }
      """
    XCTAssertEqual(try check(source).violation?.name, "ruleHolds")
  }

  func testSampleOfACaseWithOneLabeledValueCanBeRead() throws {
    let source = """
      enum Notice { case locked(garden: Int), failed(Int) }
      struct Board {
        private(set) var last = 0
        mutating func show(_ notice: Notice) {
          switch notice {
          case .locked(let garden): last = garden
          case .failed(let code): last = code + 10
          }
        }
      }
      /// @always
      func ruleHolds(_ board: Board) -> Bool { return board.last != LAST }
      """
    XCTAssertEqual(
      try check(source.replacingOccurrences(of: "LAST", with: "2")).violation?.name, "ruleHolds")
    XCTAssertEqual(
      try check(source.replacingOccurrences(of: "LAST", with: "12")).violation?.name, "ruleHolds")
  }

  func testPublicTagCallsOnlyThePublicFunctions() throws {
    let source = """
      public struct Queue<Element> {
        var items: [Element] = []
        public init() {}
        internal init(items: [Element]) { self.items = items }
        public mutating func push(_ item: Element) { items = [item] }
        mutating func force(_ item: Element) { items = [item, item] }
      }
      /// @always
      /// TAG
      func ruleHolds(_ queue: Queue<Int>) -> Bool { return queue.items.count < 2 }
      """
    XCTAssertEqual(try check(source).violation?.name, "ruleHolds")
    XCTAssertEqual(
      try check(source.replacingOccurrences(of: "TAG", with: "@public")).status, .success)
  }

  func testPrintedTextIsIgnored() throws {
    let source = """
      var n: Int = 0
      func step() { if n < 3 { print("n is", n, "é"); n += 1 } }
      /// @always
      func ruleHolds() -> Bool { return n < 1 }
      """
    XCTAssertEqual(try check(source).violation?.name, "ruleHolds")
  }
}
