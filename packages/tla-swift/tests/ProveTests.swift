import XCTest

import struct TLA.Method

@testable import TLA

final class ProveTests: XCTestCase {
  private func obligation(prover: String, timeLimitMs: Double, isLimitExact: Bool = true)
    throws -> (PrintedObligation, Method)
  {
    let source = """
      ---- MODULE Probe ----
      THEOREM ASSUME NEW CONSTANT P, NEW CONSTANT Q, P /\\ Q PROVE Q /\\ P
        OBVIOUS
      ====
      """
    let results = try getObligations(
      [ObligationSource(file: "Probe.tla", source: source)],
      { name in tlapmLibrary[name].map { ObligationSource(file: "\(name).tla", source: $0) } })
    let printed = try XCTUnwrap(results.first?.obligations.first)
    return (
      printed,
      Method(
        prover: prover, timeLimitMs: timeLimitMs, isLimitExact: isLimitExact, rlimit: nil,
        tactic: nil)
    )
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
        defaultMethods: [input.1], smtCommand: "sleep 5", workers: 1))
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
      [ObligationSource(file: "Probe.tla", source: source)],
      { name in tlapmLibrary[name].map { ObligationSource(file: "\(name).tla", source: $0) } })
    let printed = try XCTUnwrap(results.first?.obligations.first)
    var pragmaNames: [String] = []
    for item in try printed.sequent.context {
      if case .defn(let definition) = item.core,
        case .bpragma(let name, _, _) = definition.definition.core
      {
        pragmaNames.append(name)
      }
    }
    XCTAssertTrue(pragmaNames.contains("SimpleArithmetic"), "\(pragmaNames)")
    XCTAssertTrue(pragmaNames.contains("Zenon"), "\(pragmaNames)")
  }

  func testLargeStackCanBeUsedManyTimes() throws {
    for number in 0..<500 { XCTAssertEqual(try withLargeStack { number }, number) }
  }

  func testLongFormulaFitsOnATaskThread() async throws {
    let parts = (0..<200).map { "(x = \($0))" }.joined(separator: " /\\ ")
    let source = "---- MODULE Probe ----\nTHEOREM \\A x : \(parts)\n  OBVIOUS\n====\n"
    let count = try await Task.detached {
      try getObligations([ObligationSource(file: "Probe.tla", source: source)], { _ in nil })
        .first?.obligations.count
    }.value
    XCTAssertEqual(count, 1)
  }

  func testDeepArithmeticIsProvedOnATaskThread() async throws {
    try requireSolver()
    let sum = String(repeating: "(1 + ", count: 400) + "x" + String(repeating: ")", count: 400)
    let source = """
      ---- MODULE Probe ----
      EXTENDS Integers, TLAPS
      THEOREM \\A x \\in Int : \(sum) = \(sum) BY Z3
      THEOREM \\A x \\in Int : \(sum) = x BY Z3
      ====
      """
    let result = try await TLA.prove(
      TLA.compile(source: source, fileName: "Probe.tla"),
      options: TLA.ProveOptions(isCacheDisabled: true))
    XCTAssertEqual(
      result.obligations.filter { $0.status != .trivial }.map(\.status), [.proved, .failed])
  }

  func testUnreadableSolverAnswerEndsFailed() async throws {
    let input = try obligation(prover: "smt", timeLimitMs: 1000)
    let reports = try await proveObligations(
      [input.0],
      ObligationsOptions(
        defaultMethods: [input.1], smtCommand: "printf 'not an answer'", workers: 1))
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
      [ObligationSource(file: "Probe.tla", source: source)],
      { name in tlapmLibrary[name].map { ObligationSource(file: "\(name).tla", source: $0) } })
    let printed = try XCTUnwrap(results.first?.obligations.first)
    let attempt = ProofAttempt.decided(
      method: Method(
        prover: "ls4", timeLimitMs: 1000, isLimitExact: true, rlimit: nil, tactic: nil),
      verdict: .unsat, ending: .complete, timeUsedMs: 0, proof: "", note: nil, errorOutput: "")
    let report = ObligationProofReport(
      obligation: ProofObligation(
        id: printed.id, location: "", text: "", status: .proved, prover: "ls4", reason: nil),
      attempts: [attempt], warnings: [])
    let theory = try encodeProofTheory("Probe", [report], [printed], BackendSettings())
    XCTAssertFalse(theory.contains("lemma"), theory)
  }

}
