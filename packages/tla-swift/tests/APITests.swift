import XCTest

@testable import TLA

final class APITests: XCTestCase {
  private let counterSource = """
    ---- MODULE CounterApi ----
    EXTENDS Naturals
    VARIABLES count
    Init == count = 0
    Next == count' = count + 1
    Small == count < 3
    ====
    """
  private let counterConfig = """
    INIT Init
    NEXT Next
    INVARIANT Small
    CHECK_DEADLOCK FALSE
    """

  func testCompileAndCheckReturnsViolationData() throws {
    let spec = try TLA.compile(
      source: counterSource, fileName: "CounterApi.tla", config: counterConfig)
    XCTAssertEqual(spec.name, "CounterApi")
    let result = TLA.check(spec)
    XCTAssertEqual(result.status, .invariantViolation)
    XCTAssertEqual(result.violation?.name, "Small")
    XCTAssertEqual(result.generatedStates, 4)
    XCTAssertEqual(result.distinctStates, 4)
    XCTAssertEqual(result.depth, 4)
    let trace = result.violation?.trace ?? []
    XCTAssertEqual(trace.count, 4)
    XCTAssertNil(trace.first?.action)
    XCTAssertEqual(trace.first?.state["count"], TlaValue(text: "0"))
    XCTAssertEqual(trace.last?.state["count"], TlaValue(text: "3"))
    XCTAssertTrue(trace.dropFirst().allSatisfy { $0.action == "Next" })
  }

  func testCheckReadsImportedModules() throws {
    let source = counterSource.replacingOccurrences(
      of: "Naturals", with: "Naturals, CounterLimit"
    ).replacingOccurrences(of: "count < 3", with: "count < Limit")
    let limit = "---- MODULE CounterLimit ----\nLimit == 2\n====\n"
    let spec = try TLA.compile(
      source: source, fileName: "CounterApi.tla", config: counterConfig,
      modules: ["CounterLimit": limit])
    XCTAssertEqual(TLA.check(spec).violation?.trace.count, 3)
    XCTAssertThrowsError(
      try TLA.compile(source: "", fileName: "A.swift", modules: ["CounterLimit": limit]))
  }

  private let sum = """
    ---- MODULE Sum ----
    EXTENDS Integers, TLAPS
    THEOREM \\A n \\in Int : n + 0 = n
      OBVIOUS
    ====
    """

  func testProveUsesTheNamedBackends() async throws {
    try requireSolver()
    let spec = try TLA.compile(source: sum, fileName: "Sum.tla")
    let z3 = TLA.ProveOptions(
      backends: .list([.z3], timeLimits: [.z3: 20]), workers: 1, isCacheDisabled: true)
    let provers = try await TLA.prove(spec, options: z3).obligations.compactMap(\.prover)
    XCTAssertEqual(Set(provers), ["z3"])
    for backends in [TLA.Backends.list([]), .list([.z3], timeLimits: [.z3: 0])] {
      do {
        _ = try await TLA.prove(
          spec, options: TLA.ProveOptions(backends: backends, isCacheDisabled: true))
        XCTFail("accepted \(backends)")
      } catch is TLA.ApiError {}
    }
  }

  func testCancelledProofThrows() async throws {
    try requireSolver()
    let spec = try TLA.compile(source: sum, fileName: "Sum.tla")
    let task = Task {
      while !Task.isCancelled { await Task.yield() }
      return try await TLA.prove(spec, options: TLA.ProveOptions(isCacheDisabled: true))
    }
    task.cancel()
    do {
      _ = try await task.value
      XCTFail("a cancelled proof returned a result")
    } catch is CancellationError {}
  }

  func testCheckRecordedTrace() throws {
    let spec = try TLA.compile(
      source: counterSource, fileName: "CounterApi.tla", config: counterConfig)
    var options = TLA.CheckOptions()
    options.trace = #"[{"count":0},{"count":1}]"#
    let accepted = TLA.check(spec, options: options)
    XCTAssertEqual(accepted.status, .success)
    XCTAssertEqual(accepted.depth, 2)
    options.trace = "{}\n{\"action\":\"Next\",\"state\":{\"count\":2}}"
    let bad = TLA.check(spec, options: options)
    XCTAssertEqual(bad.status, .traceMismatch)
    XCTAssertEqual(bad.mismatch?.step, 1)
    XCTAssertEqual(bad.mismatch?.reason, .action)
    XCTAssertEqual(bad.mismatch?.action, "Next")
    XCTAssertEqual(bad.mismatch?.state["count"], "2")
    XCTAssertEqual(bad.mismatch?.trace.first?.state["count"]?.text, "0")
    options.trace = #"[{"count":9}]"#
    XCTAssertEqual(TLA.check(spec, options: options).mismatch?.reason, .initialState)
    options.trace = #"[{},{"count":1},{"count":2},{"count":3}]"#
    let violation = TLA.check(spec, options: options)
    XCTAssertEqual(violation.status, .invariantViolation)
    XCTAssertEqual(violation.violation?.trace.count, 4)
    options.trace = "[]"
    let empty = TLA.check(spec, options: options)
    XCTAssertEqual(empty.status, .error)
    XCTAssertTrue(empty.failure?.message.contains("no steps") == true)
  }

  func testCompileAndCheckSwiftFile() throws {
    let source = """
      var count: Int = 0

      /// @always
      func small() -> Bool {
        return count < 3
      }

      func increment() {
        if count >= 3 { return }
        count += 1
      }
      """
    let spec = try TLA.compile(source: source, fileName: "counter.swift")
    let result = TLA.check(spec)
    XCTAssertEqual(result.status, .invariantViolation)
    XCTAssertEqual(result.violation?.name, "small")
    XCTAssertFalse(result.violation?.trace.isEmpty ?? true)
    var options = TLA.CheckOptions()
    options.trace = #"[{},{"action":"increment"},{"action":"increment"}]"#
    XCTAssertEqual(TLA.check(spec, options: options).status, .success)
    options.trace = #"[{},{"action":"increment"},{"action":"increment"},{"action":"increment"}]"#
    XCTAssertEqual(TLA.check(spec, options: options).violation?.name, "small")
  }

  func testCoverageIsReturnedWhenRequested() throws {
    let spec = try TLA.compile(
      source: counterSource, fileName: "CounterApi.tla", config: counterConfig)
    var apiOptions = TLA.CheckOptions()
    apiOptions.coverage = 0
    let apiResult = TLA.check(spec, options: apiOptions)
    XCTAssertEqual(apiResult.status, .invariantViolation)
    XCTAssertEqual(apiResult.violation?.name, "Small")
    XCTAssertEqual(apiResult.distinctStates, 4)

    var engineOptions = CheckOptions(source: .text(spec.source), config: .text(spec.config))
    engineOptions.coverage = 0
    let clock = Clock { floor(Date().timeIntervalSince1970 * 1000) }
    let engineResult = try checkSequentially(engineOptions, clock.now(), clock)
    XCTAssertNotNil(engineResult.coverage)
  }

  func testConcurrentParenthesizedModules() {
    DispatchQueue.concurrentPerform(iterations: 32) { index in
      let source = """
        ---- MODULE M\(index) ----
        A == ((TRUE))
        ====
        """
      do {
        let module = try TLA.parseModule(source)
        XCTAssertEqual(module.name, "M\(index)")
        XCTAssertEqual(module.definitions, ["A"])
      } catch {
        XCTFail(String(describing: error))
      }
    }
  }

  func testParseModuleAndConfig() throws {
    let module = try TLA.parseModule(counterSource)
    XCTAssertEqual(module.name, "CounterApi")
    XCTAssertEqual(module.variables, ["count"])
    XCTAssertEqual(module.definitions, ["Init", "Next", "Small"])

    let config = try TLA.parseConfig(counterConfig)
    XCTAssertEqual(config.initial, "Init")
    XCTAssertEqual(config.next, "Next")
    XCTAssertEqual(config.invariants, ["Small"])
    XCTAssertEqual(config.checksDeadlock, false)
  }

  func testFormatValue() throws {
    let spec = try TLA.compile(
      source: counterSource, fileName: "CounterApi.tla", config: counterConfig)
    let result = TLA.check(spec)
    XCTAssertEqual(TLA.formatValue(result.violation!.trace[0].state["count"]!), "0")
  }

  func testProgressAndErrorTypes() throws {
    let spec = try TLA.compile(
      source: counterSource, fileName: "CounterApi.tla", config: counterConfig)
    let lock = NSLock()
    // Guarded by lock.
    final class Flag: @unchecked Sendable { var value = false }
    let sawViolation = Flag()
    var options = TLA.CheckOptions()
    options.onProgress = { progress in
      if progress.kind == .violation, progress.violation?.name == "Small" {
        lock.lock()
        sawViolation.value = true
        lock.unlock()
      }
    }
    _ = TLA.check(spec, options: options)
    XCTAssertTrue(sawViolation.value)

    XCTAssertThrowsError(
      try TLA.compile(source: "---- MODULE Bad ----\nInit ==\n====\n", fileName: "Bad.tla")
    ) { error in
      guard case .syntax? = error as? TLA.ApiError else {
        return XCTFail("expected TLA.ApiError.syntax, got \(error)")
      }
    }
    XCTAssertThrowsError(
      try TLA.compile(source: counterSource, fileName: "CounterApi.tla", config: "INIT")
    ) { error in
      guard case .config? = error as? TLA.ApiError else {
        return XCTFail("expected TLA.ApiError.config, got \(error)")
      }
    }
  }

  func testEightChecksRunConcurrently() throws {
    let spec = try TLA.compile(
      source: counterSource, fileName: "CounterApi.tla", config: counterConfig)
    let lock = NSLock()
    var results: [TLA.CheckResult] = []
    let group = DispatchGroup()
    for _ in 0..<8 {
      group.enter()
      DispatchQueue.global().async {
        let result = TLA.check(spec)
        lock.lock()
        results.append(result)
        lock.unlock()
        group.leave()
      }
    }
    XCTAssertEqual(group.wait(timeout: .now() + 60), .success)
    XCTAssertEqual(results.count, 8)
    XCTAssertTrue(results.allSatisfy { $0.status == .invariantViolation })
    XCTAssertTrue(results.allSatisfy { $0.violation?.name == "Small" })
    XCTAssertTrue(results.allSatisfy { $0.distinctStates == 4 })
  }

  func testEightInvalidModulesRunConcurrentlyTwentyRounds() throws {
    let invalid = """
      ---- MODULE Invalid ----
      VARIABLE x
      Init == x =
      ====
      """
    let lock = NSLock()
    for round in 1...20 {
      let group = DispatchGroup()
      var unexpected: [String] = []
      for _ in 0..<8 {
        group.enter()
        DispatchQueue.global().async {
          do {
            _ = try TLA.parseModule(invalid)
            lock.lock()
            unexpected.append("parsed an invalid module")
            lock.unlock()
          } catch TLA.ApiError.syntax {
          } catch {
            lock.lock()
            unexpected.append("\(error)")
            lock.unlock()
          }
          group.leave()
        }
      }
      XCTAssertEqual(group.wait(timeout: .now() + 60), .success, "round \(round)")
      XCTAssertTrue(unexpected.isEmpty, "round \(round): \(unexpected)")
    }
  }

}

final class APIErrorTests: XCTestCase {
  private func check(_ source: String, _ config: String) throws -> TLA.CheckResult {
    let spec = try TLA.compile(source: source, fileName: "ErrorApi.tla", config: config)
    return TLA.check(spec)
  }

  func testCheckReportsFailureWhenNextFails() throws {
    let source = """
      ---- MODULE ErrorApi ----
      EXTENDS Integers
      VARIABLE x
      Init == x = 0
      Next == x' = x \\div 0
      ====
      """
    let result = try check(source, "INIT Init\nNEXT Next\n")
    XCTAssertEqual(result.status, .error)
    XCTAssertNil(result.violation)
    XCTAssertEqual(result.failure?.message, "The second argument of \\div is 0.")
    XCTAssertEqual(result.failure?.trace.first?.state["x"], TlaValue(text: "0"))
    XCTAssertFalse(result.failure?.trace.isEmpty ?? true)
    XCTAssertEqual(result.failure?.exitCode, 255)
  }

  func testCheckReportsFailureWhenInitFails() throws {
    let source = """
      ---- MODULE ErrorApi ----
      EXTENDS Integers
      VARIABLE x
      Init == x = 1 \\div 0
      Next == x' = x
      ====
      """
    let result = try check(source, "INIT Init\nNEXT Next\n")
    XCTAssertEqual(result.status, .error)
    XCTAssertNil(result.violation)
    XCTAssertEqual(result.failure?.message, "The second argument of \\div is 0.")
  }

  func testCheckReportsFailureWhenInvariantEvaluationFails() throws {
    let source = """
      ---- MODULE ErrorApi ----
      EXTENDS Integers
      VARIABLE x
      Init == x = 0
      Next == x' = x + 1
      Small == 1 \\div 0 = 0
      ====
      """
    let result = try check(source, "INIT Init\nNEXT Next\nINVARIANT Small\n")
    XCTAssertEqual(result.status, .error)
    XCTAssertNil(result.violation)
    XCTAssertEqual(result.failure?.message, "The second argument of \\div is 0.")
  }

  func testCheckReportsFailureWhenAssumptionEvaluationFails() throws {
    let source = """
      ---- MODULE ErrorApi ----
      EXTENDS Integers
      ASSUME 1 \\div 0 = 0
      VARIABLE x
      Init == x = 0
      Next == x' = x
      ====
      """
    let result = try check(source, "INIT Init\nNEXT Next\n")
    XCTAssertEqual(result.status, .assumptionViolation)
    XCTAssertNil(result.failure)
    XCTAssertEqual(result.violation?.message, "The second argument of \\div is 0.")
  }

  func testCheckReportsFailureForConfigurationSemanticError() throws {
    let source = """
      ---- MODULE ErrorApi ----
      VARIABLE x
      Init == x = 0
      Next == x' = x
      ====
      """
    let result = try check(source, "INIT Missing\nNEXT Next\n")
    XCTAssertEqual(result.status, .error)
    XCTAssertNotNil(result.failure)
    XCTAssertTrue(result.failure?.message.contains("Missing") ?? false)
  }

  func testCheckReportsFailureForModuleSemanticError() throws {
    let source = """
      ---- MODULE ErrorApi ----
      VARIABLE x
      Init == x = 0
      Next == x' = missing
      ====
      """
    let result = try check(source, "INIT Init\nNEXT Next\n")
    XCTAssertEqual(result.status, .error)
    XCTAssertNotNil(result.failure)
    XCTAssertFalse(result.failure?.message.isEmpty ?? true)
  }

  func testCompileThrowsForParseAndConfigurationErrors() {
    XCTAssertThrowsError(
      try TLA.compile(source: "---- MODULE Bad ----\nInit ==\n====\n", fileName: "Bad.tla")
    ) { error in
      guard case .syntax? = error as? TLA.ApiError else {
        return XCTFail("expected TLA.ApiError.syntax, got \(error)")
      }
    }
    XCTAssertThrowsError(
      try TLA.compile(
        source: "---- MODULE Bad ----\nVARIABLE x\nInit == x = 0\n====\n",
        fileName: "Bad.tla", config: "INIT")
    ) { error in
      guard case .config? = error as? TLA.ApiError else {
        return XCTFail("expected TLA.ApiError.config, got \(error)")
      }
    }
  }

  func testSwiftIsCheckedOnAThreadWithASmallStack() throws {
    let source = """
      var n = 0
      func up() { if n < 3 { n += 1 } }
      /// @always
      func isPositive() -> Bool { n >= 0 }
      """
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).swift")
    try source.write(to: file, atomically: true, encoding: .utf8)
    defer { do { try FileManager.default.removeItem(at: file) } catch { XCTFail("\(error)") } }
    let done = DispatchSemaphore(value: 0)
    let thread = Thread {
      do {
        _ = try TLA.compile(source: source, fileName: "Counter.swift")
        let spec = try TLA.compile(files: [file.path])
        XCTAssertEqual(TLA.check(spec).status, .success)
      } catch { XCTFail("\(error)") }
      done.signal()
    }
    // Less than the 512 KB of a thread that runs async code on macOS.
    thread.stackSize = 160 * 1024
    thread.start()
    done.wait()
  }

  func testCompileReadsSwiftFilesTogether() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID())")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { do { try FileManager.default.removeItem(at: folder) } catch { XCTFail("\(error)") } }
    func write(_ name: String, _ text: String) throws -> String {
      let file = folder.appendingPathComponent(name)
      try text.write(to: file, atomically: true, encoding: .utf8)
      return file.path
    }
    let app = try write(
      "Counter.swift", "var n = 0\nfunc up() { if n < 3 { n += 1 } }\n")
    let rules = try write("Rules.swift", "/// @always\nfunc isPositive() -> Bool { n >= 0 }\n")
    let tight = try write("Tight.swift", "/// @always\nfunc isLow() -> Bool { n < 3 }\n")
    let spec = try TLA.compile(files: [app, rules])
    XCTAssertEqual(TLA.check(spec).status, .success)
    let violation = TLA.check(try TLA.compile(files: [app, tight])).violation
    XCTAssertEqual(violation?.name, "isLow")
    XCTAssertEqual(violation?.trace.count, 4)
    let notes = try await TLA.prove(spec, options: .init(isCacheDisabled: true)).notes
    XCTAssertTrue(notes.contains { $0.contains("completed calls") }, "\(notes)")
    XCTAssertThrowsError(try TLA.compile(files: []))
    XCTAssertThrowsError(try TLA.compile(files: ["Counter.tla"]))
  }
}
