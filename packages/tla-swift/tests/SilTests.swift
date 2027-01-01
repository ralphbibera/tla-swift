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

  func testKeepsTheCompilerOptionsItRead() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID())")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { do { try FileManager.default.removeItem(at: directory) } catch { XCTFail("\(error)") } }
    let read = try probeSpecializingOptions(in: directory)
    XCTAssertTrue(read.contains("-sil-disable-pass=inline"), "\(read)")
    XCTAssertEqual(try readSpecializingOptions(in: directory), read)
    XCTAssertEqual(try readSpecializingOptions(in: directory), read)
  }

  func testNamesAMissingSwiftCompiler() {
    XCTAssertThrowsError(try runSwiftTool(["tla-no-such-compiler"])) {
      XCTAssertTrue("\($0)".contains("tla-no-such-compiler is not on your PATH"), "\($0)")
    }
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
    let sharpS = source.replacingOccurrences(of: "aZ-7", with: "ß")
      .replacingOccurrences(of: "az-7", with: "ss")
    XCTAssertEqual(try check(sharpS).violation?.name, "valid")
  }

  func testTypedThrow() throws {
    let source = """
      enum Late: Error { case one }
      var n = 0
      func go(_ x: Int) throws(Late) { n = 1; if x == 0 { throw .one }; n = 0 }
      /// @always
      func clean() -> Bool { n == 0 }
      """
    XCTAssertEqual(try check(source).violation?.name, "clean")
    XCTAssertEqual(
      try check(source.replacingOccurrences(of: "n = 1; ", with: "")).status, .success)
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
    XCTAssertThrowsError(
      try check(
        """
        struct P { var id = 1
          subscript(i: Int) -> Int { id + i } }
        var n = 0
        func step() { let path = \\P.[0]; n = P()[keyPath: path] }
        /// @always
        func ruleHolds() -> Bool { return true }
        """)
    ) { error in
      XCTAssertTrue("\(error)".contains("a key path with a subscript"), "\(error)")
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

  func testADefaultArgumentIsAsPublicAsItsFunction() throws {
    let source = """
      nonisolated(unsafe) public private(set) var balance = 0
      /// @public
      public func earn() { if balance < 2 { balance += 1 } }
      public struct Order {
        public init() {}
        ACCESS static func pay(_ n: Int = { balance = -1; return 1 }()) {}
      }
      /// @always
      func isSolvent() -> Bool { balance >= 0 }
      """
    for (access, status) in [("public", CheckStatus.invariantViolation), ("internal", .success)] {
      XCTAssertEqual(
        try check(source.replacingOccurrences(of: "ACCESS", with: access)).status, status, access)
    }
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

  /// Checks that `source` passes, and that it fails when `bug` replaces `code`.
  private func checkBug(_ source: String, _ code: String, _ bug: String, line: UInt = #line) throws
  {
    XCTAssertTrue(source.contains(code), line: line)
    XCTAssertEqual(try check(source, calls: 2).status, .success, line: line)
    let buggy = source.replacingOccurrences(of: code, with: bug)
    XCTAssertEqual(try check(buggy, calls: 2).violation?.name, "valid", line: line)
  }

  private func checkRefusal(_ source: String, _ reason: String, line: UInt = #line) throws {
    let result = try check(source, calls: 2)
    XCTAssertEqual(result.status, .error, line: line)
    let message = result.failure.map { String(describing: $0) } ?? ""
    XCTAssertTrue(message.contains(reason), message, line: line)
  }

  func testSplitsAndJoinsText() throws {
    try checkBug(
      """
      import Foundation
      struct Settings {
        var pairs: [String: String] = [:]
        mutating func read() {
          for line in "a=1\\n b = 2=3\\n\\nbad".split(separator: "\\n") {
            let parts = line.split(separator: "=", maxSplits: 1)
              .map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2 else { continue }
            pairs[parts[0]] = parts[1]
          }
        }
        var text: String { pairs.sorted { $0.key < $1.key }.map { $0.key + $0.value }.joined(separator: ",") }
      }
      /// @always
      func valid(_ s: Settings) -> Bool { s.text.isEmpty || s.text == "a1,b2=3" }
      """, ", maxSplits: 1", "")
  }

  /// Swift passes these by changing the type alone, where an object and an optional one look alike.
  func testFunctionsWhoseTypeDiffersByAnOptional() throws {
    let start = """
      final class Item { let id: Int; init(_ id: Int) { self.id = id } }
      private func drop(_ i: Item?) -> Int { i?.id ?? -1 }
      private func keep(_ i: Item?) -> Bool { (i?.id ?? 0) > 1 }
      private func make(_ n: Int) -> Item { Item(n) }
      private func less(_ a: Item?, _ b: Item?) -> Bool { (a?.id ?? 0) < (b?.id ?? 0) }
      private func same(_ i: Item) -> Item { i }
      private func check(_ i: Item?) throws -> Int { if i?.id == 9 { throw Odd() }; return i?.id ?? 0 }
      private struct Odd: Error {}
      private func run(_ f: (Item) -> Int) -> Int { f(Item(4)) }
      private func runs(_ f: (Item) throws -> Item?) rethrows -> Int { try f(Item(4))?.id ?? 0 }
      private func items() -> [Item] { [Item(3), Item(1), Item(2)] }

      """
    for (setup, rule) in [
      ("", "items().map(drop) == [3, 1, 2]"),
      ("", "items().filter(keep).map { $0.id } == [3, 2]"),
      ("", "items().compactMap(same).count == 3"),
      ("", "[1, 2].compactMap(make).map { $0.id } == [1, 2]"),
      ("let a: [Item?] = [1, 2].map(make)", "a.count == 2 && a[0]?.id == 1"),
      ("", "items().sorted(by: less).map { $0.id } == [1, 2, 3]"),
      ("var a = items(); a.sort(by: less)", "a[0].id == 1"),
      ("var t = 0; func add(_ i: Item?) { t += i?.id ?? 9 }; items().forEach(add)", "t == 6"),
      ("", "run(drop) == 4 && runs(same) == 4"),
      ("", "items().first(where: keep)?.id == 3"),
      ("let f: (Item) -> Int = drop", "f(Item(2)) == 2"),
      ("", "items().max(by: less)?.id == 3 && items().contains(where: keep)"),
      ("var a = items(); a.removeAll(where: keep)", "a.count == 1"),
      ("", "(try? items().map(check)) == [3, 1, 2] && (try? [Item(9)].map(check)) == nil"),
    ] {
      func result(_ answer: String) throws -> CheckResult {
        let body = "\(setup)\n  return \(answer)"
        return try self.check(start + "/// @always\nfunc ok(_ n: Bool) -> Bool {\n  \(body)\n}")
      }
      let right = try result(rule)
      XCTAssertEqual(right.status, .success, "\(rule) \(right.failure?.message ?? "")")
      XCTAssertEqual(try result("!(\(rule))").status, .invariantViolation, rule)
    }
  }

  func testIndexesText() throws {
    let source = """
      struct Reader {
        var text = "ab c"
        var word = ""
        mutating func next() {
          guard let space = text.firstIndex(of: " ") else { return }
          word = String(text[..<space])
          text = String(text[text.index(after: space)...])
        }
      }
      /// @always
      func valid(_ r: Reader) -> Bool { !r.text.contains(" ") || r.word.isEmpty }
      """
    try checkBug(source, "text[text.index(after: space)...]", "text[space...]")
    let bad = source.replacingOccurrences(
      of: "text.index(after: space)", with: "text.index(after: text.endIndex)")
    try checkRefusal(bad, "String index is out of bounds")
    let lines = source.replacingOccurrences(of: "ab c", with: "a\\r\\nb c")
    XCTAssertEqual(try check(lines).status, .success)
  }

  func testReadsNumbersFromText() throws {
    let source = """
      struct Field {
        var value = 0
        mutating func enter(_ digits: Bool) { value = Int(digits ? "-07" : "7up") ?? 1 }
      }
      /// @always
      func valid(_ f: Field) -> Bool { f.value == 0 || f.value == 1 || f.value == -7 }
      """
    try checkBug(source, "?? 1", "?? 2")
  }

  func testComputesFloatingPointNumbers() throws {
    let price = """
      struct Cart {
        var price = 0.7
        mutating func add() { if price < 1 { price += 0.2 } }
      }
      /// @always
      func valid(_ cart: Cart) -> Bool { cart.price <= 1.0999999999999999 }
      """
    try checkBug(price, "<= 1.0999999999999999", "< 1.0999999999999999")
    let ratio = """
      struct Meter {
        var done = 0.0
        var text = ""
        mutating func finish(_ isEmpty: Bool) {
          let share = done / (isEmpty ? 0 : 3)
          text = share.isNaN ? "none" : "\\(share + 0.1)"
        }
      }
      /// @always
      func valid(_ meter: Meter) -> Bool { ["", "none", "0.1"].contains(meter.text) }
      """
    try checkBug(ratio, "? \"none\"", "? \"-\"")
    try checkRefusal(ratio.replacingOccurrences(of: "share.isNaN", with: "share == .nan"), "NaN")
    try checkRefusal(
      """
      struct Marks {
        var seen: Set<Double> = []
        mutating func add(_ isDown: Bool) { seen.insert(isDown ? -0.0 : 0.0) }
      }
      /// @always
      func valid(_ marks: Marks) -> Bool { marks.seen.count < 2 }
      """, "compares a NaN or a negative zero")
  }

  func testReadsEnumsFromText() throws {
    try checkBug(
      """
      enum Role: String { case viewer, admin = "root" }
      struct User {
        var role = Role.viewer
        mutating func load(_ isRoot: Bool) { role = Role(rawValue: isRoot ? "admin" : "viewer") ?? .viewer }
      }
      /// @always
      func valid(_ user: User) -> Bool { user.role == .viewer }
      """, "? \"admin\"", "? \"root\"")
  }

  func testSortsWithClosures() throws {
    let source = """
      struct Score { var name: String; var points: Int }
      struct Board {
        var scores: [Score] = []
        mutating func add() {
          scores = [Score(name: "a", points: 1), Score(name: "b", points: 2), Score(name: "c", points: 2)]
          scores.sort { $0.points > $1.points }
        }
        var best: String? { scores.max { $0.points < $1.points }?.name }
      }
      /// @always
      func valid(_ b: Board) -> Bool { b.scores.isEmpty || b.scores[0].name == "b" && b.best == "b" }
      """
    try checkBug(source, "$0.points > $1.points", "$0.points < $1.points")
    let unordered = source.replacingOccurrences(
      of: "$0.points > $1.points", with: "$0.points >= $1.points")
    try checkRefusal(unordered, "a < that is not an order")
  }

  func testChangesDictionaryEntriesInPlace() throws {
    try checkBug(
      """
      struct Stock {
        var counts: [String: Int] = [:]
        mutating func add(_ item: String) { counts[item, default: 0] += 1 }
        mutating func take(_ item: String) {
          guard let count = counts[item], count > 0 else { return }
          counts[item]! -= 1
          if counts[item] == 0 { counts[item] = nil }
        }
      }
      /// @always
      func valid(_ s: Stock) -> Bool { s.counts.values.allSatisfy { $0 > 0 } }
      """, "if counts[item] == 0 { counts[item] = nil }", "")
  }

  func testRefusesResultsThatDependOnDictionaryOrder() throws {
    let source = """
      struct Poll {
        var votes = ["a": 1, "b": 2]
        var winner = "b"
        mutating func close() { winner = votes.max { $0.value < $1.value }?.key ?? "" }
        mutating func vote() { votes["a", default: 0] += 1 }
      }
      /// @always
      func valid(_ p: Poll) -> Bool { p.winner == "b" }
      """
    try checkRefusal(source, "which of several elements")
    try checkBug(
      source.replacingOccurrences(of: "+= 1", with: "+= 0"), "$0.value < $1.value",
      "$0.value > $1.value")
    let joined = """
      struct Names {
        var text = ""
        mutating func join() { text = Set(["a", "b"]).reduce("") { $0 + $1 } }
      }
      /// @always
      func valid(_ n: Names) -> Bool { n.text != "ab" }
      """
    try checkRefusal(joined, "depends on the order of a set or dictionary")
    let total = joined.replacingOccurrences(of: "$0 + $1", with: "String($0.count + $1.count)")
    XCTAssertEqual(try check(total).status, .success)
  }

  func testMergesAndGroups() throws {
    try checkBug(
      """
      struct Ledger {
        var totals = ["a": 1]
        mutating func merge() { totals.merge(["a": 2, "b": 3]) { $0 + $1 } }
        mutating func group() {
          let groups = Dictionary(grouping: [1, 2, 3]) { $0 > 1 ? "a" : "b" }
          totals = groups.mapValues { $0.reduce(0, +) }
        }
      }
      /// @always
      func valid(_ l: Ledger) -> Bool { l.totals["a", default: 0] != 2 }
      """, "{ $0 + $1 }", "{ $1 }")
  }

  func testClosuresInsideExpressionsStillStopTheProgram() throws {
    let source = """
      struct Prices {
        var all = ["a": 1]
        mutating func check() { _ = all.mapValues { value -> Int in precondition(value > LIMIT); return value } }
      }
      /// @always
      func valid(_ p: Prices) -> Bool { true }
      """
    XCTAssertEqual(try check(source.replacingOccurrences(of: "LIMIT", with: "0")).status, .success)
    try checkRefusal(source.replacingOccurrences(of: "LIMIT", with: "5"), "Swift traps")
  }

  func testCaughtErrorKeepsItsType() throws {
    let source = """
      enum Declined: Error { case low(Int) }
      struct Broken: Error { let code: Int }
      var seen = 0
      private func risky(_ amount: Int) throws {
        if amount > 0 { throw Declined.low(amount) }
        if amount < 0 { throw Broken(code: amount) }
      }
      func attempt(_ amount: Int) {
        do { try risky(amount) } catch Declined.low(let n) { seen = n } catch let error as Broken {
          seen = error.code
        } catch { seen = 100 }
      }
      /// @always
      func known() -> Bool { seen != 100 }
      """
    let result = try check(source)
    XCTAssertEqual(result.status, .success)
    XCTAssertEqual(result.distinctStates, 7)
    let wrong = source.replacingOccurrences(of: "seen != 100", with: "seen != 3")
    XCTAssertEqual(try check(wrong).violation?.name, "known")
  }

  func testNamesOfLibraryFunctionsAreTheSameOnEveryToolchain() {
    let grouping =
      "Dictionary.init<A where B == [A1.Element], A1: Sequence>"
      + "(grouping: A1, by: (A1.Element) throws -> A) throws -> [A : [A1.Element]]"
    let components =
      "(extension in Foundation):StringProtocol.components"
      + "<A where A1: StringProtocol>(separatedBy: A1) -> [String]"
    for (signature, name) in [
      (
        "Swift.Dictionary.init<A, B where B == [A1.Element], A1: Swift.Sequence, B1: Swift.Error>(grouping: __owned A1, by: (A1.Element) throws(B1) -> A) throws(B1) -> [A : [A1.Element]]",
        grouping
      ),
      (
        "Swift.Dictionary.init<A where B == [A1.Element], A1: Swift.Sequence>(grouping: __owned A1, by: (A1.Element) throws -> A) throws -> [A : [A1.Element]]",
        grouping
      ),
      (
        "Swift.Set.filter<A where A1: Swift.Error>((A) throws(A1) -> Swift.Bool) throws(A1) -> Swift.Set<A>",
        "Set.filter((A) throws -> Bool) throws -> Set<A>"
      ),
      (
        "(extension in Foundation):Swift.StringProtocol.components<A where A1: Swift.StringProtocol>(separatedBy: A1) -> [Swift.String]",
        components
      ),
      (
        "(extension in FoundationEssentials):Swift.StringProtocol.components<A where A1: Swift.StringProtocol>(separatedBy: A1) -> [Swift.String]",
        components
      ),
    ] {
      XCTAssertEqual(portableSignature(signature), name)
    }
    XCTAssertNotNil(silPureCalls[grouping])
    XCTAssertNotNil(silStringEffect(components, type: "String", source: "String"))
    let own =
      "(extension in Program):Swift.StringProtocol.contains<A where A1: Swift.StringProtocol>(A1) -> Swift.Bool"
    XCTAssertNil(silStringEffect(portableSignature(own), type: "String", source: "String"))
  }

  func testTriesEveryOrderOfASet() throws {
    let source = """
      struct Picker {
        var last = 0
        mutating func pick() { for number in Set([4, 7, 9]) { last = number } }
      }
      /// @always
      func valid(_ p: Picker) -> Bool { p.last != LAST }
      """
    for last in ["4", "7", "9"] {
      let model = source.replacingOccurrences(of: "LAST", with: last)
      XCTAssertEqual(try check(model, calls: 1).violation?.name, "valid")
    }
    XCTAssertEqual(
      try check(source.replacingOccurrences(of: "LAST", with: "5"), calls: 1).status, .success)
    try checkRefusal(
      """
      struct Budget {
        var left = 3
        mutating func spend() {
          left = 3
          for cost in Set([1, 2]) { precondition(left > 0); left -= cost + 1 }
        }
      }
      /// @always
      func valid(_ b: Budget) -> Bool { true }
      """, "Swift traps")
    XCTAssertThrowsError(
      try check(
        source.replacingOccurrences(of: "LAST", with: "5").replacingOccurrences(
          of: "@always", with: "@eventually")))
  }

  func testStopsAtUnsupportedCodeOnlyWhenACallReachesIt() throws {
    let source = """
      import Foundation
      struct Label {
        var text = "a"
        mutating func change(_ isFancy: Bool) { if isFancy && text == "z" { text = text.capitalized } else { text = "b" } }
        mutating func keep() { text = "NEXT" }
      }
      /// @always
      func valid(_ l: Label) -> Bool { l.text != "RULE" }
      """
    let safe = source.replacingOccurrences(of: "NEXT", with: "c")
    XCTAssertEqual(try check(safe).status, .success)
    XCTAssertEqual(
      try check(safe.replacingOccurrences(of: "RULE", with: "b")).violation?.name, "valid")

    let reaching = source.replacingOccurrences(of: "NEXT", with: "z")
    try checkRefusal(reaching, "what a call reached: Label.change")
    let file = directory.appendingPathComponent("Source.swift")
    let model = try compileSil([file.path], calls: 2)
    var options = CheckOptions(source: .text(model.module), config: .text(model.config))
    options.allowsWideIntegers = true
    options.loadModule = { model.modules[$0] }
    var notes: [String] = []
    let result = try checkSilSearch(
      options, model: model, check: parallelCheck,
      isRestarting: { next, _ in notes = next.notes }, bounded: { _ in })
    XCTAssertEqual(result.status, .success)
    XCTAssertTrue(
      notes.contains { $0.hasPrefix("NOT COVERED") && $0.contains("Label.change") }, "\(notes)")
  }

  func testCallsTheMethodOfTheObjectsOwnClass() throws {
    try checkBug(
      """
      class Fee { func cost(_ n: Int) -> Int { n }; func cost(_ s: String) -> Int { 100 } }
      class Double: Fee { override func cost(_ n: Int) -> Int { super.cost(n) * 2 } }
      struct Bill {
        var total = 0
        mutating func pay(_ isDouble: Bool) { let fee: Fee = isDouble ? Double() : Fee(); total = fee.cost(3) }
      }
      /// @always
      func valid(_ b: Bill) -> Bool { b.total <= 6 }
      """, "super.cost(n) * 2", "super.cost(n) * 3")
  }

  func testComparesTypes() throws {
    try checkBug(
      """
      protocol Shape {}
      struct Square: Shape {}
      struct Circle: Shape {}
      struct Canvas {
        var squares = 0
        mutating func draw(_ isSquare: Bool) {
          let shape: any Shape = isSquare ? Square() : Circle()
          if type(of: shape) == Square.self { squares = 1 } else if squares == 1 { squares = 0 }
        }
        var name: String { squares == 1 ? String(describing: Square.self) : "\\(Circle.self)" }
      }
      /// @always
      func valid(_ c: Canvas) -> Bool { (c.name == "Square") == (c.squares == 1) }
      """, "String(describing: Square.self)", "String(describing: Circle.self)")
  }
}
