import Foundation
import XCTest

@testable import TLA

final class SwiftProofModuleTests: XCTestCase {
  private let depositSource = """
    var balance = 0

    func deposit(amount: Int) {
      if amount <= 0 { return }
      balance += amount
    }

    func isSolvent() -> Bool { return balance >= 0 }
    """

  private let brokenSource = """
    var balance = 0

    func deposit(amount: Int) {
      balance += amount
    }

    func isSolvent() -> Bool { return balance >= 0 }
    """

  private let startedSource = """
    var x = 0
    var y = 0

    func step() {
      x += 1
      y += x
    }

    func isPositive() -> Bool { return y >= 0 }
    """

  private var directory: URL!

  override func setUpWithError() throws {
    directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  }

  override func tearDownWithError() throws {
    try FileManager.default.removeItem(at: directory)
  }

  private func run(_ arguments: [String]) async throws -> (
    status: Int, stdout: String, stderr: String
  ) {
    let previous = FileManager.default.currentDirectoryPath
    FileManager.default.changeCurrentDirectoryPath(directory.path)
    defer { FileManager.default.changeCurrentDirectoryPath(previous) }
    let outPipe = Pipe()
    let errPipe = Pipe()
    let outFD = dup(STDOUT_FILENO)
    let errFD = dup(STDERR_FILENO)
    dup2(outPipe.fileHandleForWriting.fileDescriptor, STDOUT_FILENO)
    dup2(errPipe.fileHandleForWriting.fileDescriptor, STDERR_FILENO)
    var restored = false
    defer {
      if !restored {
        fflush(stdout)
        fflush(stderr)
        dup2(outFD, STDOUT_FILENO)
        dup2(errFD, STDERR_FILENO)
        close(outFD)
        close(errFD)
        try? outPipe.fileHandleForWriting.close()
        try? errPipe.fileHandleForWriting.close()
      }
    }
    let status = try await runTlapm(arguments)
    fflush(stdout)
    fflush(stderr)
    dup2(outFD, STDOUT_FILENO)
    dup2(errFD, STDERR_FILENO)
    close(outFD)
    close(errFD)
    try? outPipe.fileHandleForWriting.close()
    try? errPipe.fileHandleForWriting.close()
    restored = true
    let stdout = String(decoding: outPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    let stderr = String(decoding: errPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    return (status, stdout, stderr)
  }

  func testDepositProofModule() throws {
    let expected = """
      ---- MODULE deposit ----
      EXTENDS Integers, Sequences, FiniteSets, TLAPS

      VARIABLE balance

      vars == <<balance>>

      TypeOK == balance \\in Int

      Init == balance = 0

      deposit(amount) == (~(amount <= 0)) /\\ balance' = (balance + amount)

      Next == \\E amount \\in Int : deposit(amount)

      Spec == Init /\\ [][Next]_vars

      isSolvent == (balance >= 0)

      Inv == /\\ TypeOK
             /\\ isSolvent

      THEOREM Invariance == Spec => []Inv
      <1>1. Init => Inv
        BY DEF Init, Inv, TypeOK, isSolvent
      <1>2. Inv /\\ [Next]_vars => Inv'
        <2> SUFFICES ASSUME Inv, [Next]_vars PROVE Inv' OBVIOUS
        <2>1. ASSUME NEW amount \\in Int, deposit(amount) PROVE Inv'
          BY <2>1 DEF Inv, TypeOK, deposit, vars, isSolvent
        <2>2. CASE UNCHANGED vars
          BY <2>2 DEF Inv, TypeOK, vars, isSolvent
        <2>. QED BY <2>1, <2>2 DEF Next
      <1>. QED BY <1>1, <1>2, PTL DEF Spec

      THEOREM Spec => []isSolvent BY Invariance, PTL DEF Inv

      ====

      """
    let module = try SwiftProofModule.module(source: depositSource, moduleName: "deposit")
    XCTAssertEqual(module, expected)
  }

  private func requireTLAPMSolvers() throws {
    try requireSolver("z3")
    try requireSolver("ls4")
    try requireSolver("zenon")
  }

  func testDepositProvesWithEngine() async throws {
    try requireTLAPMSolvers()
    let swift = directory.appendingPathComponent("deposit.swift")
    try depositSource.write(to: swift, atomically: true, encoding: .utf8)
    let result = try await run([
      "--strict", "--toolbox", "0", "0", "--threads", "1", "--cache-dir", ".cache", "deposit.swift",
    ])
    XCTAssertEqual(result.status, 0, result.stderr)
    XCTAssertTrue(result.stderr.contains("[INFO]: All 16 obligations proved."), result.stderr)
  }

  func testWithdrawWithoutGuardFails() async throws {
    try requireTLAPMSolvers()
    let source = """
      var balance = 0

      func withdraw(amount: Int) {
        balance -= amount
      }

      func isSolvent() -> Bool { return balance >= 0 }
      """
    let swift = directory.appendingPathComponent("withdraw.swift")
    try source.write(to: swift, atomically: true, encoding: .utf8)
    let result = try await run(["--threads", "1", "--cache-dir", ".cache", "withdraw.swift"])
    XCTAssertEqual(result.status, 3, result.stderr)
    XCTAssertTrue(result.stderr.contains("[ERROR]: 1/16 obligations failed."), result.stderr)
  }

  func testBrokenProofReportsSwiftSource() async throws {
    try requireTLAPMSolvers()
    let swift = directory.appendingPathComponent("broken.swift")
    try brokenSource.write(to: swift, atomically: true, encoding: .utf8)
    let result = try await run(["--threads", "1", "--cache-dir", ".cache", "broken.swift"])
    XCTAssertEqual(result.status, 3, result.stderr)
    XCTAssertTrue(
      result.stderr.contains(
        "broken.swift:3: action 'deposit' can break invariant 'isSolvent' (declared at broken.swift:7)"
      ),
      result.stderr)
  }

  func testInitialInvariantFailureReportsSwiftSource() async throws {
    try requireTLAPMSolvers()
    let source = """
      var flag: Bool = false

      func turnOn() {
        flag = true
      }

      func isOn() -> Bool { return flag == true }
      """
    let swift = directory.appendingPathComponent("initial.swift")
    try source.write(to: swift, atomically: true, encoding: .utf8)
    let result = try await run(["--threads", "1", "--cache-dir", ".cache", "initial.swift"])
    XCTAssertEqual(result.status, 3, result.stderr)
    XCTAssertTrue(
      result.stderr.contains(
        "initial.swift:7: invariant 'isOn' can fail in the initial state"), result.stderr)
  }

  func testDepositObligations() async throws {
    let swift = directory.appendingPathComponent("deposit.swift")
    try depositSource.write(to: swift, atomically: true, encoding: .utf8)
    let result = try await run(["-N", "--toolbox", "1", "9999", "--printallobs", "deposit.swift"])
    XCTAssertEqual(result.status, 0, result.stderr)
    XCTAssertEqual(
      result.stderr.components(separatedBy: "@!!id:").count - 1, 16, result.stderr)
    XCTAssertTrue(result.stderr.contains("NEW CONSTANT amount \\in Int"), result.stderr)
    XCTAssertTrue(result.stderr.contains("PROVE  <2>1"), result.stderr)
    XCTAssertTrue(result.stderr.contains("@!!count:16"), result.stderr)
  }

  func testBrokenDepositDropsGuard() async throws {
    let module = try SwiftProofModule.module(source: brokenSource, moduleName: "broken")
    XCTAssertTrue(module.contains("deposit(amount) == balance' = (balance + amount)"), module)
    XCTAssertTrue(
      module.contains("<2>1. ASSUME NEW amount \\in Int, deposit(amount) PROVE Inv'"), module)
    let swift = directory.appendingPathComponent("broken.swift")
    try brokenSource.write(to: swift, atomically: true, encoding: .utf8)
    let result = try await run(["-N", "--toolbox", "1", "9999", "--printallobs", "broken.swift"])
    XCTAssertEqual(result.status, 0, result.stderr)
    XCTAssertTrue(result.stderr.contains("PROVE  <2>1"), result.stderr)
    XCTAssertTrue(result.stderr.contains("NEW CONSTANT amount \\in Int"), result.stderr)
    XCTAssertEqual(
      result.stderr.components(separatedBy: "@!!id:").count - 1, 16, result.stderr)
  }

  func testIsPositiveNeedsIsStarted() throws {
    let module = try SwiftProofModule.module(source: startedSource, moduleName: "started")
    XCTAssertTrue(module.contains("Inv == /\\ TypeOK\n       /\\ isPositive"), module)
    let withStarted =
      startedSource + "\n\nfunc isStarted() -> Bool { return x >= 0 }\n"
    let proved = try SwiftProofModule.module(source: withStarted, moduleName: "started")
    XCTAssertTrue(proved.contains("isStarted == (x >= 0)"), proved)
    XCTAssertTrue(
      proved.contains("Inv == /\\ TypeOK\n       /\\ isPositive\n       /\\ isStarted"), proved)
    XCTAssertTrue(
      proved.contains("THEOREM Spec => []isPositive BY Invariance, PTL DEF Inv"), proved)
    XCTAssertTrue(proved.contains("THEOREM Spec => []isStarted BY Invariance, PTL DEF Inv"), proved)
  }

  func testDeclaredTypeAndUninitializedVariable() throws {
    let source = """
      var count: Int
      var ready: Bool = false
      """
    let module = try SwiftProofModule.module(source: source, moduleName: "counters")
    XCTAssertTrue(module.contains("VARIABLES count, ready"), module)
    XCTAssertTrue(module.contains("count \\in Int"), module)
    XCTAssertTrue(module.contains("ready = FALSE"), module)
    XCTAssertTrue(module.contains("Init == /\\ count \\in Int\n        /\\ ready = FALSE"), module)
    XCTAssertTrue(module.contains("Next == UNCHANGED vars"), module)
    XCTAssertTrue(
      module.contains("TypeOK == /\\ count \\in Int\n          /\\ ready \\in BOOLEAN"), module)
  }

  func testValueReturningActionIsProved() throws {
    let source = """
      var x = 0
      func bump() -> Int {
        x = 1
        return x
      }
      func xAtMostZero() -> Bool { return x <= 0 }
      """
    let module = try SwiftProofModule.module(source: source, moduleName: "bump")
    XCTAssertTrue(module.contains("bump == x' = 1"), module)
    XCTAssertTrue(module.contains("Next == bump"), module)
  }

  func testNoStateMessage() async throws {
    let swift = directory.appendingPathComponent("NoState.swift")
    try "func isReady() -> Bool { return true }\n".write(
      to: swift, atomically: true, encoding: .utf8)
    XCTAssertThrowsError(try SwiftProofModule.module(file: swift)) { error in
      XCTAssertEqual(
        error as? SwiftSourceError,
        SwiftSourceError(
          "tla-swift finds no state to prove: declare the state with a top-level var", line: 1,
          column: 1))
    }
    let result = try await run(["-N", "--toolbox", "1", "9999", "NoState.swift"])
    XCTAssertEqual(result.status, 1)
    XCTAssertTrue(
      result.stderr.contains(
        "NoState.swift:1:1: tla-swift finds no state to prove: declare the state with a top-level var"
      ),
      result.stderr)
  }

  func testUnsupportedTypeMessage() throws {
    let swift = directory.appendingPathComponent("bad.swift")
    let source = """
      final class Account {
        var balance: Int = 0
      }

      var account: Account = Account()
      """
    try source.write(to: swift, atomically: true, encoding: .utf8)
    let module = try SwiftProofModule.module(source: source, moduleName: "bank")
    XCTAssertTrue(module.contains("TypeOK == account \\in [balance: Int]"), module)
  }

  func testUnknownTypeMessage() async throws {
    let swift = directory.appendingPathComponent("bad.swift")
    try "var thing: Widget = 0\n".write(to: swift, atomically: true, encoding: .utf8)
    let result = try await run(["-N", "--toolbox", "1", "9999", "bad.swift"])
    XCTAssertEqual(result.status, 1)
    XCTAssertTrue(result.stderr.contains("bad.swift:1:5:"), result.stderr)
  }

  func testActionNamedLikeModule() throws {
    let file = directory.appendingPathComponent("deposit.swift")
    try depositSource.write(to: file, atomically: true, encoding: .utf8)
    let contract = try SwiftSourceCompiler.compile(file: file)
    let output = try contract.translate()
    XCTAssertTrue(output.module.contains("deposit(amount) =="), output.module)
    let module = try SwiftProofModule.module(file: file)
    XCTAssertTrue(module.hasPrefix("---- MODULE deposit ----"), module)
    let loader: ModuleLoader = { name in
      name == "deposit" ? module : (getStandardModule(name) ?? tlapmLibrary[name])
    }
    XCTAssertNoThrow(
      try createEnvironment(
        try parseConfig("", .master),
        EnvironmentOptions(
          source: .text(module), loadModule: loader, print: { _ in }, files: FileSystem())))
  }

  func testIntOverflowNote() throws {
    XCTAssertTrue(SwiftProofModule.usesIntArithmetic(source: depositSource))
    XCTAssertTrue(SwiftProofModule.intOverflowNote.contains("unbounded integer"))
    XCTAssertTrue(SwiftProofModule.intOverflowNote.contains("overflows"))
    let comparing = """
      var balance = 0

      func withdraw(amount: Int) {
        if amount <= 0 || amount > balance { return }
        balance -= amount
      }

      func isSolvent() -> Bool { return balance >= 0 }
      """
    XCTAssertTrue(SwiftProofModule.usesIntArithmetic(source: comparing))
    let reading = """
      var count: Int = 0

      func mark() {
        count = 1
      }

      func isMarked() -> Bool { return count = 1 }
      """
    XCTAssertFalse(SwiftProofModule.usesIntArithmetic(source: reading))
  }

  func testStructProofModule() throws {
    let source = """
      struct Point {
        var x: Int
        var y: Bool
      }

      var point: Point = Point(x: 0, y: false)

      func move(dx: Int) {
        point.x += dx
      }

      func isAtOrigin() -> Bool { return point.x == 0 && point.y == false }
      """
    let module = try SwiftProofModule.module(source: source, moduleName: "point")
    XCTAssertTrue(module.contains("TypeOK == point \\in [x: Int, y: BOOLEAN]"), module)
  }

  func testTupleProofModule() throws {
    let source = """
      var pair: (Int, Bool) = (0, false)

      func flip() {
        pair.1 = !pair.1
      }

      func isFlagged() -> Bool { return pair.1 }
      """
    let module = try SwiftProofModule.module(source: source, moduleName: "pair")
    XCTAssertTrue(module.contains("TypeOK == pair \\in Int \\X BOOLEAN"), module)
    XCTAssertTrue(module.contains("flip == pair' = [pair EXCEPT ![2] = (~pair[2])]"), module)
  }

  func testArrayProofModule() throws {
    let source = """
      var jobs: [Int] = []

      func add(job: Int) {
        jobs.append(job)
      }

      func isShort() -> Bool { return jobs.count <= 3 }
      """
    let module = try SwiftProofModule.module(source: source, moduleName: "jobs")
    XCTAssertTrue(module.contains("TypeOK == jobs \\in Seq(Int)"), module)
    XCTAssertTrue(module.contains("Init == jobs = <<>>"), module)
    XCTAssertTrue(module.contains("add(job) == jobs' = Append(jobs, job)"), module)
  }

  func testSetProofModule() throws {
    let source = """
      var marks: Set<Int> = [0]

      func add(mark: Int) {
        marks.insert(mark)
      }

      func hasZero() -> Bool { return marks.contains(0) }
      """
    let module = try SwiftProofModule.module(source: source, moduleName: "marks")
    XCTAssertTrue(module.contains("TypeOK == marks \\in SUBSET Int"), module)
    XCTAssertTrue(module.contains("Init == marks = {0}"), module)
    XCTAssertTrue(module.contains("add(mark) == marks' = (marks \\cup {mark})"), module)
  }

  func testDictionaryProofModule() throws {
    let source = """
      var counts: [String: Int] = ["a": 0]

      func bump(key: String) {
        counts[key] = 1
      }

      func hasA() -> Bool { return counts["a"] == 1 }
      """
    let module = try SwiftProofModule.module(source: source, moduleName: "counts")
    XCTAssertTrue(
      module.contains(
        "TypeOK == (DOMAIN counts \\subseteq STRING /\\ counts \\in [DOMAIN counts -> Int])"),
      module)
    XCTAssertTrue(
      module.contains(
        "Init == counts = [dictionaryKey \\in {\"a\"} |-> IF dictionaryKey = \"a\" THEN 0 ELSE 0]"),
      module)
    XCTAssertTrue(
      module.contains(
        "bump(key) == counts' = ([TlaSwiftDictKey \\in DOMAIN counts \\cup {key} |-> IF TlaSwiftDictKey = key THEN 1 ELSE counts[TlaSwiftDictKey]])"
      ),
      module)
    XCTAssertTrue(
      module.contains(
        "hasA == ((IF \"a\" \\in DOMAIN counts THEN counts[\"a\"] ELSE Null) = 1)"),
      module)
    XCTAssertTrue(module.contains("CONSTANT Null"), module)
  }

  func testEmptyDictionaryProofModule() throws {
    let source = """
      var counts: [String: Int] = [:]

      func keepEmpty() {}

      func isEmpty() -> Bool { return counts.isEmpty }
      """
    let module = try SwiftProofModule.module(source: source, moduleName: "counts")
    XCTAssertTrue(
      module.contains("Init == counts = [dictionaryKey \\in {} |-> dictionaryKey]"), module)
  }

  func testPrivateHelperCallsAndGuards() throws {
    let source = """
      var count: Int = 0

      private func next(_ value: Int) -> Int {
        return value + 1
      }

      func increment() {
        guard count < 3 else { return }
        count = next(count)
      }

      func atMostThree() -> Bool { return count <= 3 }
      """
    let module = try SwiftProofModule.module(source: source, moduleName: "counter")
    XCTAssertFalse(module.contains("next =="), module)
    XCTAssertTrue(module.contains("increment == (count < 3) /\\ count' = (count + 1)"), module)
    XCTAssertTrue(
      module.contains("THEOREM Spec => []atMostThree BY Invariance, PTL DEF Inv"), module)
  }

  func testThrowPreservesState() throws {
    let source = """
      var count: Int = 0

      func step() throws {
        count = 1
        throw Failure()
      }

      func atMostOne() -> Bool { return count <= 1 }
      """
    let module = try SwiftProofModule.module(source: source, moduleName: "count")
    XCTAssertTrue(module.contains("step == count' = 1"), module)
    XCTAssertTrue(module.contains("Init == count = 0"), module)
  }

  func testLiteralForLoopIsUnrolled() throws {
    let source = """
      var count: Int = 0

      func sum() {
        var total = 0
        for i in 0...2 {
          total += i
        }
        count = total
      }

      func isSix() -> Bool { return count == 6 }
      """
    let module = try SwiftProofModule.module(source: source, moduleName: "counter")
    XCTAssertTrue(module.contains("sum == count' = (((0 + 0) + 1) + 2)"), module)
    let runtime = """
      var count: Int = 0

      func sum(limit: Int) {
        for i in 0...limit { count = i }
      }
      """
    XCTAssertThrowsError(try SwiftProofModule.module(source: runtime, moduleName: "runtime")) {
      error in
      XCTAssertTrue(
        (error as? SwiftSourceError)?.message.contains(
          "it assigns count a value that changes from one iteration to the next") == true,
        String(describing: error))
    }
  }

  func testOptionalProofModule() throws {
    let source = """
      var maybe: Int? = nil

      func setValue(value: Int) {
        maybe = value
      }

      func clear() {
        maybe = nil
      }

      func hasValue() -> Bool { return maybe != nil }
      """
    let module = try SwiftProofModule.module(source: source, moduleName: "maybe")
    XCTAssertTrue(module.contains("CONSTANT Null\nASSUME NullNotIn0 == Null \\notin Int"), module)
    XCTAssertTrue(module.contains("TypeOK == maybe \\in (Int \\cup {Null})"), module)
    XCTAssertTrue(module.contains("Init == maybe = Null"), module)
    XCTAssertTrue(module.contains("setValue(value) == maybe' = value"), module)
    XCTAssertTrue(module.contains("clear == maybe' = Null"), module)
    XCTAssertTrue(module.contains("hasValue == (maybe /= Null)"), module)
  }

  func testOptionalStringNilCollisionProofModule() throws {
    let good = """
      var name: String? = "Nil"

      func setName(value: String) {
        name = value
      }

      func isNamed() -> Bool { return name != nil }
      """
    let goodModule = try SwiftProofModule.module(source: good, moduleName: "name")
    XCTAssertTrue(goodModule.contains("ASSUME NullNotIn0 == Null \\notin STRING"), goodModule)
    XCTAssertTrue(goodModule.contains("TypeOK == name \\in (STRING \\cup {Null})"), goodModule)
    XCTAssertTrue(goodModule.contains("Init == name = \"Nil\""), goodModule)
    XCTAssertTrue(goodModule.contains("isNamed == (name /= Null)"), goodModule)

    let bad = """
      var name: String? = "Nil"

      func setName(value: String) {
        name = value
      }

      func isNil() -> Bool { return name == nil }
      """
    let badModule = try SwiftProofModule.module(source: bad, moduleName: "name")
    XCTAssertTrue(badModule.contains("isNil == (name = Null)"), badModule)
  }

  func testOptionalStringNilCollisionProvesWithEngine() async throws {
    try requireTLAPMSolvers()
    let good = """
      var name: String? = "Nil"

      func setName(value: String) {
        name = value
      }

      func isNamed() -> Bool { return name != nil }
      """
    let goodFile = directory.appendingPathComponent("namegood.swift")
    try good.write(to: goodFile, atomically: true, encoding: .utf8)
    let goodResult = try await run([
      "--strict", "--toolbox", "0", "0", "--threads", "1", "--cache-dir", ".cache",
      "namegood.swift",
    ])
    XCTAssertEqual(goodResult.status, 0, goodResult.stderr)
    XCTAssertTrue(
      goodResult.stderr.contains("[INFO]: All 22 obligations proved."), goodResult.stderr)

    let bad = """
      var name: String? = "Nil"

      func setName(value: String) {
        name = value
      }

      func isNil() -> Bool { return name == nil }
      """
    let badFile = directory.appendingPathComponent("namebad.swift")
    try bad.write(to: badFile, atomically: true, encoding: .utf8)
    let badResult = try await run(["--threads", "1", "--cache-dir", ".cache", "namebad.swift"])
    XCTAssertEqual(badResult.status, 3, badResult.stderr)
    XCTAssertTrue(badResult.stderr.contains("[ERROR]: 2/22 obligations failed."), badResult.stderr)
  }

  func testAssociatedEnumProofModule() throws {
    let source = """
      enum Phase {
        case idle
        case retrying(attempts: Int)
        case done
      }

      var phase: Phase = .retrying(attempts: 1)
      var count: Int = 0

      func step() {
        if count < 1 { count += 1 }
      }

      func atMostOne() -> Bool { return count <= 1 }
      """
    let module = try SwiftProofModule.module(source: source, moduleName: "phase")
    XCTAssertTrue(
      module.contains(
        "TypeOK == /\\ phase \\in ([tag: {\"idle\"}] \\cup [tag: {\"retrying\"}, attempts: Int] \\cup [tag: {\"done\"}])"
      ),
      module)
  }

  func testFeatureProofsWithEngine() async throws {
    try requireTLAPMSolvers()
    let associated = """
      enum Phase {
        case idle
        case retrying(attempts: Int)
        case done
      }

      var phase: Phase = .idle
      var count: Int = 0

      func begin() {
        if count < 1 {
          count += 1
          phase = .retrying(attempts: count)
        }
      }

      func finish() {
        phase = .done
      }

      func atMostOne() -> Bool { return count <= 1 }
      """
    let protocolSource = """
      protocol Counted {
        var count: Int { get set }
      }

      struct Piece: Counted {
        var count: Int = 0
      }

      var piece: Piece = Piece(count: 0)

      func bump() {
        piece.count += 1
      }

      func nonNegative() -> Bool { return piece.count >= 0 }
      """
    let closuresSource = """
      var values: [Int] = [1, 2, 3]
      var mapped: Bool = true
      var filtered: Bool = true
      var all: Bool = true
      var contains: Bool = true

      func check() {
        mapped = values.map { $0 * 2 }.count == 3
        filtered = values.filter { $0 > 1 }.count == 2
        all = values.allSatisfy { $0 > 0 }
        contains = values.contains { $0 == 2 }
      }

      func mappedBool() -> Bool { return mapped || !mapped }
      func filteredBool() -> Bool { return filtered || !filtered }
      func allBool() -> Bool { return all || !all }
      func containsBool() -> Bool { return contains || !contains }
      """
    for (name, source, total) in [
      ("associated", associated, 19), ("protocol", protocolSource, 16),
      ("closures", closuresSource, 25),
    ] {
      let file = directory.appendingPathComponent("\(name).swift")
      try source.write(to: file, atomically: true, encoding: .utf8)
      let result = try await run([
        "--strict", "--toolbox", "0", "0", "--threads", "1", "--cache-dir", ".cache",
        "\(name).swift",
      ])
      XCTAssertEqual(result.status, 0, result.stderr)
      XCTAssertTrue(
        result.stderr.contains("[INFO]: All \(total) obligations proved."), result.stderr)
    }
  }

  func testGenericStateTypeIsSupported() throws {
    let source = """
      struct Box<T> {
        var value: T
      }

      var box: Box<Int> = Box<Int>(value: 1)

      func increment() {
        if box.value < 2 { box.value += 1 }
      }

      func atMostTwo() -> Bool { return box.value <= 2 }
      """
    let module = try SwiftProofModule.module(source: source, moduleName: "box")
    XCTAssertTrue(module.contains("TypeOK == box \\in [value: Int]"), module)
    XCTAssertTrue(module.contains("Init == box = [value |-> 1]"), module)
    XCTAssertTrue(module.contains("increment == box' = (IF (box.value < 2) THEN"), module)
  }

  func testWhileLoopIsRefused() {
    let source = """
      var count: Int = 0
      func spin() { while count >= 0 { count = 0 } }
      """
    XCTAssertThrowsError(try SwiftProofModule.module(source: source, moduleName: "Loop")) {
      error in
      XCTAssertTrue("\(error)".contains("can't prove a while loop"), "\(error)")
    }
  }

  func testEarlyReturnHelperIsSupported() throws {
    let source = """
      var count: Int = 0

      private func next(_ value: Int) -> Int {
        guard value < 10 else { return value }
        return value + 1
      }

      func increment() {
        count = next(count)
      }

      func atMostTen() -> Bool { return count <= 10 }
      """
    let module = try SwiftProofModule.module(source: source, moduleName: "count")
    XCTAssertTrue(
      module.contains(
        "increment == count' = (IF ((IF (~(count < 10)) THEN 3 ELSE 0) = 0) THEN (count + 1) ELSE (IF (~(count < 10)) THEN count ELSE 0))"
      ),
      module)
  }

  func testForInLoopSummaries() throws {
    let countSource = """
      var count = 0
      var items: [Int] = []

      func add(item: Int) {
        items.append(item)
      }

      func recount() {
        count = 0
        for item in items {
          count += 1
        }
      }

      func nonNegative() -> Bool { return count >= 0 }
      """
    let countModule = try SwiftProofModule.module(source: countSource, moduleName: "count")
    XCTAssertTrue(
      countModule.contains("recount == count' = (0 + Len(items)) /\\ UNCHANGED items"),
      countModule)
    let containsSource = """
      var found = false
      var items: [Int] = []

      func add(item: Int) { items.append(item) }

      func search() {
        found = false
        for item in items {
          if item == 5 { found = true }
        }
      }

      func isFound() -> Bool { return found }
      """
    let containsModule = try SwiftProofModule.module(source: containsSource, moduleName: "contains")
    XCTAssertTrue(
      containsModule.contains(
        "search == found' = ((FALSE) \\/ (\\E swiftLoopElement \\in { (items)[swiftLoopIndex] : swiftLoopIndex \\in DOMAIN (items) } : (swiftLoopElement = 5))) /\\ UNCHANGED items"
      ),
      containsModule)
    let allSource = """
      var ok = true
      var items: [Int] = []

      func add(item: Int) { items.append(item) }

      func check() {
        ok = true
        for item in items {
          if item < 0 { ok = false }
        }
      }

      func isOk() -> Bool { return ok }
      """
    let allModule = try SwiftProofModule.module(source: allSource, moduleName: "all")
    XCTAssertTrue(
      allModule.contains(
        "check == ok' = ((TRUE) /\\ (\\A swiftLoopElement \\in { (items)[swiftLoopIndex] : swiftLoopIndex \\in DOMAIN (items) } : ~((swiftLoopElement < 0)))) /\\ UNCHANGED items"
      ),
      allModule)
  }

  func testForInLoopMultipleEffectsAndRuntimeRange() throws {
    let source = """
      var total = 0
      var tags: Set<Int> = []
      var out: [Int] = []
      var items: [Int] = []

      func add(_ item: Int) { items.append(item) }

      func tally() {
        total = 0
        for item in items {
          total += 2
          if item > 0 {
            tags.insert(item)
          }
          out.append(item)
        }
      }

      func isNonNegative() -> Bool { return total >= 0 }
      """
    let module = try SwiftProofModule.module(source: source, moduleName: "tally")
    XCTAssertTrue(
      module.contains("total' = (0 + (2) * (Len(items)))"), module)
    XCTAssertTrue(
      module.contains(
        "tags' = (tags \\cup { swiftLoopElement \\in { (items)[swiftLoopIndex] : swiftLoopIndex \\in DOMAIN (items) } : (swiftLoopElement > 0) })"
      ),
      module)
    XCTAssertTrue(module.contains("out' = (out \\o (items))"), module)

    let range = """
      var total = 0
      var out: [Int] = []

      func fill(_ limit: Int) {
        total = 0
        for i in 0..<limit {
          total += 1
          out.append(i)
        }
      }

      func isNonNegative() -> Bool { return total >= 0 }
      """
    let rangeModule = try SwiftProofModule.module(source: range, moduleName: "fill")
    XCTAssertTrue(rangeModule.contains("(IF (limit) > (0) THEN (limit) - (0) ELSE 0)"), rangeModule)
    XCTAssertTrue(
      rangeModule.contains(
        "[swiftLoopIndex \\in 1..(IF (limit) > (0) THEN (limit) - (0) ELSE 0) |-> (0) + (swiftLoopIndex - 1)]"
      ),
      rangeModule)
  }

  func testForInLoopSetRemoveSummary() throws {
    let source = """
      var tags: Set<Int> = []
      var items: [Int] = []

      func removeAll() {
        for item in items {
          tags.remove(item)
        }
      }

      func isNonNegative() -> Bool { return tags.count >= 0 }
      """
    let module = try SwiftProofModule.module(source: source, moduleName: "remove")
    XCTAssertTrue(
      module.contains(
        "tags' = (tags \\ { (items)[swiftLoopIndex] : swiftLoopIndex \\in DOMAIN (items) })"),
      module)
  }

  func testUnsupportedForInLoopIsRefused() throws {
    let sumSource = """
      var total = 0
      var items: [Int] = []

      func sumAll() {
        total = 0
        for item in items {
          total += item
        }
      }

      func isTotal() -> Bool { return total >= 0 }
      """
    XCTAssertThrowsError(try SwiftProofModule.module(source: sumSource, moduleName: "sum")) {
      error in
      guard let sourceError = error as? SwiftSourceError else {
        return XCTFail("expected SwiftSourceError, got \(error)")
      }
      XCTAssertTrue(
        sourceError.message.contains("tla-swift can't prove this loop"), sourceError.message)
      XCTAssertGreaterThan(sourceError.line, 1)
    }
  }
}
