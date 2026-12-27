import XCTest

@testable import TLA

final class CoverageTests: XCTestCase {
  private let source = """
    ---- MODULE Coverage ----
    EXTENDS Naturals
    VARIABLE x
    Init == x = 0
    Next == x' = (x + 1) % 3
    ====
    """

  private func run(
    coverage: Int?, config: String = "INIT Init\nNEXT Next", source: String? = nil
  ) -> (Int32, String) {
    var options = CheckOptions()
    options.coverage = coverage
    var output = ""
    let reporter = Reporter { output += $0 }
    reporter.isToolMode = true
    let text = source ?? self.source
    let result = ModelChecker.run(
      module: "Coverage", config: config, options: options, reporter: reporter
    ) { $0 == "Coverage" ? text : nil }
    return (result, output)
  }

  func testCoverageOffPrintsNoReport() {
    let (status, output) = run(coverage: nil)
    XCTAssertEqual(status, 0, output)
    XCTAssertFalse(output.contains("coverage statistics"), output)
    XCTAssertFalse(output.contains("End of statistics."), output)
  }

  func testCoverageReportsInitNextAndVariableCounts() {
    let (status, output) = run(coverage: 1)
    XCTAssertEqual(status, 0, output)
    XCTAssertTrue(output.contains("The coverage statistics at"), output)
    XCTAssertTrue(
      output.contains("<x line 3, col 10 to line 3, col 10 of module Coverage>: 2"), output)
    XCTAssertTrue(
      output.contains("<Init line 4, col 1 to line 4, col 4 of module Coverage>: 1:1"), output)
    XCTAssertTrue(
      output.contains("  line 4, col 9 to line 4, col 13 of module Coverage: 1"), output)
    XCTAssertTrue(
      output.contains("<Next line 5, col 1 to line 5, col 4 of module Coverage>: 2:3"), output)
    XCTAssertTrue(
      output.contains("  line 5, col 9 to line 5, col 24 of module Coverage: 3"), output)
    XCTAssertTrue(output.contains("End of statistics."), output)
  }

  func testViolationReplayDoesNotDoubleCoverageCounts() {
    let source = """
      ---- MODULE Coverage ----
      EXTENDS Naturals
      VARIABLE x
      Init == x = 0
      Next == x' = (x + 1) % 3
      Inv == x = 0
      ====
      """
    let (status, output) = run(
      coverage: 1, config: "INIT Init\nNEXT Next\nINVARIANT Inv", source: source)
    XCTAssertEqual(status, 12, output)
    XCTAssertTrue(
      output.contains("  line 4, col 9 to line 4, col 13 of module Coverage: 2"), output)
    XCTAssertTrue(
      output.contains("  line 5, col 9 to line 5, col 24 of module Coverage: 2"), output)
    XCTAssertTrue(
      output.contains("  |line 5, col 14 to line 5, col 24 of module Coverage: 3"), output)
  }

  func testLegacyFormatterOmitsVariablesAndConstraints() {
    let report = CoverageReport(
      variables: [CoverageVariable(label: "x line 1", distinct: 2)],
      relations: [
        CoverageRelationReport(
          kind: .initial, label: "Init line 1", distinct: 1, generated: 1,
          expressions: [
            CoverageExpression(location: "line 2", depth: 0, count: 1, cost: 0)
          ]),
        CoverageRelationReport(
          kind: .constraint, label: "C line 3", distinct: 2, generated: 2, expressions: []),
      ])
    let current = CoverageOutputFormatter(timestamp: "2026-01-01 00:00:00").messages(for: report)
    XCTAssertEqual(current.first?.code, Code.coverageStart)
    XCTAssertTrue(current.contains(CoverageMessage(code: Code.coverageVar, text: "<x line 1>: 2")))
    XCTAssertTrue(current.contains(CoverageMessage(code: Code.coverageConstraint, text: "<C line 3>: 2:2")))
    let legacy = CoverageOutputFormatter(
      timestamp: "2026-01-01 00:00:00", version: .v174
    ).messages(for: report)
    XCTAssertFalse(legacy.contains { $0.code == Code.coverageVar })
    XCTAssertFalse(legacy.contains { $0.code == Code.coverageConstraint })
  }
}
