import Foundation
import XCTest

@testable import TLA

/// Swift computes the first value of a global variable when it is first used. What each program
/// does here is what compiled Swift does with the calls in the same file under scripts/audit-cases.
final class SilLazyGlobalTests: XCTestCase {
  private func withFile<Result>(
    _ source: String, _ name: String = "Program.swift", _ work: (String) throws -> Result
  ) throws -> Result {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("tla-\(UUID())")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { do { try FileManager.default.removeItem(at: folder) } catch { XCTFail("\(error)") } }
    let file = folder.appendingPathComponent(name)
    try Data(source.utf8).write(to: file)
    return try work(file.path)
  }

  private func check(
    _ source: String, trace: String? = nil, name: String = "Program.swift"
  ) throws -> TLA.CheckResult {
    try withFile(source, name) { path in
      var options = TLA.CheckOptions()
      options.trace = trace
      return TLA.check(try TLA.compile(files: [path]), options: options)
    }
  }

  private let clicks = """
    nonisolated(unsafe) private(set) var clicks = 0
    nonisolated(unsafe) private(set) var reported = 0
    let firstSeen: Int = clicks
    func click() { if clicks < 3 { clicks += 1 } }
    func report() { reported = firstSeen }
    /// @always
    func ok() -> Bool { RULE }
    """

  func testValueIsComputedAtTheFirstUse() throws {
    let broken = try check(clicks.replacingOccurrences(of: "RULE", with: "reported != 2"))
    XCTAssertEqual(broken.violation?.name, "ok")
    XCTAssertEqual(broken.violation?.trace.compactMap(\.action).count, 3)
    // The first report decides, whatever is clicked later.
    let source = clicks.replacingOccurrences(of: "RULE", with: "reported <= clicks")
    let result = try check(source)
    XCTAssertEqual(result.status, .success)
    XCTAssertEqual(
      result.notes,
      [
        "computed when a call first uses it: firstSeen. An optimized build is allowed to do this earlier",
        "NOT COVERED by this result: code outside that is the first to use firstSeen",
      ])
  }

  func testTraceShowsTheValueOnceItIsComputed() throws {
    let source = clicks.replacingOccurrences(of: "RULE", with: "clicks < 9")
    let steps = """
      {"clicks":0,"reported":0}
      {"action":"click","state":{"clicks":1,"reported":0SEEN}}
      {"action":"report","state":{"clicks":1,"reported":1,"firstSeen":1}}
      {"action":"click","state":{"clicks":2,"reported":1,"firstSeen":1}}
      """
    let recorded = steps.replacingOccurrences(of: "SEEN", with: "")
    XCTAssertEqual(try check(source, trace: recorded).status, .success)
    let early = try check(
      source, trace: steps.replacingOccurrences(of: "SEEN", with: ",\"firstSeen\":0"))
    XCTAssertEqual(early.status, .traceMismatch)
    XCTAssertEqual(early.mismatch?.step, 1)
    XCTAssertTrue(
      early.mismatch?.message.contains("no value for firstSeen yet") == true,
      early.mismatch?.message ?? "")
  }

  func testCrashIsFoundOnlyWhereTheValueIsUsed() throws {
    let price = """
      nonisolated(unsafe) private(set) var scale = 0
      func configure(_ value: Int) { if value > 0 { scale = value } }
      let unit: Int = 100 / scale
      func price(_ n: Int) -> Int { GUARD n % 7 * unit }
      """
    let guarded = price.replacingOccurrences(of: "GUARD", with: "scale == 0 ? 0 :")
    XCTAssertEqual(try check(guarded).status, .success)
    let early = try check(price.replacingOccurrences(of: "GUARD", with: ""))
    XCTAssertEqual(
      early.failure?.message.contains("Fatal error: Division by zero in price("), true)
  }

  func testInitializerThatChangesTheStateRunsInTheOrderOfUse() throws {
    let source = """
      nonisolated(unsafe) private(set) var issued = 0
      private func next() -> Int { issued += 1; return issued }
      private enum ID { static let cat = next(); static let dog = next() }
      nonisolated(unsafe) private(set) var cat = 0
      nonisolated(unsafe) private(set) var dog = 0
      func pet() { cat = ID.cat }
      func walk() { dog = ID.dog }
      /// @always
      func ok() -> Bool { RULE }
      """
    func name(_ rule: String) throws -> String? {
      try check(source.replacingOccurrences(of: "RULE", with: rule)).violation?.name
    }
    XCTAssertEqual(try name("dog != 1"), "ok")
    XCTAssertEqual(try name("cat != 1"), "ok")
    XCTAssertNil(try name("cat == 0 || cat != dog"))
    XCTAssertEqual(try name("issued > 0"), "ok")
  }

  func testCodeOutsideCanBeTheFirstToUseAValue() throws {
    let source = """
      nonisolated(unsafe) private(set) var issued = 0
      private func next() -> Int { issued += 1; return issued }
      let admin: Int = next()
      func register() { if issued == 1 { _ = next() } }
      /// @always
      func ok() -> Bool { issued < 2 }
      """
    let result = try check(source)
    XCTAssertEqual(result.violation?.trace.count, 3)
    XCTAssertEqual(result.violation?.name, "ok")
    XCTAssertFalse(result.notes.contains { $0.contains("the first to use") }, "\(result.notes)")
    // Private code has to use it itself.
    let hidden = source.replacingOccurrences(of: "let admin", with: "private let admin")
    XCTAssertEqual(try check(hidden).status, .success)
  }

  func testValuesThatNeedEachOtherStopTheProgram() throws {
    let source = """
      let first: Int = second + 1
      let second: Int = first + 1
      nonisolated(unsafe) private(set) var out = 0
      func use() { out = first }
      func rest() { out = 2 }
      """
    XCTAssertEqual(
      try check(source).failure?.message.contains(
        "the first value of a variable needs itself in use()"), true)
  }

  func testWhatIsNotTranslatedIsNamed() throws {
    let unset = """
      struct Pair { var x: Int; var y: Int }
      let pair: Pair = Pair(x: pair.x + 1, y: 2)
      nonisolated(unsafe) private(set) var out = 0
      func use() { out = pair.x }
      func up() { if out < 3 { out += 1 } }
      """
    let result = try check(unset)
    XCTAssertEqual(result.status, .success)
    XCTAssertTrue(
      result.notes.contains(
        "NOT COVERED by this result: use() uses the first value of pair: it reads itself before Swift has set it"
      ), "\(result.notes)")
    let source = clicks.replacingOccurrences(of: "RULE", with: "clicks < 9")
    XCTAssertThrowsError(try check(source, name: "main.swift")) {
      XCTAssertTrue("\($0)".hasPrefix("main.swift declares firstSeen,"), "\($0)")
    }
    let changing = """
      nonisolated(unsafe) private(set) var issued = 0
      private func next() -> Int { issued += 1; return issued }
      private let admin: Int = next()
      func register() { if issued < 3 { _ = next() } }
      /// @always
      func ok() -> Bool { admin > 0 }
      """
    XCTAssertThrowsError(try check(changing)) {
      XCTAssertTrue("\($0)".contains("ok() changes issued"), "\($0)")
    }
  }

  /// The names of the variables that are computed when they are first used.
  private func findLate(_ source: String) throws -> [String] {
    try withFile(source) { path in
      let module = try readSilProgram([path])
      let late = try SilLazyGlobals(module).find(SilLazyGlobals.Answers())
      return module.globals.filter { late.contains($0.symbol) }
        .map { $0.name.components(separatedBy: " in ")[0] }
    }
  }

  func testWhateverReadsAVariableIsComputedLate() throws {
    let source = #"""
      enum Light { case on, off }
      enum Shape: Equatable { case dot, box(Int) }
      struct Pair: Equatable { var x = 0; var y = 0 }
      final class Box { var count = 0 }
      nonisolated(unsafe) var n = 0
      nonisolated(unsafe) var m = 0
      nonisolated(unsafe) var name = "a"
      nonisolated(unsafe) var other = "a"
      nonisolated(unsafe) var opt: Int? = nil
      nonisolated(unsafe) var opt2: Int? = nil
      nonisolated(unsafe) var light = Light.on
      nonisolated(unsafe) var light2 = Light.on
      nonisolated(unsafe) var flag = false
      nonisolated(unsafe) var flag2 = false
      nonisolated(unsafe) var shape = Shape.dot
      nonisolated(unsafe) var pair = Pair()
      nonisolated(unsafe) var pair2 = Pair()
      nonisolated(unsafe) var list: [Int] = []
      nonisolated(unsafe) var list2: [Int] = []
      nonisolated(unsafe) var dict: [String: Int] = [:]
      nonisolated(unsafe) var set: Set<Int> = []
      nonisolated(unsafe) var set2: Set<Int> = []
      nonisolated(unsafe) var box = Box()
      nonisolated(unsafe) var d = 0.5
      nonisolated(unsafe) var d2 = 0.5
      nonisolated(unsafe) var ch: Character = "a"
      nonisolated(unsafe) var ch2: Character = "a"
      let fixed = Box()
      struct Limits { var low = 0; var high = 0 }
      nonisolated(unsafe) var any: Any = 1
      nonisolated(unsafe) var lim = Limits()
      nonisolated(unsafe) var fn: () -> Int = { 1 }
      let fixed2 = Box()
      nonisolated(unsafe) var text: String? = nil
      let v1: Bool = n == 5
      let v2: Bool = name == "a"
      let v3: Bool = opt == nil
      let v4: Bool = light == .on
      let v5: Bool = flag
      let v6: Bool = shape == .dot
      let v7: Bool = pair == Pair()
      let v8: Bool = list == []
      let v9: Bool = list.isEmpty
      let v10: Bool = dict.isEmpty
      let v11: Bool = set.isEmpty
      let v12: Bool = n == m
      let v13: Bool = name == other
      let v14: Bool = opt == opt2
      let v15: Bool = light == light2
      let v16: Bool = flag == flag2
      let v17: Bool = pair == pair2
      let v18: Bool = list == list2
      let v19: Bool = set == set2
      let v20: Bool = d == d2
      let v21: Bool = ch == ch2
      let v22: Int = [n, m].count
      let v23: Int = Set([n, m]).count
      let v24: Bool = n != m
      let v25: Int = [n: 1][m] ?? 0
      let v26: Bool = [n].contains(m)
      let v27: Bool = box === fixed
      let v28: Int? = [n, 3].firstIndex(of: m)
      let v29: Bool = opt != nil
      let v30: Int = opt ?? 7
      let v31: Bool = n < m
      let v32: Bool = n <= m
      let v33: Int = n - m
      let v34: Int = max(n, m) - min(n, m)
      let v35: Bool = name.count == other.count
      let v36: Bool = name.hasPrefix(other)
      let v37: Bool = n ^ m == 0
      let v38: Bool = [name: 1][other] != nil
      let v39: Bool = (n, name) == (m, other)
      let v40: Bool = d <= d2
      let v41: Bool = "\(n)".hasPrefix("5")
      let v42: Bool = "\(n)".isEmpty
      let v43: Bool = String(n) == "5"
      let v44: Bool = fixed.count == n
      let v45: Bool = fixed.count == fixed2.count
      let v46: Bool = any is Int
      let v47: Bool = lim.low == lim.high
      let v48: Int = opt.map { _ in 1 } ?? 0
      let v49: Bool = (opt == nil) == (text == nil)
      let v50: Int = fn()
      let v51: Bool = "\(name)" == "b"
      let v52: Int = [n].count
      let v53: Int = [n: name].count
      let v54: Bool = withUnsafePointer(to: n) { _ in true }
      let v55: Int = { var c = 0; for _ in [n, n] { c += 1 }; return c }()
      let v56: Int = { var c = 0; for x in [n, n] where x == n { c += 1 }; return c }()
      let v57: Bool = fixed === fixed2
      let v58: [Int] = [n]
      let v59: Bool = MemoryLayout.size(ofValue: n) == 8
      let v60: Int = name.isEmpty ? 0 : 0
      """#
    let late = try findLate(source)
    let missing = (1...60).map { "v\($0)" }.filter { !late.contains($0) }
    XCTAssertEqual(missing, [], "\(late)")
  }

  func testCodeThatTheLibraryCallsIsRead() throws {
    let late = try findLate(
      """
      nonisolated(unsafe) var isLoose = false
      struct Word: Hashable {
        var text: String
        static func == (a: Word, b: Word) -> Bool { isLoose || a.text == b.text }
        func hash(into hasher: inout Hasher) { hasher.combine(isLoose ? "" : text) }
      }
      final class Key: Hashable {
        let id: Int
        init(_ id: Int) { self.id = id }
        static func == (a: Key, b: Key) -> Bool { isLoose || a.id == b.id }
        func hash(into hasher: inout Hasher) { hasher.combine(isLoose ? 0 : id) }
      }
      struct Rank: Comparable {
        var value: Int
        static func < (a: Rank, b: Rank) -> Bool { isLoose ? a.value > b.value : a.value < b.value }
      }
      final class Counter { var count = 0; init() {} }
      let counter = Counter()
      let counters = [counter]
      struct Holder { let counter: Counter }
      let holder = Holder(counter: counter)
      let action: () -> Bool = { isLoose }
      let contains: Bool = [Word(text: "a")].contains(Word(text: "b"))
      let equal: Bool = [Word(text: "a")] == [Word(text: "b")]
      let optional: Bool = Optional(Word(text: "a")) == Word(text: "b")
      let words: Int = Set([Word(text: "a"), Word(text: "b")]).count
      let keys: Int = Set([Key(1), Key(2)]).count
      let top: Int = [Rank(value: 1), Rank(value: 2)].max()?.value ?? 0
      let sorted: Int = [Rank(value: 1), Rank(value: 2)].sorted()[0].value
      let called: Bool = action()
      let inObject: Int = counter.count
      let inArray: Int = counters[0].count
      let inStruct: Int = holder.counter.count
      """)
    let values = [
      "contains", "equal", "optional", "words", "keys", "top", "sorted", "called", "inObject",
      "inArray", "inStruct",
    ]
    XCTAssertEqual(values.filter { !late.contains($0) }, [], "\(late)")
    XCTAssertFalse(late.contains("counter"), "\(late)")
  }

  func testWhateverLooksIntoAnObjectIsComputedLate() throws {
    let late = try findLate(
      """
      class Base { var n = 0 }
      final class Gen<T>: Base {}
      final class Ref<T> { var value: T; init(_ value: T) { self.value = value } }
      final class Cache<Key: Hashable, Value> { var items: [Key: Value] = [:] }
      final class Reader<T> { var n = 0; func read() -> Int { n }; func bump() -> Int { n += 1; return n } }
      struct Outer<T> { final class Box { var n = 1 } }
      struct Holder { let ref = Ref(0) }
      enum Choice { case ref(Ref<Int>), none }
      final class Word { var `class` = 0 }
      let gen = Gen<Int>()
      let ref = Ref(0)
      let flag = Ref(false)
      let cache = Cache<String, Int>()
      let reader = Reader<String>()
      let box = Outer<Int>.Box()
      let holder = Holder()
      let maybe: Gen<Int>? = Gen<Int>()
      let list = [Ref(0)]
      let table = ["a": Ref(0)]
      let choice = Choice.ref(Ref(0))
      let word = Word()
      let base: Base = Gen<Int>()
      let any: Any = Ref(0)
      let action: () -> Int = { [ref] in ref.value }
      let v1: Int = gen.n
      let v2: Int = ref.value
      let v3: Int = flag.value ? 1 : 0
      let v4: Int = cache.items.count
      let v5: Int = reader.read()
      let v6: Int = reader.bump()
      let v7: Int = 10 / box.n
      let v8: Int = holder.ref.value
      let v9: Int = maybe!.n
      let v10: Int = list[0].value
      let v11: Int = table["a"]?.value ?? 0
      let v12: Int = { if case .ref(let one) = choice { return one.value }; return 0 }()
      let v13: Int = word.`class`
      let v14: Int = base.n
      let v15: Int = (any as? Ref<Int>)?.value ?? 0
      let v16: Int = action()
      let v17: Int = { box.n += 1; return 0 }()
      let v18: Int = list.map { $0.value }.reduce(0, +)
      let v19: Bool = ref.value == holder.ref.value
      let v20: Int = { let same = gen; return same.n }()
      """)
    let missing = (1...20).map { "v\($0)" }.filter { !late.contains($0) }
    XCTAssertEqual(missing, [], "\(late)")
    // An initializer can do what it likes with objects that it makes itself.
    XCTAssertFalse(
      late.contains { ["gen", "ref", "box", "holder", "list", "cache"].contains($0) }, "\(late)")
  }

  func testWhatRunsThroughAKeyPathOrAProtocolCounts() throws {
    let late = try findLate(
      """
      import Observation
      nonisolated(unsafe) var count = 0
      protocol Shown { var value: Int { get } }
      struct Live: Shown { var value: Int { count } }
      struct Plain: Shown { var value = 1 }
      final class Box { var n = 0; var live: Int { count } }
      @Observable final class Feed { var n = 0; init() { n = count } }
      final class Node { weak var next: Node?; var n = 0 }
      let box = Box()
      let path: KeyPath<Live, Int> = \\.value
      let node = Node()
      let linked: Node = { let made = Node(); made.next = node; return made }()
      let v1: Int = Live()[keyPath: \\.value]
      let v2: [Int] = [Live()].map(\\.value)
      let v3: Int = box[keyPath: \\.n]
      let v4: Int = Live()[keyPath: path]
      let v5: Int = { let shown: any Shown = Live(); return shown.value }()
      let v6: [any Shown] = [Live()]
      let v7: [Int] = v6.map(\\.value)
      let v8 = Feed()
      let v9: Int = linked.next?.n ?? 0
      let v10: Int = { let path: ReferenceWritableKeyPath<Box, Int> = \\.n; box[keyPath: path] = 2; return 0 }()
      """)
    let missing = [1, 2, 3, 4, 5, 7, 8, 9, 10].map { "v\($0)" }.filter { !late.contains($0) }
    XCTAssertEqual(missing, [], "\(late)")
  }

  func testObjectsOfEachUsualKindAreMadeAtTheStart() throws {
    let late = try findLate(
      """
      import Observation
      protocol Shown { var value: Int { get } }
      struct Plain: Shown { var value = 1 }
      @Observable final class Feed { static let shared = Feed(); var posts = [1]; var n = 0 }
      final class Checked { let n: Int; init(_ n: Int) { precondition(n >= 0); self.n = n } }
      final class Node { weak var next: Node?; var shown: any Shown = Plain() }
      actor Bank { var cash = 0 }
      let checked = Checked(3)
      let node = Node()
      let bank = Bank()
      let numbers = Array(0..<3)
      """)
    XCTAssertEqual(late, [])
  }

  func testAnObjectOfAGenericClassIsReadWhenSwiftReadsIt() throws {
    let source = """
      class Base { var n = 0 }
      final class Gen<T>: Base {}
      struct Outer<T> { final class Box { var n = 1 } }
      let fixed = Gen<Int>()
      private let seen: Int = fixed.n
      nonisolated(unsafe) private(set) var got = 0
      func change() { fixed.n = 5 }
      func use() { got = seen }
      /// @always
      func isZero() -> Bool { got == 0 }
      """
    XCTAssertEqual(try check(source).violation?.name, "isZero")
    let crash = """
      struct Outer<T> { final class Box { var n = 1 } }
      let box = Outer<Int>.Box()
      private let seen: Int = 10 / box.n
      func clear() { box.n = 0 }
      func use() -> Int { seen }
      """
    XCTAssertEqual(
      try check(crash).failure?.message.contains("Division by zero in use()"), true)
  }

  func testAValueThatKeepsAnOlderObjectIsComputedLate() throws {
    let source = """
      final class Session { let id: Int; init(_ id: Int) { self.id = id }; static let shared = Session(7) }
      final class API {
        let session: Session
        private(set) var count = 0
        static let shared = API(Session.shared)
        private init(_ session: Session) { self.session = session }
        func hit() { if count < 2 { count += session.id - 6 } }
      }
      private func run() { API.shared.hit() }
      func go() { run() }
      /// @always
      func ok() -> Bool { API.shared.count < 3 && API.shared.session === Session.shared }
      """
    let result = try check(source)
    XCTAssertEqual(result.status, .success)
    XCTAssertTrue(result.notes.contains { $0.contains("first uses it: static API.shared.") })
    let broken = source.replacingOccurrences(of: "count < 3 &&", with: "count < 2 &&")
    XCTAssertEqual(try check(broken).violation?.name, "ok")
  }

  func testNamesOfVariablesDoNotMatter() throws {
    let late = try findLate(
      """
      nonisolated(unsafe) var r = 0
      nonisolated(unsafe) var k = 0
      nonisolated(unsafe) var v = 0
      let doubled: [Int] = [1, 2].map { $0 * 2 }
      let count: Int = doubled.count + Set([1, 1]).count
      """)
    XCTAssertEqual(late, [])
  }

  func testComparisonOfTwoVariablesIsComputedLate() throws {
    let numbers = """
      nonisolated(unsafe) private(set) var left = 0
      nonisolated(unsafe) private(set) var right = 1
      nonisolated(unsafe) private(set) var paid = 0
      private let matched: Bool = left == right
      func level() { right = 0 }
      func pay() { if matched { paid = 1 } }
      /// @always
      func neverPays() -> Bool { paid == 0 }
      """
    XCTAssertEqual(try check(numbers).violation?.name, "neverPays")
    let objects = """
      final class Node { var value = 0 }
      nonisolated(unsafe) private var first = Node()
      nonisolated(unsafe) private var second = Node()
      nonisolated(unsafe) private(set) var got = 0
      private let isSame: Bool = first === second
      func alias() { second = first }
      func use() { got = isSame ? 1 : 0 }
      /// @always
      func isZero() -> Bool { got == 0 }
      """
    XCTAssertEqual(try check(objects).violation?.name, "isZero")
  }

  func testAValueThatNeedsItselfStopsTheProgram() throws {
    let source = """
      nonisolated(unsafe) private(set) var out = 0
      private func peek() -> Int { depth }
      private let depth: Int = peek() + 1
      func read() { out = depth }
      """
    XCTAssertEqual(
      try check(source).failure?.message.contains(
        "the first value of a variable needs itself in read()"), true)
  }

  func testEachWayToReadAVariableCounts() throws {
    let source = """
      enum Mode { case light, dark }
      struct Point: Equatable { var x = 0 }
      final class Node { init() {} }
      nonisolated(unsafe) private(set) var items: [Int] = []
      nonisolated(unsafe) private(set) var ratio = 0.5
      nonisolated(unsafe) private(set) var mode = Mode.light
      nonisolated(unsafe) private(set) var point = Point()
      nonisolated(unsafe) private(set) var name = ""
      nonisolated(unsafe) private(set) var table: [String: Int] = [:]
      nonisolated(unsafe) private(set) var flag = false
      nonisolated(unsafe) private(set) var choice: Int? = nil
      nonisolated(unsafe) private(set) var node = Node()
      let other = Node()
      let first: Bool = READ
      nonisolated(unsafe) private(set) var out = false
      func change() {
        items = [1]; ratio = 1.5; mode = .dark; point.x = 1; name = "a"; table["a"] = 1; flag = true
        choice = 1; node = other
      }
      func use() { out = first }
      """
    for read in [
      "items.isEmpty", "items.count > 5", "ratio > 1", "mode == .dark", "point == Point()",
      "name.isEmpty", "name == \"a\"", "table.isEmpty", "table[\"a\"] == nil", "flag", "!flag",
      "choice == nil", "node === other", "items == [1]", "[1, 2].contains(items.count)",
    ] {
      let notes = try check(source.replacingOccurrences(of: "READ", with: read)).notes
      XCTAssertTrue(
        notes.contains { $0.hasPrefix("computed when a call first uses it: first.") },
        "\(read) \(notes)")
    }
  }

  func testAConstantThatReachesAVariableDoesNotHideIt() throws {
    let source = """
      nonisolated(unsafe) private(set) var clicks = 0
      private func count(_ reads: Bool) -> Int { reads ? clicks : 1 }
      let one: Int = count(false)
      let first: Int = one + clicks
      nonisolated(unsafe) private(set) var out = 0
      func click() { if clicks < 2 { clicks += 1 } }
      func use() { out = first }
      /// @always
      func ok() -> Bool { out < 2 }
      """
    let result = try check(source)
    XCTAssertEqual(result.violation?.name, "ok")
    XCTAssertTrue(result.notes[0].hasPrefix("computed when a call first uses it: one, first."))
  }

  func testValuesThatCanNotTellAreComputedAtTheStart() throws {
    let source = """
      struct Config { let base: Int; let names: [String] }
      enum Limits {
        static let config = Config(base: 3 * 4, names: ["a", "b"].map { $0 + "x" })
        static let top = config.base * 2
        static let table: [Int: String] = [1: "a", 2: "b"]
      }
      final class Session { let id: Int; init(_ id: Int) { self.id = id }; static let shared = Session(7) }
      final class API {
        let session: Session
        private(set) var count = 0
        static let shared = API(Session(7))
        init(_ session: Session) { self.session = session }
        func hit() { if count < 3 { count += 1 } }
      }
      func go() { API.shared.hit() }
      /// @always
      func ok() -> Bool { API.shared.count < Limits.top + Limits.table.count }
      """
    let models = try withFile(source) { try compileSilGroups([$0], calls: nil) }
    XCTAssertFalse(models.contains { $0.module.contains("_isComputed") })
    let result = try check(source)
    XCTAssertEqual(result.status, .success)
    XCTAssertEqual(result.distinctStates, 4)
  }
}
