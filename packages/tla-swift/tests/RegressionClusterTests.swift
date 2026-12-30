import Foundation
import XCTest

@testable import TLA

final class RegressionClusterTests: XCTestCase {
  private let clock = Clock { 0 }

  func testCoverageEnabledInSimulateAndDepthFirst() throws {
    let source = """
      ---- MODULE CovRegression ----
      EXTENDS Naturals
      VARIABLE x
      Init == x = 0
      Next == x' = (x + 1) % 3
      ====
      """
    var options = CheckOptions(source: .text(source), config: .text("INIT Init\nNEXT Next"))
    options.coverage = 1
    options.seed = 4
    options.onPrint = { _ in }

    var sawSimulationCoverage = false
    let simStatus = try simulate(
      SimulationOptions(
        check: options,
        traceDepth: 4,
        traceCount: BigInteger(2),
        aril: BigInteger(0),
        isGenerating: false,
        scheduler: .random,
        onSimulation: { event in
          if case .coverage = event { sawSimulationCoverage = true }
        },
        clock: clock))
    XCTAssertEqual(simStatus, ExitStatus.success)
    XCTAssertTrue(sawSimulationCoverage)

    var sawDfidCoverage = false
    let dfidCode = try checkDepthFirst(
      DepthFirstOptions(check: options, maxDepth: 4) { event in
        if case .coverage = event { sawDfidCoverage = true }
      })
    XCTAssertEqual(dfidCode, 0)
    XCTAssertTrue(sawDfidCoverage)
  }

  func testLivenessViolationWithViewDoesNotTrapOnEmptyProperties() throws {
    let source = """
      ---- MODULE LivenessViewRegression ----
      EXTENDS Naturals
      VARIABLE x
      Init == x = 0
      Next == x' = 1 - x
      V == 0
      Spec == Init /\\ [][Next]_x
      Prop == <>(x = 1)
      ====
      """
    var options = CheckOptions(
      source: .text(source),
      config: .text("SPECIFICATION Spec\nPROPERTY Prop\nVIEW V"))
    options.onPrint = { _ in }
    let result = try checkSequentially(options, 0, clock)
    XCTAssertEqual(result.status, .livenessViolation)
    let violation = try XCTUnwrap(result.violation)
    XCTAssertEqual(violation.name, violation.properties?.first ?? "")
  }

  func testConcurrentProveAndDeepExprDeallocation() async throws {
    let depth = 10_000
    func buildAndDeallocateDeepExpr() -> Bool {
      var node = Expr(.num(integer: "0", fraction: ""))
      for _ in 0..<depth {
        node = Expr(.parens(node, form: .syntax))
      }
      if case .parens = node.core { return true }
      return false
    }
    XCTAssertTrue(buildAndDeallocateDeepExpr())

    let source = """
      ---- MODULE ConcurrentProve ----
      THEOREM T1 == TRUE OBVIOUS
      THEOREM T2 == ASSUME NEW CONSTANT P, P PROVE P OBVIOUS
      THEOREM T3 == ASSUME NEW CONSTANT P, NEW CONSTANT Q, P /\\ Q PROVE Q /\\ P OBVIOUS
      THEOREM T4 == ASSUME NEW CONSTANT P, P => P PROVE TRUE OBVIOUS
      ====
      """
    var options = ProveOptions(source: source)
    options.workers = 4
    options.cache = .disabled
    let result = try await prove(options)
    XCTAssertEqual(result.obligations.count, 4)
  }

  func testMultiWorkerParityMatchesSequential() throws {
    let source = """
      ---- MODULE GridParity ----
      EXTENDS Naturals
      VARIABLES x, y
      Init == x = 0 /\\ y = 0
      Next == \\/ (x' = x + 1 /\\ y' = y /\\ x < 10)
              \\/ (y' = y + 1 /\\ x' = x /\\ y < 10)
              \\/ (x' = x /\\ y' = y /\\ x = 10 /\\ y = 10)
      Inv == x + y <= 20
      ====
      """
    func makeOptions(workers: Int) -> CheckOptions {
      var options = CheckOptions(
        source: .text(source),
        config: .text("INIT Init\nNEXT Next\nINVARIANT Inv"))
      options.workers = workers
      options.onPrint = { _ in }
      return options
    }

    let baseline = try checkSequentially(makeOptions(workers: 1), 0, clock)
    XCTAssertEqual(baseline.status, .success)
    XCTAssertEqual(baseline.distinctStates, 121)

    for workers in [1, 2, 4] {
      let parallel = try parallelCheckWithClock(makeOptions(workers: workers), clock)
      XCTAssertEqual(parallel.status, baseline.status, "workers=\(workers)")
      XCTAssertEqual(parallel.generatedStates, baseline.generatedStates, "workers=\(workers)")
      XCTAssertEqual(parallel.distinctStates, baseline.distinctStates, "workers=\(workers)")
      XCTAssertEqual(parallel.depth, baseline.depth, "workers=\(workers)")
    }
  }

  func testProveDeepLetOnCooperativeThreadPool() async throws {
    let definitions = (0..<70).map { index in
      index == 0 ? "d0 == 1" : "d\(index) == d\(index - 1)"
    }.joined(separator: "\n    ")
    let source = """
      ---- MODULE DeepLetProve ----
      EXTENDS TLAPS
      THEOREM DeepLet ==
        LET
          \(definitions)
        IN d69 = 1
      OBVIOUS
      ====
      """
    let results = try getObligations(
      [ObligationSource(file: "DeepLetProve.tla", source: source)],
      { name in tlapmLibrary[name].map { ObligationSource(file: "\(name).tla", source: $0) } },
      ObligationOptions())
    let obligations = results.flatMap(\.obligations)
    let reports = try await proveObligations(obligations, ObligationsOptions(isProving: false))
    XCTAssertEqual(reports.count, 1)
  }

  func testProveObligationsDoesNotLoseRunningCleanupRace() async throws {
    let source = """
      ---- MODULE FastSettleRace ----
      THEOREM T1 == TRUE OBVIOUS
      THEOREM T2 == TRUE OBVIOUS
      ====
      """
    let results = try getObligations(
      [ObligationSource(file: "FastSettleRace.tla", source: source)],
      { name in tlapmLibrary[name].map { ObligationSource(file: "\(name).tla", source: $0) } },
      ObligationOptions())
    let obligations = results.flatMap(\.obligations)
    for _ in 0..<200 {
      let reports = try await proveObligations(
        obligations, ObligationsOptions(workers: 1, isProving: false))
      XCTAssertEqual(reports.count, 2)
    }
  }

  private func captureStdout(_ body: () throws -> Int) throws -> (Int, String) {
    var stdoutPipe: [Int32] = [0, 0]
    guard pipe(&stdoutPipe) == 0 else {
      return (try body(), "")
    }
    let savedStdout = dup(STDOUT_FILENO)
    fflush(stdout)
    dup2(stdoutPipe[1], STDOUT_FILENO)
    close(stdoutPipe[1])
    let result = Result { try body() }
    fflush(stdout)
    dup2(savedStdout, STDOUT_FILENO)
    close(savedStdout)
    let data = FileHandle(fileDescriptor: stdoutPipe[0], closeOnDealloc: true).readDataToEndOfFile()
    return (try result.get(), String(decoding: data, as: UTF8.self))
  }

  private func runAssumeSpec(_ source: String) throws -> CheckStatus {
    let options = CheckOptions(source: .text(source), config: .text(""))
    return try checkSequentially(options, 0, clock).status
  }

  func testRandomSubsetSetHandlesNaNProbability() throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("tla-nan-subset-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }
    let specPath = tempDir.appendingPathComponent("NaNRandomSubset.tla").path
    let cfgPath = tempDir.appendingPathComponent("NaNRandomSubset.cfg").path
    let randomizationPath = tempDir.appendingPathComponent("Randomization.tla").path
    let randomizationSource = """
      ---- MODULE Randomization ----
      RandomSubsetSet(k, p, S) == "replaced by tlc2.module.Randomization"
      ====
      """
    let source = """
      ---- MODULE NaNRandomSubset ----
      EXTENDS Randomization
      ASSUME RandomSubsetSet(1, "NaN", {1}) \\subseteq {{}, {1}}
      ====
      """
    try writeJavaFile(randomizationPath, Array(randomizationSource.utf8))
    try writeJavaFile(specPath, Array(source.utf8))
    try writeJavaFile(cfgPath, [])
    let modulesDir = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .appendingPathComponent("modules").path
    let java = JavaProperties(
      systemProperties: OrderedMap(), libraries: [tempDir.path, modulesDir])
    let (exitCode, _) = try captureStdout {
      try checkSpecs(["-config", cfgPath, specPath], java)
    }
    XCTAssertEqual(exitCode, 0)
  }

  func testUserFileCapturesPrintOutputAndKeepsTlcMessagesOnStdout() throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("tla-userfile-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }
    let specPath = tempDir.appendingPathComponent("UserFileSpec.tla").path
    let cfgPath = tempDir.appendingPathComponent("UserFileSpec.cfg").path
    let userFilePath = tempDir.appendingPathComponent("user.out").path
    let spec = """
      ---- MODULE UserFileSpec ----
      EXTENDS TLC
      ASSUME PrintT("hello-userfile")
      ====
      """
    try writeJavaFile(specPath, Array(spec.utf8))
    try writeJavaFile(cfgPath, [])
    let modulesDir = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .appendingPathComponent("modules").path
    let java = JavaProperties(
      systemProperties: OrderedMap(), libraries: [tempDir.path, modulesDir])
    let (exitCode, stdoutText) = try captureStdout {
      try checkSpecs(["-tool", "-config", cfgPath, "-userFile", userFilePath, specPath], java)
    }
    XCTAssertEqual(exitCode, 0)
    XCTAssertTrue(stdoutText.contains("2190:0"), stdoutText)
    XCTAssertFalse(stdoutText.contains("hello-userfile"), stdoutText)
    let userOutput = try tlcReadUtf8File(userFilePath)
    XCTAssertTrue(userOutput.contains("hello-userfile"), userOutput)
  }

  func testPosixFileOperationsReportExpectedErrors() throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("tla-posix-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }
    let filePath = tempDir.appendingPathComponent("plain.txt").path
    try writeJavaFile(filePath, Array("ok".utf8))
    XCTAssertEqual(try tlcReadUtf8File(filePath), "ok")
    XCTAssertThrowsError(try writeJavaFile(".", [1])) { error in
      XCTAssertEqual((error as? TlaFileError)?.code, "EISDIR")
    }
    XCTAssertThrowsError(try tlcReadBytes(".")) { error in
      XCTAssertEqual((error as? TlaFileError)?.code, "EISDIR")
    }
    XCTAssertThrowsError(try writeJavaFile("\(filePath)/child", [1])) { error in
      XCTAssertEqual((error as? TlaFileError)?.code, "ENOTDIR")
    }
    XCTAssertNoThrow(try makeJavaDirectory("\(filePath)/child"))
  }

  func testHugeIntervalIntersectionFastAndPreservesComparisonError() throws {
    let emptyIntervals = """
      ---- MODULE HugeCapIntervals ----
      EXTENDS Integers
      ASSUME ((3 .. 2147483647) \\cap (0 .. 1)) = {}
      ====
      """
    XCTAssertEqual(try runAssumeSpec(emptyIntervals), .success)

    let emptySet = """
      ---- MODULE HugeCapSet ----
      EXTENDS Integers
      ASSUME ((7 .. 2147483647) \\cap ({1, 2} \\ {x \\in 1..3 : x > 1})) = {}
      ====
      """
    XCTAssertEqual(try runAssumeSpec(emptySet), .success)

    let incomparable = """
      ---- MODULE HugeCapBad ----
      EXTENDS Integers
      ASSUME ((1 .. 2147483647) \\cap {"a"}) = {}
      ====
      """
    XCTAssertEqual(try runAssumeSpec(incomparable), .assumptionViolation)
  }

  func testStreamedFunctionDomainTotalAndPartialArithmetic() throws {
    let total = """
      ---- MODULE StreamedTotal ----
      EXTENDS Integers
      ASSUME \\E x \\in DOMAIN [n \\in 1..2147483647 |-> n \\div 2147483647] : x = 1
      ====
      """
    XCTAssertEqual(try runAssumeSpec(total), .success)

    let divByZero = """
      ---- MODULE StreamedDivZero ----
      EXTENDS Integers
      ASSUME \\E x \\in DOMAIN [n \\in 0..2147483647 |-> 1 \\div n] : x = 1
      ====
      """
    XCTAssertEqual(try runAssumeSpec(divByZero), .assumptionViolation)

    let overflowAdd = """
      ---- MODULE StreamedAddOverflow ----
      EXTENDS Integers
      ASSUME \\E x \\in DOMAIN [n \\in 1..2147483647 |-> n + 2147483646] : x = 1
      ====
      """
    XCTAssertEqual(try runAssumeSpec(overflowAdd), .assumptionViolation)

    let overflowDiv = """
      ---- MODULE StreamedDivOverflow ----
      EXTENDS Integers
      ASSUME \\E x \\in DOMAIN [n \\in (-2147483647 - 1)..2147483647 |-> n \\div (-1)] : x = 1
      ====
      """
    XCTAssertEqual(try runAssumeSpec(overflowDiv), .assumptionViolation)
  }

  func testPickSuccessorExploredDoesNotTrapOnPendingIndex() throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("tla-pick-explored-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }
    let specPath = tempDir.appendingPathComponent("PickExplored.tla").path
    let cfgPath = tempDir.appendingPathComponent("PickExplored.cfg").path
    let spec = """
      ---- MODULE PickExplored ----
      EXTENDS Naturals, TLCExt
      VARIABLES x, y
      vars == <<x, y>>
      Init == x = 0 /\\ y = 0
      Next == \\/ x = 0 /\\ x' = 1 /\\ UNCHANGED y
              \\/ y = 0 /\\ y' = 1 /\\ UNCHANGED x
      Spec == Init /\\ [][Next]_vars /\\ WF_vars(Next)
      Ask == PickSuccessor(FALSE)
      Unmarked == x + y < 2
      Settles == <>[](x + y > 0)
      ====
      """
    let cfg = """
      SPECIFICATION Spec
      ACTION_CONSTRAINT Ask
      INVARIANT Unmarked
      PROPERTY Settles
      """
    try writeJavaFile(specPath, Array(spec.utf8))
    try writeJavaFile(cfgPath, Array(cfg.utf8))
    let inputBytes = Array("y\ny\ne\n".utf8)
    var stdinPipe: [Int32] = [0, 0]
    XCTAssertEqual(pipe(&stdinPipe), 0)
    let savedStdin = dup(STDIN_FILENO)
    _ = inputBytes.withUnsafeBytes { raw in
      write(stdinPipe[1], raw.baseAddress, raw.count)
    }
    close(stdinPipe[1])
    dup2(stdinPipe[0], STDIN_FILENO)
    close(stdinPipe[0])
    defer {
      dup2(savedStdin, STDIN_FILENO)
      close(savedStdin)
    }
    let modulesDir = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .appendingPathComponent("modules").path
    let java = JavaProperties(
      systemProperties: OrderedMap(), libraries: [tempDir.path, modulesDir])
    let (exitCode, _) = try captureStdout {
      try checkSpecs(["-config", cfgPath, specPath], java)
    }
    XCTAssertEqual(exitCode, 0)
  }

  func testRecursiveNextReportsStackOverflowInsteadOfCrashing() throws {
    let source = """
      ---- MODULE RecursiveNextOverflow ----
      EXTENDS Naturals
      VARIABLE x
      Init == x = 0
      RECURSIVE Next
      Next == Next \\/ x' = x \\/ Next
      ====
      """
    let options = CheckOptions(source: .text(source), config: .text("INIT Init\nNEXT Next"))
    let result = try withThreadStackLimit {
      try checkSequentially(options, 0, clock)
    }
    XCTAssertEqual(result.status, .error)
    XCTAssertEqual(result.failure?.code, 1005)
  }

  func testRecursiveLetInPropertyReportsStackOverflow() throws {
    let source = """
      ---- MODULE RecursiveLetProp ----
      EXTENDS Naturals
      VARIABLE x
      Init == x = 0
      Next == x' = (x + 1) % 3
      Spec == Init /\\ [][Next]_x /\\ WF_x(Next)
      Prop == LET RECURSIVE F F == F /\\ <>(x = 1) IN F
      ====
      """
    let options = CheckOptions(
      source: .text(source), config: .text("SPECIFICATION Spec\nPROPERTY Prop"))
    XCTAssertThrowsError(
      try withThreadStackLimit {
        try checkSequentially(options, 0, clock)
      }
    ) { error in
      XCTAssertTrue(error is TlaStackOverflowError, "unexpected error: \(error)")
    }
  }

  func testParallelWorkersDoNotMutateSharedIntervalDomain() throws {
    let source = """
      ---- MODULE TogglesRace ----
      EXTENDS Naturals
      VARIABLE f
      Init == f = [i \\in 1..16 |-> 0]
      Next == \\E i \\in 1..16 : f[i] = 0 /\\ f' = [f EXCEPT ![i] = 1]
      ====
      """
    var options = CheckOptions(
      source: .text(source), config: .text("INIT Init\nNEXT Next\nCHECK_DEADLOCK FALSE"))
    options.workers = 4
    options.onPrint = { _ in }
    let result = try parallelCheckWithClock(options, clock)
    XCTAssertEqual(result.status, .success)
    XCTAssertEqual(result.distinctStates, 65536)
  }

  func testWorkersWithCoverageEmitsOneWorkerProgress() throws {
    let source = """
      ---- MODULE CoverageWorkers ----
      EXTENDS Naturals
      VARIABLE x
      Init == x = 0
      Next == x < 2 /\\ x' = x + 1
      ====
      """
    var sawOneWorker = false
    var options = CheckOptions(
      source: .text(source), config: .text("INIT Init\nNEXT Next\nCHECK_DEADLOCK FALSE"))
    options.workers = 4
    options.coverage = 1
    options.onPrint = { _ in }
    options.onProgress = { progress in
      if case .oneWorker = progress { sawOneWorker = true }
    }
    let result = try parallelCheckWithClock(options, clock)
    XCTAssertEqual(result.status, .success)
    XCTAssertTrue(sawOneWorker)
  }
}
