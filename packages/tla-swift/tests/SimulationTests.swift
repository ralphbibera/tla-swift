import XCTest

@testable import TLA

final class SimulationTests: XCTestCase {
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

  private struct SimRun {
    var exitCode: Int
    var lastCode: Int
    var trace: [TraceStep]
    var statistics: SimulationStatistics?
    var output: String
  }

  private func runSimulation(
    _ source: String, _ config: String,
    seed: Int64, traceDepth: Int, traceLimit: Int,
    aril: Int = 0, continuesAfterViolation: Bool = false,
    diffTrace: Bool = false, behaviorFile: String? = nil, tool: Bool = false
  ) throws -> SimRun {
    var check = CheckOptions(source: .text(source), config: .text(config))
    check.loadModule = { name in name == "Sim" ? source : nil }
    check.seed = seed
    check.isTool = tool
    check.isContinued = continuesAfterViolation
    check.isDiffTrace = diffTrace
    check.files.writeFile = { path, bytes in
      try Data(bytes).write(to: URL(fileURLWithPath: path))
    }
    var lastCode = 0
    var trace: [TraceStep] = []
    var statistics: SimulationStatistics?
    var lines: [String] = []
    let printer = createMessagePrinter(
      MessagePrinterOptions(isTool: tool, isDiffTrace: diffTrace))
    check.onProgress = { progress in
      if case .violation(let violation) = progress {
        lastCode = MessageCode.temporalPropertyViolated
        trace = violation.violation.trace
        _ = try printViolation(violation.status, violation.violation, printer)
      }
    }
    let options = SimulationOptions(
      check: check,
      traceDepth: traceDepth,
      traceCount: BigInteger(traceLimit),
      aril: BigInteger(aril),
      isGenerating: false,
      scheduler: .random,
      isDiffTrace: diffTrace,
      behaviorFile: behaviorFile,
      onSimulation: { event in
        switch event {
        case .message(let code, let level, let message, let toolMessage):
          if level == .error || code == MessageCode.noInitialStates
            || code == MessageCode.noInitialStatesInModel
          {
            if lastCode == 0 || !continuesAfterViolation { lastCode = code }
          }
          let body = tool ? toolMessage : message
          if tool {
            lines.append(
              "@!@!@STARTMSG \(code):\(level.rawValue) @!@!@\n\(body)\n@!@!@ENDMSG \(code) @!@!@")
          } else {
            lines.append(body)
          }
        case .behavior(let steps, let levels, let printedStates, let printFailure, _):
          trace = steps
          if !steps.isEmpty { lines.append("The behavior up to this point is:") }
          for index in 0..<steps.count where index < printedStates.count {
            let step = steps[index]
            let header = step.label.map { "<\($0)>" } ?? "<Initial predicate>"
            lines.append("State \(levels[index]): \(header)\n\(printedStates[index])")
          }
          if let printFailure { lines.append(printFailure) }
        case .errorState(let state, let level):
          trace = [TraceStep(action: nil, label: nil, state: state)]
          lines.append("The error state is:\n\(try formatState(state, nil, level))")
        case .coverage, .traceSpec:
          break
        case .progress(let stats):
          statistics = stats
          if tool {
            lines.append(
              "@!@!@STARTMSG \(MessageCode.simulationProgress):0 @!@!@\nProgress(\(stats.traces)) at 0: \(stats.generatedStates) states generated, -1 distinct states found, -1 states left on queue.\n@!@!@ENDMSG \(MessageCode.simulationProgress) @!@!@"
            )
          } else {
            lines.append(
              "Progress: \(stats.generatedStates) states checked, \(stats.traces) traces generated")
          }
        case .summary(let stats):
          statistics = stats
          if tool {
            lines.append(
              "@!@!@STARTMSG \(MessageCode.simulationProgress):0 @!@!@\nProgress(\(stats.traces)) at 0: \(stats.generatedStates) states generated, -1 distinct states found, -1 states left on queue.\n@!@!@ENDMSG \(MessageCode.simulationProgress) @!@!@"
            )
          }
          lines.append(
            "The number of states generated: \(stats.generatedStates)\nSimulation using seed \(stats.seed) and aril \(stats.aril.clamped)"
          )
        }
      }
    )
    let (exitCode, printed) = try captureStdout { try simulate(options) }
    var combined =
      printed.isEmpty
      ? [] : printed.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    if combined.last == "" { combined.removeLast() }
    return SimRun(
      exitCode: exitCode, lastCode: lastCode, trace: trace, statistics: statistics,
      output: (combined + lines).joined(separator: "\n"))
  }

  private func values(_ run: SimRun, _ name: String) -> [Int] {
    run.trace.compactMap { step in
      guard let index = step.state.names.firstIndex(where: { $0.text == name }),
        index < step.state.values.count,
        case .number(let number) = step.state.values[index]
      else { return nil }
      return number
    }
  }

  func testToolModeSummaryPrintsProgressLine() throws {
    let source = #"""
      ---- MODULE Sim ----
      EXTENDS Naturals
      VARIABLE x
      Init == x = 0
      Next == x' \in 0..2
      ====
      """#
    let result = try runSimulation(
      source, "INIT Init\nNEXT Next", seed: 4, traceDepth: 4, traceLimit: 3, tool: true)
    XCTAssertEqual(result.exitCode, 0, result.output)
    let progressLines =
      result.output.components(separatedBy: "@!@!@STARTMSG 2209:0 @!@!@").count - 1
    XCTAssertEqual(progressLines, 2, result.output)
  }

  func testSummaryFollowsFinalProgress() throws {
    let source = #"""
      ---- MODULE Sim ----
      EXTENDS Naturals
      VARIABLE x
      Init == x = 0
      Next == x' \in 0..2
      ====
      """#
    let result = try runSimulation(
      source, "INIT Init\nNEXT Next", seed: 2, traceDepth: 4, traceLimit: 1)
    XCTAssertEqual(result.exitCode, 0, result.output)
    let summary = result.output.range(of: "The number of states generated:")?.lowerBound
    let progress = result.output.range(of: "Progress: ", options: .backwards)?.lowerBound
    XCTAssertNotNil(summary, result.output)
    XCTAssertNotNil(progress, result.output)
    if let summary, let progress {
      XCTAssertLessThan(progress, summary, result.output)
    }
  }

  func testSummaryPrecedesFinalProgressOnViolation() throws {
    let source = #"""
      ---- MODULE Sim ----
      EXTENDS Naturals
      VARIABLE x
      Init == x = 0
      Next == x' = (x + 1) % 2
      Inv == x = 0
      ====
      """#
    let result = try runSimulation(
      source, "INIT Init\nNEXT Next\nINVARIANT Inv", seed: 2, traceDepth: 4, traceLimit: 1)
    XCTAssertNotEqual(result.exitCode, 0, result.output)
    let summary = result.output.range(of: "The number of states generated:")?.lowerBound
    let progress = result.output.range(of: "Progress: ", options: .backwards)?.lowerBound
    XCTAssertNotNil(summary, result.output)
    XCTAssertNotNil(progress, result.output)
    if let summary, let progress {
      XCTAssertLessThan(summary, progress, result.output)
    }
  }

  func testJavaRandomStreamMatchesReferenceValues() {
    let random = JavaRandom(4)
    XCTAssertEqual(random.nextDouble(), 0.7306094602878371, accuracy: 1e-15)
    XCTAssertEqual(random.nextDouble(), 0.9187140138555101, accuracy: 1e-15)
    XCTAssertEqual(random.nextDouble(), 0.9186071189908658, accuracy: 1e-15)

    let longRandom = JavaRandom(4)
    XCTAssertEqual(longRandom.nextLong(), -4_969_378_402_838_085_704)
    let zeroRandom = JavaRandom(0)
    XCTAssertEqual(zeroRandom.nextLong(), -4_962_768_465_676_381_896)

    let arilRandom = JavaRandom(4)
    _ = arilRandom.nextDouble()
    XCTAssertEqual(arilRandom.nextLong(), -1_499_461_942_424_923_123)

    let primeRandom = JavaRandom(4)
    XCTAssertEqual(nextPrime(primeRandom), 1_290_631)
  }

  private func runBehaviorValues(
    _ source: String, _ config: String,
    seed: Int64, traceDepth: Int, traceLimit: Int, aril: Int = 0
  ) throws -> (SimRun, [Int]) {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
      UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let prefix = directory.appendingPathComponent("trace").path
    let result = try runSimulation(
      source, config, seed: seed, traceDepth: traceDepth, traceLimit: traceLimit, aril: aril,
      behaviorFile: prefix)
    let text = try String(contentsOfFile: prefix + "_0_0", encoding: .utf8)
    let extracted = text.components(separatedBy: "\n").compactMap { line -> Int? in
      guard line.hasPrefix("x = ") else { return nil }
      return Int(line.dropFirst(4))
    }
    return (result, extracted)
  }

  func testSeedTwoFollowsReferenceSuccessorSequenceWithinDepth() throws {
    let source = """
      ---- MODULE Sim ----
      EXTENDS Naturals
      VARIABLE x
      Init == x = 0
      Next == x' \\in 0..2
      ====
      """
    let (result, xs) = try runBehaviorValues(
      source, "INIT Init\nNEXT Next", seed: 2, traceDepth: 4, traceLimit: 1)
    XCTAssertEqual(result.exitCode, 0, result.output)
    XCTAssertEqual(xs, [0, 2, 0, 2, 0])
    XCTAssertEqual(result.statistics?.generatedStates, 13)
    XCTAssertEqual(result.statistics?.traces, 1)
  }

  func testArilAdvancesTheSeedLikeTLC() throws {
    let source = """
      ---- MODULE Sim ----
      EXTENDS Naturals
      VARIABLE x
      Init == x = 0
      Next == x' \\in 0..2
      ====
      """
    let (result, xs) = try runBehaviorValues(
      source, "INIT Init\nNEXT Next", seed: 4, traceDepth: 4, traceLimit: 1, aril: 1)
    XCTAssertEqual(result.exitCode, 0, result.output)
    XCTAssertEqual(xs, [0, 1, 2, 0, 2])
    XCTAssertEqual(result.statistics?.aril, BigInteger(1))
  }

  func testDepthBoundsTransitionsNotStates() throws {
    let source = """
      ---- MODULE Sim ----
      EXTENDS Naturals
      VARIABLE x
      Init == x = 0
      Next == x' = x + 1
      ====
      """
    let (result, xs) = try runBehaviorValues(
      source, "INIT Init\nNEXT Next", seed: 4, traceDepth: 2, traceLimit: 1)
    XCTAssertEqual(result.exitCode, 0, result.output)
    XCTAssertEqual(xs, [0, 1, 2])
    XCTAssertEqual(result.statistics?.generatedStates, 3)
  }

  func testTraceLimitControlsTraceCountAndZeroStillRunsOneTrace() throws {
    let source = """
      ---- MODULE Sim ----
      EXTENDS Naturals
      VARIABLE x
      Init == x = 0
      Next == x' = (x + 1) % 3
      ====
      """
    let three = try runSimulation(
      source, "INIT Init\nNEXT Next", seed: 4, traceDepth: 3, traceLimit: 3)
    XCTAssertEqual(three.exitCode, 0, three.output)
    XCTAssertEqual(three.statistics?.generatedStates, 10)
    XCTAssertEqual(three.statistics?.traces, 3)

    let zero = try runSimulation(
      source, "INIT Init\nNEXT Next", seed: 4, traceDepth: 3, traceLimit: 0)
    XCTAssertEqual(zero.exitCode, 0, zero.output)
    XCTAssertEqual(zero.statistics?.generatedStates, 4)
    XCTAssertEqual(zero.statistics?.traces, 1)
  }

  func testDeadlockReportsCodeAndBehavior() throws {
    let source = """
      ---- MODULE Sim ----
      EXTENDS Naturals
      VARIABLE x
      Init == x = 0
      Next == x < 2 /\\ x' = x + 1
      ====
      """
    let result = try runSimulation(
      source, "INIT Init\nNEXT Next", seed: 4, traceDepth: 5, traceLimit: 1)
    XCTAssertEqual(result.lastCode, 2114, result.output)
    XCTAssertEqual(values(result, "x"), [0, 1, 2])
    XCTAssertEqual(result.statistics?.generatedStates, 3)
    XCTAssertTrue(result.output.contains("Deadlock reached."), result.output)
  }

  func testInvariantViolationOnSuccessorAndInitialState() throws {
    let source = """
      ---- MODULE Sim ----
      EXTENDS Naturals
      VARIABLE x
      Init == x = 0
      Next == x' = x + 1
      Inv == x < 2
      ====
      """
    let result = try runSimulation(
      source, "INIT Init\nNEXT Next\nINVARIANT Inv", seed: 4, traceDepth: 5, traceLimit: 1)
    XCTAssertEqual(result.lastCode, 2110, result.output)
    XCTAssertEqual(values(result, "x"), [0, 1, 2])
    XCTAssertTrue(result.output.contains("Invariant Inv is violated."), result.output)

    let initialSource = """
      ---- MODULE Sim ----
      VARIABLE x
      Init == x = 0
      Next == x' = x
      Inv == x = 1
      ====
      """
    let initial = try runSimulation(
      initialSource, "INIT Init\nNEXT Next\nINVARIANT Inv", seed: 4, traceDepth: 5, traceLimit: 1)
    XCTAssertEqual(initial.lastCode, 2107, initial.output)
    XCTAssertTrue(initial.output.contains("x = 0"), initial.output)
    XCTAssertTrue(initial.output.contains("violated by the initial state"), initial.output)
  }

  func testNoInitialStateAndConstraintFiltering() throws {
    let emptySource = """
      ---- MODULE Sim ----
      VARIABLE x
      Init == x = 0 /\\ x = 1
      Next == x' = x
      ====
      """
    let empty = try runSimulation(
      emptySource, "INIT Init\nNEXT Next", seed: 4, traceDepth: 3, traceLimit: 1)
    XCTAssertEqual(empty.lastCode, 2118, empty.output)
    XCTAssertTrue(empty.output.contains("Computed 0 initial states..."), empty.output)
    XCTAssertTrue(empty.trace.isEmpty)

    let constrainedSource = """
      ---- MODULE Sim ----
      EXTENDS Naturals
      VARIABLE x
      Init == x \\in 0..1
      Next == x' = x
      Constraint == x = 2
      ====
      """
    let constrained = try runSimulation(
      constrainedSource, "INIT Init\nNEXT Next\nCONSTRAINT Constraint",
      seed: 4, traceDepth: 3, traceLimit: 1)
    XCTAssertEqual(constrained.lastCode, 2256, constrained.output)
    XCTAssertTrue(constrained.output.contains("Computed 2 initial states..."), constrained.output)
    XCTAssertTrue(constrained.trace.isEmpty)
  }

  func testDisabledActionRetriesUsingNextPrime() throws {
    let source = """
      ---- MODULE Sim ----
      VARIABLE x
      Init == x = 0
      Next == (x = 1 /\\ x' = 1) \\/ (x = 0 /\\ x' = 2)
      ====
      """
    let (result, xs) = try runBehaviorValues(
      source, "INIT Init\nNEXT Next", seed: 4, traceDepth: 1, traceLimit: 1)
    XCTAssertEqual(result.exitCode, 0, result.output)
    XCTAssertEqual(xs, [0, 2])
    XCTAssertEqual(result.statistics?.generatedStates, 2)
  }

  func testStutteringStatesAreOmittedFromReportedTrace() throws {
    let source = """
      ---- MODULE Sim ----
      EXTENDS Naturals
      VARIABLES x, y
      Init == x = 0 /\\ y = 0
      Move == x' = x + 1 /\\ y' = y
      Stay == x' = x /\\ y' = y
      Next == Move \\/ Stay
      Inv == x < 2
      ====
      """
    let result = try runSimulation(
      source, "INIT Init\nNEXT Next\nINVARIANT Inv", seed: 0, traceDepth: 10, traceLimit: 1)
    XCTAssertEqual(result.lastCode, 2110, result.output)
    XCTAssertEqual(values(result, "x"), [0, 1, 2])
    XCTAssertEqual(result.statistics?.generatedStates, 6)
  }

  func testActionPropertyViolationStopsSimulation() throws {
    let source = """
      ---- MODULE Sim ----
      EXTENDS Naturals
      VARIABLE x
      Init == x = 0
      Next == x' = x + 1
      Prop == [][x < 2]_x
      ====
      """
    let result = try runSimulation(
      source, "INIT Init\nNEXT Next\nPROPERTY Prop", seed: 4, traceDepth: 6, traceLimit: 1)
    XCTAssertEqual(result.lastCode, 2112, result.output)
    XCTAssertEqual(values(result, "x"), [0, 1, 2, 3])
    XCTAssertTrue(result.output.contains("Action property Prop is violated."), result.output)
  }

  func testIncompleteSuccessorIsReportedAndNotCounted() throws {
    let source = """
      ---- MODULE Sim ----
      VARIABLES x, y
      Init == x = 0 /\\ y = 0
      Next == x' = 1
      ====
      """
    let result = try runSimulation(
      source, "INIT Init\nNEXT Next", seed: 4, traceDepth: 2, traceLimit: 1)
    XCTAssertEqual(result.lastCode, 2109, result.output)
    XCTAssertEqual(result.statistics?.generatedStates, 1)
    XCTAssertEqual(result.trace.count, 2)
  }

  func testNegativeDepthMeansUnbounded() throws {
    let source = """
      ---- MODULE Sim ----
      EXTENDS Naturals
      VARIABLE x
      Init == x = 0
      Next == x' = x + 1
      Inv == x < 3
      ====
      """
    let result = try runSimulation(
      source, "INIT Init\nNEXT Next\nINVARIANT Inv", seed: 4, traceDepth: -1, traceLimit: 1)
    XCTAssertEqual(result.lastCode, 2110, result.output)
    XCTAssertEqual(values(result, "x"), [3])
    XCTAssertTrue(result.output.contains("The error state is:"), result.output)
  }

  func testContinueModeRunsAllTracesAndReportsTheFirstViolation() throws {
    let source = """
      ---- MODULE Sim ----
      EXTENDS Naturals
      VARIABLE x
      Init == x = 0
      Next == x' = x + 1
      Inv == x < 2
      ====
      """
    let result = try runSimulation(
      source, "INIT Init\nNEXT Next\nINVARIANT Inv",
      seed: 4, traceDepth: 5, traceLimit: 2, continuesAfterViolation: true)
    XCTAssertEqual(result.lastCode, 2110, result.output)
    XCTAssertEqual(result.output.components(separatedBy: "Invariant Inv is violated.").count - 1, 2)
    XCTAssertEqual(result.statistics?.traces, 2)
  }

  func testUnboundedDepthPrintsOnlyTheErrorState() throws {
    let source = """
      ---- MODULE Sim ----
      EXTENDS Naturals
      VARIABLE x
      Init == x = 0
      Next == x' = x + 1
      Inv == x < 2
      ====
      """
    let result = try runSimulation(
      source, "INIT Init\nNEXT Next\nINVARIANT Inv", seed: 4, traceDepth: -1, traceLimit: 1)
    XCTAssertEqual(result.lastCode, 2110, result.output)
    XCTAssertTrue(result.output.contains("The error state is:"), result.output)
    XCTAssertTrue(result.output.contains("x = 2"), result.output)
  }

  func testBehaviorFileMatchesTLCModuleFormat() throws {
    let source = """
      ---- MODULE Sim ----
      EXTENDS Naturals
      VARIABLE x
      Init == x = 0
      Next == x' = (x + 1) % 3
      ====
      """
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
      UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let prefix = directory.appendingPathComponent("trace").path
    let result = try runSimulation(
      source, "INIT Init\nNEXT Next", seed: 4, traceDepth: 2, traceLimit: 1, behaviorFile: prefix)
    XCTAssertEqual(result.exitCode, 0, result.output)
    let text = try String(contentsOfFile: prefix + "_0_0", encoding: .utf8)
    XCTAssertTrue(text.hasPrefix("---------------- MODULE \(prefix)_0_0 -----------------\n"), text)
    XCTAssertTrue(text.contains("STATE_1 == \nx = 0\n"), text)
    XCTAssertTrue(text.hasSuffix("=================================================\n"), text)
  }

  func testDiffTracePrintsOnlyChangedVariables() throws {
    let source = """
      ---- MODULE Sim ----
      EXTENDS Naturals
      VARIABLES x, y
      Init == x = 0 /\\ y = 0
      Move == x' = x + 1 /\\ y' = y
      Stay == x' = x /\\ y' = y
      Next == Move \\/ Stay
      Inv == x < 2
      ====
      """
    let result = try runSimulation(
      source, "INIT Init\nNEXT Next\nINVARIANT Inv",
      seed: 4, traceDepth: 5, traceLimit: 1, diffTrace: true)
    XCTAssertEqual(result.lastCode, 2110, result.output)
    XCTAssertEqual(result.output.components(separatedBy: "y = 0").count - 1, 1, result.output)
    XCTAssertTrue(result.output.contains("/\\ x = 1"), result.output)
  }

  func testTemporalPropertyViolationUsesLiveness() throws {
    let source = """
      ---- MODULE Sim ----
      VARIABLE x
      Init == x = 0
      Next == x' = x
      Spec == Init /\\ [][Next]_x
      Prop == <>(x = 1)
      ====
      """
    let result = try runSimulation(
      source, "SPECIFICATION Spec\nPROPERTY Prop", seed: 4, traceDepth: 3, traceLimit: 1)
    XCTAssertEqual(result.lastCode, 2116, result.output)
    XCTAssertTrue(result.output.contains("Temporal property Prop was violated."), result.output)
    XCTAssertTrue(result.output.contains("Stuttering"), result.output)
  }

  func testSimulationLeadsToViolationUsesTraceTableau() throws {
    let source = """
      ---- MODULE Sim ----
      EXTENDS Naturals
      VARIABLE x
      Init == x = 0
      Next == x' = (x + 1) % 3
      Spec == Init /\\ [][Next]_x /\\ WF_x(Next)
      Prop == x = 1 ~> x = 99
      ====
      """
    for _ in 0..<4 {
      let result = try runSimulation(
        source, "SPECIFICATION Spec\nPROPERTY Prop\nCHECK_DEADLOCK FALSE",
        seed: 4, traceDepth: 6, traceLimit: 1)
      XCTAssertEqual(result.lastCode, 2116, result.output)
      XCTAssertTrue(result.output.contains("Temporal property Prop was violated."), result.output)
    }
  }

  func testSimulationBoxImplicationViolationUsesTraceTableau() throws {
    let source = """
      ---- MODULE Sim ----
      EXTENDS Naturals
      VARIABLE x
      Init == x = 0
      Next == x' = (x + 1) % 3
      Spec == Init /\\ [][Next]_x /\\ WF_x(Next)
      Prop == [](x = 1 => [](x = 1))
      ====
      """
    for _ in 0..<4 {
      let result = try runSimulation(
        source, "SPECIFICATION Spec\nPROPERTY Prop\nCHECK_DEADLOCK FALSE",
        seed: 4, traceDepth: 6, traceLimit: 1)
      XCTAssertEqual(result.lastCode, 2116, result.output)
      XCTAssertTrue(result.output.contains("Temporal property Prop was violated."), result.output)
    }
  }

  func testUnwitnessedPossiblePredicateFails() throws {
    let source = """
      ---- MODULE Sim ----
      EXTENDS Naturals
      VARIABLE x
      Init == x = 0
      Next == x' = (x + 1) % 3
      Pred == x = 9
      ====
      """
    let result = try runSimulation(
      source, "INIT Init\nNEXT Next\n_POSSIBLE Pred", seed: 4, traceDepth: 3, traceLimit: 1)
    XCTAssertEqual(result.lastCode, 2780, result.output)
    XCTAssertTrue(result.output.contains("was never witnessed"), result.output)
  }
}
