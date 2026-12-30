import XCTest

@testable import TLA

final class ResultsTests: XCTestCase {
  func testClassifiesDecidedAndStoredAttempts() {
    let method = Method(prover: "z3", timeLimitMs: 5_000)
    let proved = ProofAttempt.decided(
      method: method, verdict: .unsat, ending: .complete, timeUsedMs: 1, proof: nil,
      note: nil, errorOutput: "")
    XCTAssertTrue(isProvedAttempt(proved))
    XCTAssertNil(getFailureReason(proved))

    let timedOut = ProofAttempt.decided(
      method: method, verdict: .unknown, ending: .timedOut, timeUsedMs: 5_000, proof: nil,
      note: nil, errorOutput: "")
    XCTAssertFalse(isProvedAttempt(timedOut))
    XCTAssertEqual(getFailureReason(timedOut), "timeout")

    let refused = ProofAttempt.refused(method: method, reason: "bad input")
    XCTAssertFalse(isProvedAttempt(refused))
    XCTAssertEqual(getFailureReason(refused), "bad input")
    XCTAssertNil(getFailureReason(.unavailable(method: method, warning: "w", shipped: "s")))
  }

  func testStoresProvedAttemptsUnderFingerprintKey() {
    let fingerprint = ProofFingerprint(key: "main", legacyResults: .all)
    let results = openObligationResults(
      ObligationResultsOptions(
        fingerprint: fingerprint, isFingerprinted: true, table: ResultTable(), cache: nil))
    let method = Method(prover: "z3", timeLimitMs: 5_000)
    results.add(
      .decided(
        method: method, verdict: .unsat, ending: .complete, timeUsedMs: 1, proof: nil,
        note: nil, errorOutput: ""),
      nil)
    XCTAssertEqual(results.table.get("main")?.get("z3")?.isProved, true)
    XCTAssertEqual(results.find(method)?.isProved, true)
  }
}
