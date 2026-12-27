import XCTest
@testable import TLA

final class SimulationTests: XCTestCase {
  func testToolModeSummaryPrintsProgressLine() throws {
    let source = #"""
      ---- MODULE Sim ----
      EXTENDS Naturals
      VARIABLE x
      Init == x = 0
      Next == x' \in 0..2
      ====
      """#
    let (_, result, output) = try simulate(
      source, "INIT Init\nNEXT Next",
      SimulationOptions(seed: 4, traceDepth: 4, traceLimit: 3), tool: true)
    XCTAssertEqual(result.errorCode, 0, output)
    let progressLines = output.components(separatedBy: "@!@!@STARTMSG 2209:0 @!@!@").count - 1
    XCTAssertEqual(progressLines, 2, output)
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
    let (_, result, output) = try simulate(
      source, "INIT Init\nNEXT Next",
      SimulationOptions(seed: 2, traceDepth: 4, traceLimit: 1))
    XCTAssertEqual(result.errorCode, 0, output)
    let summary = output.range(of: "The number of states generated:")?.lowerBound
    let progress = output.range(of: "Progress: ", options: .backwards)?.lowerBound
    XCTAssertNotNil(summary, output)
    XCTAssertNotNil(progress, output)
    if let summary, let progress {
      XCTAssertLessThan(progress, summary, output)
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
    let options = SimulationOptions(seed: 2, traceDepth: 4, traceLimit: 1)
    let (_, result, output) = try simulate(
      source, "INIT Init\nNEXT Next\nINVARIANT Inv", options)
    XCTAssertNotEqual(result.errorCode, 0, output)
    let summary = output.range(of: "The number of states generated:")?.lowerBound
    let progress = output.range(of: "Progress: ", options: .backwards)?.lowerBound
    XCTAssertNotNil(summary, output)
    XCTAssertNotNil(progress, output)
    if let summary, let progress {
      XCTAssertLessThan(summary, progress, output)
    }
  }

  private func simulate(
    _ source: String, _ config: String, _ options: SimulationOptions, tool: Bool = false
  ) throws -> (Specification, SimulationResult, String) {
    let parsed = try Config.parse(config)
    let loader = ModuleLoader { name in
      name == "Sim" ? source : StandardModules.read(name)
    }
    let module = try loader.load("Sim")
    let specification = try Specification(module: module, config: parsed)
    var output = ""
    let reporter = Reporter { output += $0 }
    reporter.isToolMode = tool
    let result = CheckSession.$current.withValue(CheckSession(reporter: reporter)) {
      Simulator(specification, options, reporter).run()
    }
    return (specification, result, output)
  }

  private func values(
    _ result: SimulationResult, _ name: String, in specification: Specification
  ) -> [Int32] {
    guard let variable = specification.module.variables.first(where: { $0.name == name }) else {
      return []
    }
    return result.trace.compactMap { step in
      guard let value = step.state[variable], case .integer(let number) = value else {
        return nil
      }
      return number
    }
  }

  func testJavaRandomStreamMatchesReferenceValues() {
    var random = Randomization.JavaRandom(seed: 4)
    XCTAssertEqual(random.nextDouble(), 0.7306094602878371, accuracy: 1e-15)
    XCTAssertEqual(random.nextDouble(), 0.9187140138555101, accuracy: 1e-15)
    XCTAssertEqual(random.nextDouble(), 0.9186071189908658, accuracy: 1e-15)

    var longRandom = Randomization.JavaRandom(seed: 4)
    XCTAssertEqual(longRandom.nextLong(), -4969378402838085704)
    var zeroRandom = Randomization.JavaRandom(seed: 0)
    XCTAssertEqual(zeroRandom.nextLong(), -4962768465676381896)

    var arilRandom = Randomization.JavaRandom(seed: 4)
    _ = arilRandom.nextDouble()
    XCTAssertEqual(arilRandom.nextLong(), -1499461942424923123)

    var primeRandom = Randomization.JavaRandom(seed: 4)
    XCTAssertEqual(primeRandom.nextPrime(), 1290631)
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
    let (specification, result, output) = try simulate(
      source, "INIT Init\nNEXT Next",
      SimulationOptions(seed: 2, traceDepth: 4, traceLimit: 1))
    XCTAssertEqual(result.errorCode, 0, output)
    XCTAssertEqual(values(result, "x", in: specification), [0, 2, 0, 2, 0])
    XCTAssertEqual(result.statistics.generatedStates, 13)
    XCTAssertEqual(result.statistics.traces, 1)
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
    let (specification, result, output) = try simulate(
      source, "INIT Init\nNEXT Next",
      SimulationOptions(seed: 4, traceDepth: 4, traceLimit: 1, aril: 1))
    XCTAssertEqual(result.errorCode, 0, output)
    XCTAssertEqual(values(result, "x", in: specification), [0, 1, 2, 0, 2])
    XCTAssertEqual(result.statistics.aril, 1)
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
    let (specification, result, output) = try simulate(
      source, "INIT Init\nNEXT Next",
      SimulationOptions(seed: 4, traceDepth: 2, traceLimit: 1))
    XCTAssertEqual(result.errorCode, 0, output)
    XCTAssertEqual(values(result, "x", in: specification), [0, 1, 2])
    XCTAssertEqual(result.statistics.generatedStates, 3)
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
    let (_, three, output) = try simulate(
      source, "INIT Init\nNEXT Next",
      SimulationOptions(seed: 4, traceDepth: 3, traceLimit: 3))
    XCTAssertEqual(three.errorCode, 0, output)
    XCTAssertEqual(three.statistics.generatedStates, 10)
    XCTAssertEqual(three.statistics.traces, 3)

    let (_, zero, zeroOutput) = try simulate(
      source, "INIT Init\nNEXT Next",
      SimulationOptions(seed: 4, traceDepth: 3, traceLimit: 0))
    XCTAssertEqual(zero.errorCode, 0, zeroOutput)
    XCTAssertEqual(zero.statistics.generatedStates, 4)
    XCTAssertEqual(zero.statistics.traces, 1)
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
    let (specification, result, output) = try simulate(
      source, "INIT Init\nNEXT Next",
      SimulationOptions(seed: 4, traceDepth: 5, traceLimit: 1))
    XCTAssertEqual(result.errorCode, 2114, output)
    XCTAssertEqual(values(result, "x", in: specification), [0, 1, 2])
    XCTAssertEqual(result.statistics.generatedStates, 3)
    XCTAssertTrue(output.contains("Deadlock reached."), output)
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
    let (specification, result, output) = try simulate(
      source, "INIT Init\nNEXT Next\nINVARIANT Inv",
      SimulationOptions(seed: 4, traceDepth: 5, traceLimit: 1))
    XCTAssertEqual(result.errorCode, 2110, output)
    XCTAssertEqual(values(result, "x", in: specification), [0, 1, 2])
    XCTAssertTrue(output.contains("Invariant Inv is violated."), output)

    let initialSource = """
      ---- MODULE Sim ----
      VARIABLE x
      Init == x = 0
      Next == x' = x
      Inv == x = 1
      ====
      """
    let (initialSpec, initial, initialOutput) = try simulate(
      initialSource, "INIT Init\nNEXT Next\nINVARIANT Inv",
      SimulationOptions(seed: 4, traceDepth: 5, traceLimit: 1))
    XCTAssertEqual(initial.errorCode, 2107, initialOutput)
    XCTAssertEqual(values(initial, "x", in: initialSpec), [0])
    XCTAssertTrue(initialOutput.contains("violated by the initial state"), initialOutput)
  }

  func testNoInitialStateAndConstraintFiltering() throws {
    let emptySource = """
      ---- MODULE Sim ----
      VARIABLE x
      Init == x = 0 /\\ x = 1
      Next == x' = x
      ====
      """
    let (_, empty, emptyOutput) = try simulate(
      emptySource, "INIT Init\nNEXT Next",
      SimulationOptions(seed: 4, traceDepth: 3, traceLimit: 1))
    XCTAssertEqual(empty.errorCode, 2118, emptyOutput)
    XCTAssertEqual(empty.statistics.generatedStates, 0)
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
    let (_, constrained, constrainedOutput) = try simulate(
      constrainedSource, "INIT Init\nNEXT Next\nCONSTRAINT Constraint",
      SimulationOptions(seed: 4, traceDepth: 3, traceLimit: 1))
    XCTAssertEqual(constrained.errorCode, 2256, constrainedOutput)
    XCTAssertEqual(constrained.statistics.generatedStates, 2)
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
    let (specification, result, output) = try simulate(
      source, "INIT Init\nNEXT Next",
      SimulationOptions(seed: 4, traceDepth: 1, traceLimit: 1))
    XCTAssertEqual(result.errorCode, 0, output)
    XCTAssertEqual(values(result, "x", in: specification), [0, 2])
    XCTAssertEqual(result.statistics.generatedStates, 2)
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
    let (specification, result, output) = try simulate(
      source, "INIT Init\nNEXT Next\nINVARIANT Inv",
      SimulationOptions(seed: 0, traceDepth: 10, traceLimit: 1))
    XCTAssertEqual(result.errorCode, 2110, output)
    XCTAssertEqual(values(result, "x", in: specification), [0, 1, 2])
    XCTAssertEqual(result.statistics.generatedStates, 6)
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
    let (specification, result, output) = try simulate(
      source, "INIT Init\nNEXT Next\nPROPERTY Prop",
      SimulationOptions(seed: 4, traceDepth: 6, traceLimit: 1))
    XCTAssertEqual(result.errorCode, 2112, output)
    XCTAssertEqual(values(result, "x", in: specification), [0, 1, 2, 3])
    XCTAssertTrue(output.contains("Action property Prop is violated."), output)
  }

  func testIncompleteSuccessorIsReportedAndNotCounted() throws {
    let source = """
      ---- MODULE Sim ----
      VARIABLES x, y
      Init == x = 0 /\\ y = 0
      Next == x' = 1
      ====
      """
    let (_, result, output) = try simulate(
      source, "INIT Init\nNEXT Next",
      SimulationOptions(seed: 4, traceDepth: 2, traceLimit: 1))
    XCTAssertEqual(result.errorCode, 2109, output)
    XCTAssertEqual(result.statistics.generatedStates, 1)
    XCTAssertEqual(result.trace.count, 2)
    XCTAssertFalse(result.trace.last?.state.isComplete ?? true)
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
    let (specification, result, output) = try simulate(
      source, "INIT Init\nNEXT Next\nINVARIANT Inv",
      SimulationOptions(seed: 4, traceDepth: -1, traceLimit: 1))
    XCTAssertEqual(result.errorCode, 2110, output)
    XCTAssertEqual(values(result, "x", in: specification), [0, 1, 2, 3])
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
    let (_, result, output) = try simulate(
      source, "INIT Init\nNEXT Next\nINVARIANT Inv",
      SimulationOptions(
        seed: 4, traceDepth: 5, traceLimit: 2, continuesAfterViolation: true))
    XCTAssertEqual(result.errorCode, 2110, output)
    XCTAssertEqual(output.components(separatedBy: "Invariant Inv is violated.").count - 1, 2)
    XCTAssertEqual(result.statistics.traces, 2)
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
    let (_, result, output) = try simulate(
      source, "INIT Init\nNEXT Next\nINVARIANT Inv",
      SimulationOptions(seed: 4, traceDepth: -1, traceLimit: 1))
    XCTAssertEqual(result.errorCode, 2110, output)
    XCTAssertTrue(output.contains("The error state is:"), output)
    XCTAssertTrue(output.contains("x = 2"), output)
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
    let (_, result, output) = try simulate(
      source, "INIT Init\nNEXT Next",
      SimulationOptions(seed: 4, traceDepth: 2, traceLimit: 1, behaviorFile: prefix))
    XCTAssertEqual(result.errorCode, 0, output)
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
    let (_, result, output) = try simulate(
      source, "INIT Init\nNEXT Next\nINVARIANT Inv",
      SimulationOptions(seed: 4, traceDepth: 5, traceLimit: 1, diffTrace: true))
    XCTAssertEqual(result.errorCode, 2110, output)
    XCTAssertEqual(output.components(separatedBy: "y = 0").count - 1, 1, output)
    XCTAssertTrue(output.contains("/\\ x = 1"), output)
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
    let (_, result, output) = try simulate(
      source, "SPECIFICATION Spec\nPROPERTY Prop",
      SimulationOptions(seed: 4, traceDepth: 3, traceLimit: 1))
    XCTAssertEqual(result.errorCode, 2116, output)
    XCTAssertTrue(output.contains("Temporal property Prop was violated."), output)
    XCTAssertTrue(output.contains("Stuttering"), output)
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
      let (_, result, output) = try simulate(
        source, "SPECIFICATION Spec\nPROPERTY Prop\nCHECK_DEADLOCK FALSE",
        SimulationOptions(seed: 4, traceDepth: 6, traceLimit: 1))
      XCTAssertEqual(result.errorCode, 2116, output)
      XCTAssertTrue(output.contains("Temporal property Prop was violated."), output)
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
      let (_, result, output) = try simulate(
        source, "SPECIFICATION Spec\nPROPERTY Prop\nCHECK_DEADLOCK FALSE",
        SimulationOptions(seed: 4, traceDepth: 6, traceLimit: 1))
      XCTAssertEqual(result.errorCode, 2116, output)
      XCTAssertTrue(output.contains("Temporal property Prop was violated."), output)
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
    let (_, result, output) = try simulate(
      source, "INIT Init\nNEXT Next\n_POSSIBLE Pred",
      SimulationOptions(seed: 4, traceDepth: 3, traceLimit: 1))
    XCTAssertEqual(result.errorCode, 2780, output)
    XCTAssertTrue(output.contains("was never witnessed"), output)
  }

}
