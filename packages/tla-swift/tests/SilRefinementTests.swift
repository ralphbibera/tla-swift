import XCTest

@testable import TLA

final class SilRefinementTests: XCTestCase {
  private var directory = URL(fileURLWithPath: "/")

  private let abstract = """
    struct Abstract {
      var count = 0
      mutating func increment() { count += 1 }
    }
    """
  private let detailed = """
    struct Detailed {
      var count = 0
      var isReady = false
      mutating func prepare() { isReady = true }
      mutating func finish() {
        guard isReady, count < 4 else { return }
        count += 1
        isReady = false
      }
    }
    /// @refines Abstract.swift
    func conforms(_ detailed: Detailed) -> Abstract { Abstract(count: detailed.count) }
    """

  override func setUpWithError() throws {
    directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("tla-refinement-tests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  }

  override func tearDownWithError() throws {
    try FileManager.default.removeItem(at: directory)
  }

  private func compile(_ source: String, _ abstract: String) throws -> SilModel {
    let file = directory.appendingPathComponent("Detailed.swift")
    try source.write(to: file, atomically: true, encoding: .utf8)
    try abstract.write(
      to: directory.appendingPathComponent("Abstract.swift"), atomically: true, encoding: .utf8)
    return try compileSil([file.path], calls: 4)
  }

  private func check(_ source: String, _ abstract: String) throws -> CheckResult {
    let model = try compile(source, abstract)
    var options = CheckOptions(source: .text(model.module), config: .text(model.config))
    options.allowsWideIntegers = true
    options.loadModule = { model.modules[$0] }
    return try parallelCheck(options)
  }

  private func assertRefused(
    _ source: String, _ abstract: String, _ reason: String, line: UInt = #line
  ) {
    XCTAssertThrowsError(try compile(source, abstract), line: line) { error in
      XCTAssertTrue(error is SilError, "\(error)", line: line)
      XCTAssertTrue(String(describing: error).contains(reason), "\(error)", line: line)
    }
  }

  func testCorrectProgramPassesAndMayLeaveTheAbstractStateUnchanged() throws {
    let result = try check(detailed, abstract)
    XCTAssertEqual(result.status, .success)
    XCTAssertEqual(result.distinctStates, 10)
    let notes = try compile(detailed, abstract).notes
    XCTAssertTrue(notes.contains("actions of Abstract: Abstract.increment()"), "\(notes)")
  }

  func testStepThatSkipsAnAbstractStateFailsWithATrace() throws {
    let result = try check(
      detailed.replacingOccurrences(of: "count += 1", with: "count += 2"), abstract)
    let violation = try XCTUnwrap(result.violation)
    XCTAssertEqual(violation.name, "conforms")
    XCTAssertEqual(violation.trace.count, 3)
    let calls = violation.trace.compactMap(\.action)
    XCTAssertEqual(calls, ["prepare", "finish"])
  }

  func testWrongInitialStateFails() throws {
    let result = try check(
      detailed.replacingOccurrences(of: "count = 0", with: "count = 1"), abstract)
    XCTAssertEqual(result.violation?.trace.count, 1)
    XCTAssertEqual(result.violation?.name, "conforms_init")
  }

  func testOneOfSeveralInitialStatesIsWrong() throws {
    let source = """
      struct Detailed {
        var count: Int
        init(isLate: Bool) { count = isLate ? 1 : 0 }
        mutating func finish() { if count < 4 { count += 1 } }
      }
      /// @refines Abstract.swift
      func conforms(_ detailed: Detailed) -> Abstract { Abstract(count: detailed.count) }
      """
    XCTAssertEqual(try check(source, abstract).violation?.name, "conforms_init")
  }

  func testWrongInitialStateFailsWhenOnlyBoolsCanDiffer() throws {
    let result = try check(
      """
      struct Detailed { var isOn = true; mutating func flip() { isOn.toggle() } }
      /// @refines Abstract.swift
      func conforms(_ detailed: Detailed) -> Abstract { Abstract(isOn: detailed.isOn) }
      """,
      "struct Abstract { var isOn = false; mutating func flip() { isOn.toggle() } }")
    XCTAssertEqual(result.violation?.trace.count, 1)
  }

  func testEveryBoundedAbstractArgumentIsTried() throws {
    let source = """
      struct Detailed {
        var total = 0
        var flags = [false, false]
        /// @values(150)
        mutating func add(_ amount: Int) { if total == 0 { total += amount; flags = [true, true] } }
      }
      /// @refines Abstract.swift
      func conforms(_ detailed: Detailed) -> Abstract {
        Abstract(total: detailed.total, flags: detailed.flags)
      }
      """
    let abstract = """
      struct Abstract {
        var total = 0
        var flags = [false, false]
        /// @range(amount: 0...3000)
        /// @maxLength(new: 2)
        mutating func add(amount: Int, new: [Bool]) { total += amount; flags = new }
      }
      """
    XCTAssertEqual(try check(source, abstract).status, .success)
    let narrow = abstract.replacingOccurrences(of: "0...3000", with: "0...149")
    XCTAssertEqual(try check(source, narrow).violation?.trace.count, 2)
  }

  func testSampledArgumentsAreRefused() {
    for (parameter, type) in [
      ("Int", "Int"), ("String", "String"), ("Item", "Item"), ("[Bool]", "Array<Bool>"),
    ] {
      assertRefused(
        detailed,
        """
        struct Item { let id: Int }
        struct Abstract {
          var count = 0
          mutating func set(_ value: \(parameter)) { count += 1 }
        }
        """, "Abstract.set(_:) takes a \(type), and trying only some values")
    }
    assertRefused(
      detailed,
      """
      struct Abstract {
        var count = 0
        /// @range(0...1)
        mutating func set(_ values: [Int]) { count += values.count }
      }
      """, "takes a Array<Int>, and trying only some values")
  }

  func testAbstractPreconditionsForbidSteps() throws {
    let guarded = abstract.replacingOccurrences(
      of: "{ count += 1 }", with: "{ precondition(count < 2); count += 1 }")
    XCTAssertEqual(try check(detailed, guarded).violation?.trace.count, 7)
  }

  func testAbstractCrashNamesTheAbstractProgram() throws {
    let crashing = abstract.replacingOccurrences(
      of: "{ count += 1 }", with: "{ let limits = [1]; count += limits[count] }")
    let result = try check(detailed, crashing)
    XCTAssertNotEqual(result.status, .success)
    XCTAssertTrue(
      result.failure?.message.contains("Swift traps in Abstract") == true, "\(result)")
  }

  func testAbstractProgramCanReadConstants() throws {
    let constant = """
      let step = 1
      struct Abstract {
        static let limit = 4
        var count = 0
        mutating func increment() { if count < Abstract.limit { count += step } }
      }
      """
    XCTAssertEqual(try check(detailed, constant).status, .success)
    XCTAssertEqual(
      try check(detailed, constant.replacingOccurrences(of: "limit = 4", with: "limit = 3"))
        .violation?.trace.count, 9)
    assertRefused(
      detailed, constant.replacingOccurrences(of: "let step", with: "nonisolated(unsafe) var step"),
      "uses a global variable")
  }

  func testMappingThatTrapsFails() throws {
    for crash in [
      #"fatalError("no")"#, "precondition(detailed.count < 0)", "_ = [1][detailed.count + 1]",
    ] {
      let source = detailed.replacingOccurrences(
        of: "{ Abstract(count: detailed.count) }", with: "{ \(crash); return Abstract(count: 0) }")
      let result = try check(source, abstract)
      XCTAssertNotEqual(result.status, .success, crash)
      XCTAssertNotNil(result.failure, crash)
    }
  }

  func testUnusableMappingsAreRefused() {
    func mapping(_ replacement: String) -> String {
      detailed.replacingOccurrences(of: ") -> Abstract {", with: ") \(replacement) {")
    }
    assertRefused(mapping("throws -> Abstract"), abstract, "without throwing")
    assertRefused(mapping("async -> Abstract"), abstract, "synchronously")
    assertRefused(
      detailed.replacingOccurrences(
        of: "-> Abstract { Abstract(count: detailed.count) }", with: "-> Int { detailed.count }"),
      abstract, "returns Int, which this file doesn't declare")
    assertRefused(
      detailed.replacingOccurrences(
        of: "-> Abstract { Abstract(count: detailed.count) }", with: "-> Detailed { detailed }"),
      abstract, "needs a mapping to another type")
    assertRefused(
      detailed.replacingOccurrences(of: "(_ detailed: Detailed)", with: "()")
        .replacingOccurrences(of: "count: detailed.count", with: "count: 0"),
      abstract, "needs a synchronous mapping from a struct or enum")
    assertRefused(
      detailed.replacingOccurrences(
        of: "func conforms(_ detailed: Detailed) -> Abstract { Abstract(count: detailed.count) }",
        with: ""),
      abstract, "must be above a function")
  }

  func testUnusableTargetsAreRefused() {
    assertRefused(
      detailed.replacingOccurrences(of: "Abstract.swift", with: "Missing.swift"), abstract,
      "readable .tla or .swift file")
    assertRefused(
      detailed.replacingOccurrences(of: "Abstract.swift", with: "Detailed.swift"), abstract,
      "already being checked")
    assertRefused(
      detailed,
      abstract + """

        /// @refines Detailed.swift
        func back(_ abstract: Abstract) -> Detailed { Detailed() }
        """, "already being checked")
  }

  func testAbstractProgramsWithoutKnownStepsAreRefused() {
    let cases = [
      (
        "struct Abstract { var count: Int; mutating func add() { count += 1 } }",
        "needs an init that sets its first value"
      ),
      (
        "struct Abstract { private(set) var count = 0 }",
        "has no function that changes it"
      ),
      ("struct Abstract { var count = 0 }", "has no function that changes it"),
      (
        "struct Abstract { var count = 0; mutating func add() async { count += 1 } }",
        "Abstract.add() is async"
      ),
      (
        "final class Abstract { var count: Int; init(count: Int) { self.count = count } }",
        "must be a struct or an enum"
      ),
      (
        "struct Abstract { var count = 0; mutating func add<T>(_ value: T) { count += 1 } }",
        "Abstract.add<A>(_:) is generic"
      ),
      (
        """
        struct Abstract {
          var count: Int
          init(count: Int) { self.count = count }
          mutating func add() { count += 1 }
        }
        """, "make this init private"
      ),
      (
        """
        struct Abstract { var count = 0; mutating func add() { count += 1 } }
        /// @constraint
        func small(_ abstract: Abstract) -> Bool { abstract.count < 1 }
        """, "@constraint in an abstract program"
      ),
      (
        """
        struct Abstract {
          var count = 0
          /// @fair
          mutating func add() { count += 1 }
        }
        """, "@fair and @strongFair in an abstract program"
      ),
      (
        """
        struct Abstract { var count = 0; mutating func add() { count += 1 } }
        /// @always
        func conforms(_ abstract: Abstract) -> Bool { true }
        """, "the rule conforms is also declared in Abstract.swift"
      ),
    ]
    for (source, reason) in cases { assertRefused(detailed, source, reason) }
  }

  func testAbstractEnumNeedsAFirstValue() throws {
    let source = """
      struct Detailed {
        var stage = 0
        mutating func advance() { if stage < 2 { stage += 1 } }
      }
      /// @refines Abstract.swift
      func conforms(_ detailed: Detailed) -> Abstract { detailed.stage == 2 ? .done : .waiting }
      """
    let light = """
      enum Abstract {
        case waiting, done
        mutating func finish() { self = .done }
      }
      """
    assertRefused(source, light, "needs an init that sets its first value")
    let started = light.replacingOccurrences(
      of: "  mutating", with: "  init() { self = .waiting }\n  mutating")
    XCTAssertEqual(try check(source, started).status, .success)
    let wrong = source.replacingOccurrences(of: "stage = 0", with: "stage = 2")
    XCTAssertEqual(try check(wrong, started).violation?.trace.count, 1)
  }

  func testAbstractProgramCanRefineAnotherOne() throws {
    try """
    struct Top { var isPositive = false; mutating func grow() { isPositive = true } }
    """.write(
      to: directory.appendingPathComponent("Top.swift"), atomically: true, encoding: .utf8)
    let middle =
      abstract + """

        /// @refines Top.swift
        func grows(_ abstract: Abstract) -> Top { Top(isPositive: abstract.count > 0) }
        """
    XCTAssertEqual(try check(detailed, middle).status, .success)
    let notes = try compile(detailed, middle).notes.joined(separator: "\n")
    XCTAssertTrue(notes.contains("NOT COVERED by this result: the rules in Abstract.swift"), notes)
  }

  func testExamples() throws {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    for (name, length) in [("Bank", nil), ("SplitBank", 3)] as [(String, Int?)] {
      let file = root.appendingPathComponent("examples/refinement/\(name).swift")
      let model = try compileSil([file.path], calls: 6)
      var options = CheckOptions(source: .text(model.module), config: .text(model.config))
      options.allowsWideIntegers = true
      options.loadModule = { model.modules[$0] }
      XCTAssertEqual(try parallelCheck(options).violation?.trace.count, length, name)
    }
  }

  func testAFunctionThatTakesTheStateInoutMustFollowTheAbstractProgram() throws {
    let source = """
      struct Detailed {
        private(set) var count = 0
        init() {}
        mutating func add() { if count < 4 { count += 1 } }
      }
      func skip(_ detailed: inout Detailed) { BODY }
      /// @refines Abstract.swift
      func conforms(_ detailed: Detailed) -> Abstract { Abstract(count: detailed.count) }
      """
    let correct = source.replacingOccurrences(of: "BODY", with: "detailed.add()")
    XCTAssertEqual(try check(correct, abstract).status, .success)
    let broken = source.replacingOccurrences(of: "BODY", with: "detailed.add(); detailed.add()")
    XCTAssertEqual(try check(broken, abstract).violation?.name, "conforms")
  }
}
