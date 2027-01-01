import Foundation
import XCTest

@testable import TLA

final class SilTraceTests: XCTestCase {
  private func withFolder<Result>(_ work: (URL) throws -> Result) throws -> Result {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("tla-\(UUID())")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { do { try FileManager.default.removeItem(at: folder) } catch { XCTFail("\(error)") } }
    return try work(folder)
  }

  private func options(_ model: SilModel) -> CheckOptions {
    var options = CheckOptions(source: .text(model.module), config: .text(model.config))
    options.allowsWideIntegers = true
    options.programView = model.view
    options.loadModule = { $0 == silLibraryModuleName ? silLibraryModule : nil }
    return options
  }

  private func compile(_ source: String, trace: String? = nil) throws -> SilModel {
    try withFolder { folder in
      let file = folder.appendingPathComponent("Program.swift")
      try Data(source.utf8).write(to: file)
      return try compileSil(
        [file.path], calls: nil, trace: trace.map { try parseObservedTrace($0, "trace") })
    }
  }

  /// What a trace check says, in one line.
  private func follow(_ source: String, _ steps: String...) throws -> String {
    let trace = steps.joined(separator: "\n")
    do {
      let model = try compile(source, trace: trace)
      let result = try validateTrace(options(model), parseObservedTrace(trace, "trace"))
      switch result.verdict {
      case .allowed(let count): return "allowed \(count)"
      case .contracts(let count): return "contracts \(count)"
      case .invariant(let violation): return "broken \(violation.name)"
      case .brokenContractState(let name, let step): return "broken \(name) at \(step)"
      case .assumption(let violation): return "assumption \(violation.name)"
      case .mismatch(let message, _, _, _): return message
      }
    } catch let error as TlaTraceError {
      return "refused: \(error.message)"
    }
  }

  private func check(_ model: SilModel) throws -> CheckResult {
    try checkSilSearch(options(model), check: parallelCheck, bounded: { _ in })
  }

  private func texts(_ result: CheckResult) throws -> [String] {
    let trace = result.violation?.trace ?? result.failure?.trace ?? []
    return try trace.map {
      "\($0.label ?? "start") "
        + (try formatState($0.state)).replacingOccurrences(of: "\n", with: " ")
    }
  }

  private let lock = """
    enum Client: String, Codable { case a = "A", b }
    struct Lock: Codable {
      private(set) var holder: Client?
      private(set) var waiting: Set<Client> = []
      private(set) var log: [Client: Int] = [:]
      init() {}
      mutating func acquire(_ client: Client) {
        if holder == nil { holder = client } else { waiting.insert(client) }
        log[client, default: 0] += 1
      }
      mutating func release(by client: Client) {
        if holder == client { holder = nil }
      }
    }
    /// @always
    func holderDoesNotWait(_ lock: Lock) -> Bool {
      guard let holder = lock.holder else { return true }
      return !lock.waiting.contains(holder)
    }
    """

  func testStatesReadLikeTheProgram() throws {
    let source = """
      enum Pay { case cash; case card(number: Int); case split(Int, Int) }
      struct Item { var id = 1; var tag: String? = nil }
      final class Account { var balance = 0; func add() { balance += 1 } }
      struct Kinds {
        var pay = Pay.cash
        var items: [Item] = []
        var names: [String: Int] = [:]
        var seen: Set<Int> = []
        var half = 0.5
        var small: UInt8 = 200
        var account = Account()
        var step = 0
        mutating func next() {
          step += 1
          if step == 1 { pay = .card(number: 7); items.append(Item(tag: "a")); half = 1 }
          if step == 2 { pay = .split(1, 2); names["a"] = 1; seen = [3, 1, 2]; account.add() }
        }
      }
      /// @always
      func early(_ kinds: Kinds) -> Bool { kinds.step < 2 }
      """
    XCTAssertEqual(
      try texts(check(compile(source))),
      [
        #"start /\ pay = "cash" /\ items = <<>> /\ names = <<>> /\ seen = {} /\ half = 0.5 /\ small = 200 /\ account = [balance |-> 0] /\ step = 0 "#,
        #"next /\ pay = [card |-> 7] /\ items = <<[id |-> 1, tag |-> "a"]>> /\ names = <<>> /\ seen = {} /\ half = 1.0 /\ small = 200 /\ account = [balance |-> 0] /\ step = 1 "#,
        #"next /\ pay = [split |-> <<1, 2>>] /\ items = <<[id |-> 1, tag |-> "a"]>> /\ names = ("a" :> 1) /\ seen = {1, 2, 3} /\ half = 1.0 /\ small = 200 /\ account = [balance |-> 1] /\ step = 2 "#,
      ])
  }

  func testCallsThatOverlapAreNamed() throws {
    let source = """
      actor Shop {
        var stock = 1
        func buy(_ count: Int) async -> Bool {
          guard stock > 0, count == 1 else { return false }
          await Task.yield()
          stock -= 1
          return true
        }
      }
      /// @always
      func inStock(_ shop: isolated Shop) -> Bool { shop.stock >= 0 }
      """
    XCTAssertEqual(
      try texts(check(compile(source))),
      [
        #"start /\ stock = 1 /\ running = <<>> "#,
        #"buy(1) (call 1) starts /\ stock = 1 /\ running = <<"buy (call 1)">> "#,
        #"buy(1) (call 2) starts /\ stock = 1 /\ running = <<"buy (call 1)", "buy (call 2)">> "#,
        #"buy (call 1) resumes /\ stock = 0 /\ running = <<"buy (call 2)">> "#,
        #"buy (call 2) resumes /\ stock = -1 /\ running = <<>> "#,
      ])
  }

  func testTraceForms() throws {
    let start = #"{"waiting":[],"log":[]}"#
    let held = #""state":{"holder":"A","waiting":[],"log":["A",1]}"#
    for step in [
      #"{"action":"acquire",\#(held)}"#, #"{"action":"acquire(_:)",\#(held)}"#,
      #"{"action":"acquire(\"A\")",\#(held)}"#, #"{"action":"acquire","args":["A"],\#(held)}"#,
      #"{"holder":"A"}"#, #"{"holder":"A","log":[{"unknown":1},1]}"#,
    ] {
      let expected =
        step.contains("unknown")
        ? "No step of the spec leads from step 0 of the trace" : "allowed 2"
      XCTAssertTrue(try follow(lock, start, step).hasPrefix(expected), step)
    }
    XCTAssertEqual(
      try follow(lock, start, #"{"action":"acquire","state":{"holder":"A"}}"#, #"{"waiting":[]}"#),
      "allowed 3")
  }

  func testTraceThatTheProgramDoesNotAllow() throws {
    let start = #"{"waiting":[],"log":[]}"#
    let held = #"{"action":"acquire","args":["A"],"state":{"holder":"A"}}"#
    XCTAssertEqual(
      try follow(lock, start, held, #"{"action":"acquire","args":["b"],"state":{"holder":"b"}}"#),
      #"The action acquire doesn't lead from step 1 of the trace to step 2. The closest that the spec comes: acquire("b") reaches holder = "a"."#
    )
    XCTAssertEqual(
      try follow(
        lock, start, held, #"{"action":"release","args":["b"],"state":{"waiting":["b"]}}"#),
      #"The action release doesn't lead from step 1 of the trace to step 2. The closest that the spec comes: release("b") keeps holder = "a", waiting = {}."#
    )
    // The holder that JSONEncoder leaves out is nil, so it can't still be held.
    XCTAssertTrue(
      try follow(lock, start, held, #"{"action":"release","args":["b"],"state":{"waiting":[]}}"#)
        .hasPrefix("The action release doesn't lead from step 1"))
    // The raw value of a is "A", and a trace that holds the name was not written by the program.
    XCTAssertTrue(try follow(lock, start, #"{"holder":"a"}"#).hasPrefix("No step of the spec"))
    XCTAssertTrue(
      try follow(lock, #"{"holder":"A"}"#).hasPrefix("Step 0 of the trace isn't an initial state"))
    XCTAssertEqual(
      try follow(
        lock, start, held,
        #"{"action":"acquire","args":["A"],"state":{"holder":"A","waiting":["A"]}}"#),
      "broken holderDoesNotWait")
    XCTAssertEqual(
      try follow(lock, start, #"{"action":"steal"}"#),
      #"refused: Step 1 of the trace names the action "steal", which the program doesn't have. Its actions are acquire, release."#
    )
    XCTAssertEqual(
      try follow(lock, #"{"holdr":null}"#),
      #"refused: Step 0 of the trace holds "holdr", which isn't a variable of the program. Its variables are holder, waiting, log. A step is an object of variables, or { action, args, state }."#
    )
    XCTAssertEqual(
      try follow(lock, start, #"{"action":"acquire","args":["c"]}"#),
      "refused: Argument 1 of step 1 of the trace is 'c', which isn't a value of Client")
  }

  func testCasesOfASymmetricEnum() throws {
    let source = """
      /// @symmetric
      enum Client { case a, b }
      struct Lock {
        var holder: Client?
        var count = 0
        mutating func acquire(_ client: Client) {
          guard holder == nil else { return }
          holder = client
          if client == .b { count += 1 }
        }
      }
      /// @always
      func isFree(_ lock: Lock) -> Bool { lock.holder == nil }
      """
    XCTAssertEqual(
      try texts(check(compile(source))).last, #"acquire("a") /\ holder = "a" /\ count = 0 "#)
    let watched = source.replacingOccurrences(of: "lock.holder == nil }", with: "lock.count < 9 }")
    XCTAssertEqual(
      try follow(
        watched, #"{"count":0}"#,
        #"{"action":"acquire","args":["b"],"state":{"holder":"b","count":1}}"#), "allowed 2")
    XCTAssertTrue(
      try follow(
        watched, #"{"count":0}"#,
        #"{"action":"acquire","args":["b"],"state":{"holder":"b","count":0}}"#
      )
      .hasPrefix("The action acquire doesn't lead"))
  }

  func testArgumentsThatASearchWouldNotTry() throws {
    let source = """
      var total = 0
      func add(_ amount: Int) { total += amount }
      /// @always
      func isSmall() -> Bool { total < 900 }
      """
    XCTAssertEqual(
      try follow(source, #"{"total":0}"#, #"{"action":"add","args":[517],"state":{"total":517}}"#),
      "allowed 2")
    XCTAssertTrue(
      try follow(source, #"{"total":0}"#, #"{"action":"add","args":[517],"state":{"total":516}}"#)
        .contains("add(517) reaches total = 517"))
    XCTAssertEqual(
      try follow(source, #"{"total":0}"#, #"{"action":"add","args":[950],"state":{"total":950}}"#),
      "broken isSmall")
  }

  func testCallThatCrashesIsNotAStep() throws {
    let source = """
      struct Box { var items = [1]
        mutating func take(_ index: Int) { items.remove(at: index) } }
      /// @always
      func isSmall(_ box: Box) -> Bool { box.items.count < 9 }
      """
    XCTAssertTrue(
      try follow(source, #"{"items":[1]}"#, #"{"action":"take","args":[5],"state":{"items":[1]}}"#)
        .contains("take(5) fails"))
  }

  // MARK: Contracts, after contracts-trace.test.ts

  private let bank = """
    enum BankError: Error { case low(Int), closed }
    struct Bank {
      private(set) var balance = 2
      init() {}
      mutating func withdraw(_ amount: Int) throws -> Int {
        if amount > balance { throw BankError.low(amount) }
        if amount > 0 { balance -= amount }
        return balance
      }
      mutating func close() { balance = 0 }
    }
    /// @contract withdraw modifies balance
    func withdrawn(
      _ amount: Int, _ result: Result<Int, Error>, _ before: Bank, _ after: Bank
    ) -> Bool {
      switch result {
      case .success(let left): return left == after.balance && left == before.balance - amount
      case .failure: return amount > before.balance && after.balance == before.balance
      }
    }
    """

  private let counter = """
    var count = 0
    var total = 0
    func increment(_ by: Int) { count += by; total += 1 }
    func apply(_ change: (Int) -> Int) { count = change(count) }
    func double() { count *= 2 }
    /// @contract increment modifies count
    func incremented(_ by: Int, _ before: (count: Int, total: Int)) -> Bool {
      count == before.count + by
    }
    /// @contract apply modifies count
    func applied(_ change: (Int) -> Int, _ before: (count: Int, total: Int)) -> Bool {
      count == change(before.count)
    }
    /// @always
    func small() -> Bool { count < 5 }
    """

  func testContractsAllowATrace() throws {
    XCTAssertEqual(
      try follow(
        bank, #"{"balance":2}"#,
        #"{"action":"withdraw","args":[1],"returns":1,"state":{"balance":1}}"#,
        #"{"action":"withdrawn","args":[5],"throws":{"low":{"_0":5}},"state":{"balance":1}}"#,
        #"{"action":"withdraw","args":[70],"throws":"closed","state":{"balance":1}}"#),
      "contracts 4")
    XCTAssertEqual(try follow(bank, #"{"balance":2}"#), "contracts 1")
    XCTAssertEqual(
      try follow(
        counter, #"{"count":0,"total":0}"#,
        #"{"action":"apply","args":[null],"calls":[{"args":[0],"returns":3}],"state":{"count":3,"total":0}}"#
      ), "contracts 2")
  }

  func testContractsRefuseATrace() throws {
    let start = #"{"balance":2}"#
    let refusal =
      "The contract of withdraw doesn't allow the call from step 0 of the trace to step 1."
    for step in [
      #"{"action":"withdraw","args":[1],"returns":0,"state":{"balance":1}}"#,
      #"{"action":"withdraw","args":[1],"returns":1,"state":{"balance":2}}"#,
      #"{"action":"withdraw","args":[1],"throws":"closed","state":{"balance":2}}"#,
      #"{"action":"withdraw","args":[9],"returns":-7,"state":{"balance":2}}"#,
    ] {
      XCTAssertEqual(try follow(bank, start, step), refusal, step)
    }
    let zero = #"{"count":0,"total":0}"#
    // The contract says that a call changes only count.
    XCTAssertEqual(
      try follow(
        counter, zero, #"{"action":"increment","args":[1],"state":{"count":1,"total":1}}"#),
      "The contract of increment doesn't allow the call from step 0 of the trace to step 1.")
    XCTAssertEqual(
      try follow(
        counter, zero, #"{"action":"increment","args":[4],"state":{"count":4,"total":0}}"#,
        #"{"action":"increment","args":[4],"state":{"count":8,"total":0}}"#,
        #"{"action":"increment","args":[4],"state":{"count":9,"total":0}}"#),
      "broken small at 2")
    // The recorded call of the closure is not the one that the contract asks about.
    XCTAssertTrue(
      try follow(
        counter, zero,
        #"{"action":"apply","args":[null],"calls":[{"args":[4],"returns":3}],"state":{"count":3,"total":0}}"#
      ).hasPrefix("The contract of apply doesn't allow the call"))
    XCTAssertTrue(
      try follow(
        bank, start, #"{"action":"withdraw","args":[1],"returns":"yes","state":{"balance":1}}"#
      ).hasPrefix("Step 1 of the trace holds a value that its type doesn't have."))
  }

  func testContractTraceThatSaysTooLittle() throws {
    let zero = #"{"count":0,"total":0}"#
    let table: [(source: String, start: String, step: String, message: String)] = [
      (counter, zero, zero, "Step 1 of the trace names no call."),
      (
        counter, zero, #"{"action":"double","state":{"count":0,"total":0}}"#,
        "The calls with one are increment, apply."
      ),
      (
        counter, zero, #"{"action":"increment","state":{"count":0,"total":0}}"#,
        "Step 1 of the trace calls increment with 0 arguments, and it takes 1."
      ),
      (
        counter, zero, #"{"action":"increment","args":[1],"state":{"count":1}}"#,
        "Step 1 of the trace leaves out total."
      ),
      (
        counter, zero, #"{"action":"apply","args":[null],"state":{"count":1,"total":0}}"#,
        "Step 1 of the trace doesn't say how apply called its function."
      ),
      (
        bank, #"{"balance":2}"#, #"{"action":"withdraw","args":[1],"state":{"balance":1}}"#,
        "Step 1 of the trace doesn't say how withdraw ended"
      ),
    ]
    for item in table {
      let said = try follow(item.source, item.start, item.step)
      XCTAssertTrue(said.hasPrefix("refused: ") && said.contains(item.message), said)
    }
  }

  // MARK: Written traces

  /// Runs Swift that is compiled for this machine and returns what it prints.
  private func run(_ files: [String: String]) throws -> String {
    try withFolder { folder in
      let paths = try files.map { name, text -> String in
        let file = folder.appendingPathComponent(name)
        try Data(text.utf8).write(to: file)
        return file.path
      }
      let program = folder.appendingPathComponent("program").path
      let built = try runSwiftTool(["swiftc", "-o", program] + paths.sorted())
      XCTAssertEqual(built.status, 0, built.errors)
      let result = try runSwiftTool([program])
      XCTAssertEqual(result.status, 0, result.errors)
      return String(decoding: result.output, as: UTF8.self)
    }
  }

  private let recorder = """
    import Foundation
    struct Step<State: Encodable>: Encodable {
      let action: String?
      let state: State
    }
    func record<State: Encodable>(_ state: State, after action: String? = nil) throws {
      let step = try JSONEncoder().encode(Step(action: action, state: state))
      FileHandle.standardOutput.write(step + Data("\\n".utf8))
    }
    """

  func testTraceThatACompiledProgramRecords() throws {
    let trace = try run([
      "Lock.swift": lock, "Recorder.swift": recorder,
      "main.swift": """
      var lock = Lock()
      try record(lock)
      lock.acquire(.a)
      try record(lock, after: "acquire(\\"A\\")")
      lock.acquire(.b)
      try record(lock, after: "acquire(_:)")
      lock.release(by: .a)
      try record(lock, after: "release")
      """,
    ])
    XCTAssertEqual(try follow(lock, trace), "allowed 4")
    XCTAssertTrue(
      try follow(lock, trace.replacingOccurrences(of: "release", with: "acquire")).hasPrefix(
        "The action acquire doesn't lead from step 2"))
  }

  /// The calls and states of a written counterexample.
  private func dump(_ source: String) throws -> [(call: String, state: String)] {
    let model = try compile(source)
    let result = try check(model)
    return try withFolder { folder in
      let file = folder.appendingPathComponent("trace.json").path
      var options = options(model)
      options.files.writeFile = writeJavaFile
      var printed: [String] = []
      let printer = createMessagePrinter(
        MessagePrinterOptions(isTool: false, isDiffTrace: false) { printed.append($0) })
      try writeProgramTrace(result, file, options, printer)
      XCTAssertEqual(printed, ["\"CounterExample written: \(file)\""])
      let text = try JSONSerialization.jsonObject(
        with: Data(contentsOf: URL(fileURLWithPath: file)))
      let written = try XCTUnwrap((text as? [String: Any])?["counterexample"] as? [String: Any])
      let states = try XCTUnwrap(written["state"] as? [[Any]])
      let actions = try XCTUnwrap(written["action"] as? [[Any]])
      let calls = try actions.map { step -> String in
        let action = try XCTUnwrap(step[1] as? [String: Any])
        let context = try XCTUnwrap(action["context"] as? [String: Any])
        let names = try XCTUnwrap(action["parameters"] as? [String])
        let values = try names.map { name in
          String(
            decoding: try JSONSerialization.data(
              withJSONObject: XCTUnwrap(context[name]), options: [.fragmentsAllowed]),
            as: UTF8.self)
        }
        return "\(action["name"] ?? "")(\(values.joined(separator: ", ")))"
      }
      return try zip([""] + calls, states).map { call, state in
        let data = try JSONSerialization.data(withJSONObject: state[1], options: [.sortedKeys])
        return (call, String(decoding: data, as: UTF8.self))
      }
    }
  }

  func testCounterexampleRunsTheSameWhenCompiled() throws {
    let ledger = """
      struct Entry: Codable { var amount: Int; var note: String? }
      struct Ledger: Codable {
        var entries: [Entry] = []
        var balance = 1.5
        var tenth = 0.1
        var rate: Float = 0.1
        var isOpen = true
        mutating func add(_ amount: Int, note: String) {
          guard isOpen else { return }
          entries.append(Entry(amount: amount, note: amount > 0 ? note : nil))
          balance += Double(amount) / 2
          tenth += 0.2
          rate *= 3
        }
        mutating func close() { isOpen = false }
      }
      /// @always
      func isShort(_ ledger: Ledger) -> Bool { ledger.isOpen || ledger.entries.count < 2 }
      """
    for (source, type, labels) in [
      (lock, "Lock", ["release": "by: "]), (ledger, "Ledger", ["add": "note: "]),
    ] {
      let steps = try dump(source)
      XCTAssertGreaterThan(steps.count, 2)
      // Enum cases are written as their raw values.
      let calls = steps.dropFirst().map { step -> String in
        var call = step.call.replacingOccurrences(of: "\"A\"", with: ".a")
        if type == "Lock" { call = call.replacingOccurrences(of: "\"b\"", with: ".b") }
        for (name, label) in labels where call.hasPrefix(name) {
          let place = type == "Lock" ? "(" : ", "
          call = call.replacingOccurrences(of: place, with: place + label)
        }
        return "state.\(call)\ntry show()"
      }
      let main = """
        import Foundation
        var state = \(type)()
        func show() throws {
          let encoder = JSONEncoder()
          encoder.outputFormatting = [.sortedKeys]
          FileHandle.standardOutput.write(try encoder.encode(state) + Data("\\n".utf8))
        }
        try show()
        \(calls.joined(separator: "\n"))
        """
      let printed = try run(["\(type).swift": source, "main.swift": main]).split(separator: "\n")
      XCTAssertEqual(printed.count, steps.count)
      for (state, step) in zip(printed, steps) {
        // JSONEncoder leaves out what is nil, and an array for a set has any order.
        let model = try JSONSerialization.jsonObject(with: Data(step.state.utf8))
        let real = try JSONSerialization.jsonObject(with: Data(state.utf8))
        XCTAssertEqual(normalize(model), normalize(real), step.call)
      }
      // A trace check follows the calls of the counterexample to the same broken rule.
      let trace = steps.enumerated().map { index, step in
        index == 0
          ? step.state
          : "{\"action\":\(toJsonText(step.call)),\"state\":\(step.state)}"
      }
      XCTAssertTrue(
        try follow(source, trace.joined(separator: "\n")).hasPrefix("broken "), "\(trace)")
    }
  }

  private func normalize(_ value: Any) -> String {
    if let fields = value as? [String: Any] {
      return "{"
        + fields.filter { !($0.value is NSNull) }.map { "\($0.key):\(normalize($0.value))" }
        .sorted().joined(separator: ",") + "}"
    }
    if let items = value as? [Any] { return "[\(items.map(normalize).sorted())]" }
    return "\(value)"
  }

  // MARK: What a failure and a frame name

  func testTrapsAreNamedAsCompiledSwiftDoes() throws {
    let source = """
      struct Box { var items: [Int] = []; var count = 0
        mutating func take() { count += 1; BODY } }
      struct Bad: Error {}
      func risky() throws -> Int { throw Bad() }
      /// @always
      func isFine(_ box: Box) -> Bool { box.count >= 0 }
      """
    for (body, text) in [
      (
        "count = items.first!",
        "Fatal error: Unexpectedly found nil while unwrapping an Optional value"
      ),
      ("fatalError(\"boom\")", "Fatal error: boom"), ("fatalError()", "Fatal error"),
      ("precondition(count < 1, \"too many\")", "Precondition failed: too many"),
      (
        "count = try\u{21} risky()",
        "Fatal error: 'try\u{21}' expression unexpectedly raised an error"
      ),
      ("fatalError(\"bad \\(count)\")", "Fatal error"),
    ] {
      let result = try check(compile(source.replacingOccurrences(of: "BODY", with: body)))
      XCTAssertTrue(
        result.failure?.message.contains("\"Swift traps: \(text)\"") == true,
        "\(body): \(result.failure?.message ?? "no failure")")
    }
  }

  func testFrame() throws {
    let source = """
      enum Client { case a, b }
      var holder: Client?
      func acquire(_ client: Client, for time: Int) { holder = time > 0 ? client : nil }
      func reset() { holder = nil }
      /// @always
      func isFine() -> Bool { holder == nil || holder != .b }
      """
    let model = try compile(source)
    XCTAssertEqual(
      try model.frame?.text(model.view),
      """
      ---- MODULE Frame ----
      VARIABLES holder
      Next ==
        \\/ \\E client \\in {"a", "b"}, time \\in -3..3 : acquire(client, time)
        \\/ reset
      ====
      RULES
        isFine

      """)
  }
}
