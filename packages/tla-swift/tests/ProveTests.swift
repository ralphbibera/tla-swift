import XCTest
@testable import TLA

final class ProveTests: XCTestCase {
  private func obligation(prover: String, timeLimitMs: Double, isLimitExact: Bool = true)
    throws -> (PrintedObligation, ProofMethod)
  {
    let source = """
      ---- MODULE Probe ----
      THEOREM ASSUME NEW CONSTANT P, NEW CONSTANT Q, P /\\ Q PROVE Q /\\ P
        OBVIOUS
      ====
      """
    let results = try getObligations(
      [ObligationInput(file: "Probe.tla", source: source)],
      { name in TLAPM_LIBRARY[name].map { ObligationInput(file: "\(name).tla", source: $0) } })
    let printed = try XCTUnwrap(results.first?.obligations.first)
    return (
      printed,
      ProofMethod(
        prover: prover, timeLimitMs: timeLimitMs, isLimitExact: isLimitExact, rlimit: nil,
        tactic: nil)
    )
  }

  func testPreparationBugIsReportedAsAFailedObligation() throws {
    let input = try obligation(prover: "smt", timeLimitMs: 1000)
    var warnings: [ObligationWarning] = []
    let result = try getErrorReport(input.0, TlapmBugError()) { warnings.append($0) }
    XCTAssertEqual(result.obligation.status, .failed)
    XCTAssertEqual(result.obligation.reason, "Oops, this seems to be a bug in TLAPM.")
    XCTAssertEqual(result.obligation.id, input.0.id)
    XCTAssertEqual(warnings.count, 1)
  }

  func testFatalProofErrorPropagates() throws {
    let input = try obligation(prover: "smt", timeLimitMs: 1000)
    var warnings: [ObligationWarning] = []
    XCTAssertThrowsError(
      try getErrorReport(input.0, TlaProofError("Invalid number of arguments")) { warnings.append($0) }
    ) { error in
      XCTAssertTrue("\(error)".contains("Invalid number of arguments"), "\(error)")
    }
    XCTAssertTrue(warnings.isEmpty)
  }

  func testMissingSolverEndsUnsupported() async throws {
    let input = try obligation(prover: "z3", timeLimitMs: 1000)
    let path = ProcessInfo.processInfo.environment["PATH"]
    setenv("PATH", "/nonexistent", 1)
    defer {
      if let path { setenv("PATH", path, 1) } else { unsetenv("PATH") }
    }
    let reports = try await proveObligations(
      [input.0],
      ObligationsOptions(defaultMethods: [input.1], workers: 1))
    XCTAssertEqual(reports.count, 1)
    XCTAssertNotEqual(reports[0].obligation.status, .proved)
    XCTAssertTrue(reports[0].obligation.reason?.contains("not installed") == true)
    XCTAssertEqual(reports[0].attempts.first?.isProved, false)
  }

  func testSolverTimeoutEndsFailed() async throws {
    let input = try obligation(prover: "smt", timeLimitMs: 100)
    let reports = try await proveObligations(
      [input.0],
      ObligationsOptions(
        defaultMethods: [input.1], workers: 1, smtCommand: "sleep 5"))
    XCTAssertEqual(reports[0].obligation.status, .failed)
    XCTAssertEqual(reports[0].obligation.reason, "smt timed out after 0.1 s")
    XCTAssertEqual(reports[0].attempts.first?.isProved, false)
  }

  func testTlapsPragmasBecomeBpragmas() throws {
    let source = """
      ---- MODULE Probe ----
      EXTENDS TLAPS
      THEOREM TRUE
        OBVIOUS
      ====
      """
    let results = try getObligations(
      [ObligationInput(file: "Probe.tla", source: source)],
      { name in TLAPM_LIBRARY[name].map { ObligationInput(file: "\(name).tla", source: $0) } })
    let printed = try XCTUnwrap(results.first?.obligations.first)
    var pragmaNames: [String] = []
    for item in printed.sequent.context {
      if case .defn(let definition, _, _, _, _) = item.kind,
        case .bpragma(let name, _, _) = definition.kind
      {
        pragmaNames.append(name)
      }
    }
    XCTAssertTrue(pragmaNames.contains("SimpleArithmetic"), "\(pragmaNames)")
    XCTAssertTrue(pragmaNames.contains("Zenon"), "\(pragmaNames)")
  }

  func testUnreadableSolverAnswerEndsFailed() async throws {
    let input = try obligation(prover: "smt", timeLimitMs: 1000)
    let reports = try await proveObligations(
      [input.0],
      ObligationsOptions(
        defaultMethods: [input.1], workers: 1, smtCommand: "printf 'not an answer'"))
    XCTAssertEqual(reports[0].obligation.status, .failed)
    XCTAssertEqual(reports[0].obligation.reason, "smt answered unknown")
    XCTAssertEqual(reports[0].attempts.first?.isProved, false)
  }
  func testEmptyProofDoesNotWriteLemma() throws {
    let source = """
      ---- MODULE Probe ----
      THEOREM ASSUME NEW CONSTANT P, NEW CONSTANT Q, P /\\ Q PROVE Q /\\ P
        OBVIOUS
      ====
      """
    let results = try getObligations(
      [ObligationInput(file: "Probe.tla", source: source)],
      { name in TLAPM_LIBRARY[name].map { ObligationInput(file: "\(name).tla", source: $0) } })
    let printed = try XCTUnwrap(results.first?.obligations.first)
    let attempt = ProofAttempt.decided(
      method: ProofMethod(
        prover: "ls4", timeLimitMs: 1000, isLimitExact: true, rlimit: nil, tactic: nil),
      verdict: .unsat, ending: .complete, timeUsedMs: 0, proof: "", note: nil, errorOutput: "")
    let report = ObligationProofReport(
      obligation: ProofObligation(
        id: printed.id, location: "", text: "", status: .proved),
      attempts: [attempt], warnings: [])
    let theory = try encodeProofTheory("Probe", [report], [printed], BackendSettings())
    XCTAssertFalse(theory.contains("lemma"), theory)
  }

}
