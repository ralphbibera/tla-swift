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
}
