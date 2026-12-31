import XCTest

@testable import TLA

final class MultiWorkerTests: XCTestCase {
  private struct Outcome: Equatable {
    let exitCode: Int
    let status: CheckStatus
    let generatedStates: Int
    let distinctStates: Int
    let depth: Int
    let violationName: String?
    let printed: String
  }

  private func run(
    _ definitions: String, config: String = "INIT Init\nNEXT Next", workers: Int,
    status: Int
  ) -> Outcome {
    let source = """
      ---- MODULE M ----
      EXTENDS Naturals, Sequences, FiniteSets, TLC
      VARIABLE x, y
      \(definitions)
      ====
      """
    var printed = ""
    var options = CheckOptions(source: .text(source), config: .text(config))
    options.workers = workers
    options.onPrint = { printed += $0 }
    do {
      let result = try parallelCheckWithClock(options, Clock { 0 })
      let exitCode = result.failure?.exitCode ?? tlcExitCodes[result.status] ?? ExitStatus.error
      XCTAssertEqual(exitCode, status, "workers \(workers)\n\(printed)")
      return Outcome(
        exitCode: exitCode,
        status: result.status,
        generatedStates: result.generatedStates,
        distinctStates: result.distinctStates,
        depth: result.depth,
        violationName: result.violation?.name,
        printed: printed)
    } catch {
      XCTFail("workers \(workers) threw \(error)")
      return Outcome(
        exitCode: ExitStatus.error, status: .error, generatedStates: 0, distinctStates: 0,
        depth: 0, violationName: nil, printed: printed)
    }
  }

  func testEmptyUnionNormalizationIsWorkerLocal() {
    setEngineMultiThreaded(true)
    defer { setEngineMultiThreaded(false) }
    DispatchQueue.concurrentPerform(iterations: 8) { _ in
      do {
        let union = try XCTUnwrap(coreOperators.first { $0.name == "UNION" })
        let empty = createSortedSet(ValueArray())
        let result = try union.evaluate(ValueArray([.object(empty)]), nil)
        try normalizeDeeply(result)
        try markNormalized(result)
        XCTAssertEqual(try formatValue(result), "{}")
      } catch {
        XCTFail(String(describing: error))
      }
    }
  }

  func testConcurrentBooleanSetHashes() {
    setEngineMultiThreaded(true)
    defer { setEngineMultiThreaded(false) }
    DispatchQueue.concurrentPerform(iterations: 8) { _ in
      do {
        let boolean = try XCTUnwrap(coreOperators.first { $0.name == "BOOLEAN" })
        let result = try boolean.evaluate(ValueArray(), nil)
        let expected = createSortedSet(ValueArray([.boolean(false), .boolean(true)]))
        XCTAssertEqual(try getValueHash(result), try getValueHash(.object(expected)))
      } catch {
        XCTFail(String(describing: error))
      }
    }
  }

  func testBooleanSetInWorkerStates() {
    let definitions = #"""
      Init == x \in 1..32 /\ y = {}
      Next == x' = x /\ y' = BOOLEAN
      """#
    let parallel = run(definitions, workers: 4, status: 0)
    XCTAssertEqual(parallel.distinctStates, 64)
    XCTAssertEqual(parallel, run(definitions, workers: 1, status: 0))
  }

  func testGridSearchMatchesOneWorker() {
    let definitions = #"""
      Init == x = 0 /\ y = 0
      Next == \/ (x' = x + 1 /\ y' = y /\ x < 20)
              \/ (y' = y + 1 /\ x' = x /\ y < 20)
              \/ (x' = x /\ y' = y /\ x = 20 /\ y = 20)
      Inv == x + y <= 40
      """#
    let config = "INIT Init\nNEXT Next\nINVARIANT Inv"
    let baseline = run(definitions, config: config, workers: 1, status: 0)
    XCTAssertEqual(baseline.distinctStates, 441)
    for workers in [2, 4] {
      XCTAssertEqual(run(definitions, config: config, workers: workers, status: 0), baseline)
    }
  }

  func testViolationMatchesOneWorker() {
    let definitions = #"""
      Init == x = 0 /\ y = 0
      Next == \/ (x' = x + 1 /\ y' = y /\ x < 20)
              \/ (y' = y + 1 /\ x' = x /\ y < 20)
              \/ (x' = x /\ y' = y /\ x = 20 /\ y = 20)
      Inv == x + y < 13
      """#
    let config = "INIT Init\nNEXT Next\nINVARIANT Inv"
    let baseline = run(definitions, config: config, workers: 1, status: 12)
    for workers in [2, 4] {
      XCTAssertEqual(run(definitions, config: config, workers: workers, status: 12), baseline)
    }
  }

  func testPrintingFallsBackToSequentialSearch() {
    let definitions = #"""
      Init == x = 0 /\ y = 0
      Next == x' = (x + 1) % 4 /\ y' = (y + 1) % 3 /\ PrintT(x' + y')
      """#
    let baseline = run(definitions, workers: 1, status: 0)
    for workers in [2, 4] {
      XCTAssertEqual(run(definitions, workers: workers, status: 0), baseline)
    }
  }

  func testTLCSetRegistersMatchOneWorker() {
    let definitions = #"""
      Init == x = 0 /\ y = 0 /\ TLCSet(1, 0)
      Inc == TLCSet(1, TLCGet(1) + 1)
      Next == Inc /\ x' = (x + 1) % 5 /\ y' = y
      Inv == TLCGet(1) < 4
      """#
    let config = "INIT Init\nNEXT Next\nINVARIANT Inv"
    let baseline = run(definitions, config: config, workers: 1, status: 12)
    for workers in [2, 4] {
      XCTAssertEqual(run(definitions, config: config, workers: workers, status: 12), baseline)
    }
  }
}
