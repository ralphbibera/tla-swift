import XCTest

@testable import TLA

final class MultiWorkerTests: XCTestCase {
  private func run(
    _ definitions: String, config: String = "INIT Init\nNEXT Next", workers: Int,
    status: Int32
  ) -> String {
    let source = """
      ---- MODULE M ----
      EXTENDS Naturals, Sequences, FiniteSets, TLC
      VARIABLE x, y
      \(definitions)
      ====
      """
    var output = ""
    let reporter = Reporter { output += $0 }
    var options = CheckOptions()
    options.workers = workers
    let result = ModelChecker.run(module: "M", config: config, options: options, reporter: reporter)
    { $0 == "M" ? source : nil }
    XCTAssertEqual(result, status, "workers \(workers)\n\(output)")
    return output.replacingOccurrences(
      of: #"\(?\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}\)?"#, with: "(time)", options: .regularExpression)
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
    XCTAssertTrue(baseline.contains("441 distinct states found"), baseline)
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
