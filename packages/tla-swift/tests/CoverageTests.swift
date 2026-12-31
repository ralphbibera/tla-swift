import Foundation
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

  private func captureStdout(_ body: () throws -> Int) throws -> (Int, String) {
    fflush(stdout)
    let pipe = Pipe()
    let saved = dup(STDOUT_FILENO)
    dup2(pipe.fileHandleForWriting.fileDescriptor, STDOUT_FILENO)
    let status: Int
    do {
      status = try body()
    } catch {
      fflush(stdout)
      dup2(saved, STDOUT_FILENO)
      close(saved)
      try? pipe.fileHandleForWriting.close()
      throw error
    }
    fflush(stdout)
    dup2(saved, STDOUT_FILENO)
    close(saved)
    try? pipe.fileHandleForWriting.close()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    return (status, String(decoding: data, as: UTF8.self))
  }

  private func run(
    coverage: Double?, config: String = "INIT Init\nNEXT Next", source: String? = nil
  ) throws -> (Int, String) {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(
      "coverage-tests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let specPath = dir.appendingPathComponent("Coverage.tla").path
    let cfgPath = dir.appendingPathComponent("Coverage.cfg").path
    try (source ?? self.source).write(toFile: specPath, atomically: true, encoding: .utf8)
    try config.write(toFile: cfgPath, atomically: true, encoding: .utf8)
    var args = ["-tool", "-config", cfgPath]
    if let coverage {
      args += ["-coverage", String(Int(coverage))]
    }
    args.append(specPath)
    let java = JavaProperties(systemProperties: OrderedMap(), libraries: [dir.path])
    return try captureStdout {
      try checkSpecs(args, java)
    }
  }

  func testBuiltInOperatorArgumentHasNoSyntheticCoverage() throws {
    let model = #"""
      ---- MODULE Coverage ----
      EXTENDS Naturals
      VARIABLE x
      Init == x = 0
      Next == x' = 1 - x
      Test(Op(_)) == Op(x) \/ TRUE
      Property == [][Test(UNCHANGED)]_x
      ====
      """#
    let (status, output) = try run(
      coverage: 9999, config: "INIT Init\nNEXT Next\nPROPERTY Property", source: model)
    XCTAssertEqual(status, 0, output)
    XCTAssertTrue(output.contains("line 6, col 19 to line 6, col 19 of module Coverage: 4"), output)
    XCTAssertFalse(output.contains("Unknown location"), output)
  }

  func testPossiblePredicatesReportTheirGeneratedConstraints() throws {
    let model = """
      ---- MODULE Coverage ----
      EXTENDS Naturals
      VARIABLE x
      Init == x = 0
      Next == x' = (x + 1) % 3
      AtOne == x = 1
      WrapAround == x = 2 /\\ x' = 0
      ====
      """
    let (status, output) = try run(
      coverage: 9999, config: "INIT Init\nNEXT Next\n_POSSIBLE AtOne WrapAround", source: model)
    XCTAssertEqual(status, 0, output)
    let report = output.replacingOccurrences(
      of: #"(_PossibleModule_|_PossibleAC_[A-Za-z]+_)\d+"#, with: "$1<id>",
      options: .regularExpression)
    let expected = [
      "<_PossibleAC_WrapAround_<id> line 6, col 1 to line 6, col 36 of module _PossibleModule_<id>>: 3:3",
      "  |||||line 14, col 13 to line 16, col 35 of module _Possible: 1",
      "  |||line 7, col 24 to line 7, col 29 of module Coverage: 1",
      "<_PossibleAC_AtOne_<id> line 4, col 1 to line 4, col 31 of module _PossibleModule_<id>>: 4:4",
      "  |||||line 17, col 14 to line 17, col 31 of module _Possible: 3",
    ]
    var rest = report[...]
    for line in expected {
      guard let range = rest.range(of: line) else { return XCTFail("Missing \(line) in \(report)") }
      rest = rest[range.upperBound...]
    }
  }

  func testPrintedFunctionCopyCountsItsBody() throws {
    let model = #"""
      ---- MODULE Coverage ----
      EXTENDS Naturals, TLC
      CONSTANT Edges
      VARIABLE x
      Loops == [edge \in {1, 2} \X {1, 2} |-> edge[1] = edge[2]]
      Init == PrintT(Edges) /\ x = 1
      Next == x' \in {node \in {1, 2} : Edges[x, node]}
      ====
      """#
    let (status, output) = try run(
      coverage: 9999, config: "INIT Init\nNEXT Next\nCONSTANT Edges <- Loops", source: model)
    XCTAssertEqual(status, 0, output)
    XCTAssertTrue(
      output.contains("line 5, col 10 to line 5, col 58 of module Coverage: 1:4"), output)
    XCTAssertTrue(
      output.contains("line 5, col 41 to line 5, col 57 of module Coverage: 4"), output)
  }

  func testCoverageOffPrintsNoReport() throws {
    let (status, output) = try run(coverage: nil)
    XCTAssertEqual(status, 0, output)
    XCTAssertFalse(output.contains("coverage statistics"), output)
    XCTAssertFalse(output.contains("End of statistics."), output)
  }

  func testCoverageReportsInitNextAndVariableCounts() throws {
    let (status, output) = try run(coverage: 1)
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

  func testViolationReplayDoesNotDoubleCoverageCounts() throws {
    let source = """
      ---- MODULE Coverage ----
      EXTENDS Naturals
      VARIABLE x
      Init == x = 0
      Next == x' = (x + 1) % 3
      Inv == x = 0
      ====
      """
    let (status, output) = try run(
      coverage: 1, config: "INIT Init\nNEXT Next\nINVARIANT Inv", source: source)
    XCTAssertEqual(status, 12, output)
    XCTAssertTrue(
      output.contains("  line 4, col 9 to line 4, col 13 of module Coverage: 2"), output)
    XCTAssertTrue(
      output.contains("  line 5, col 9 to line 5, col 24 of module Coverage: 2"), output)
    XCTAssertTrue(
      output.contains("  |line 5, col 14 to line 5, col 24 of module Coverage: 3"), output)
  }

  func testLegacyFormatterOmitsVariablesAndConstraints() throws {
    let report = CoverageReport(
      variables: [CoverageVariable(label: "x line 1", distinct: 2)],
      relations: [
        CoverageRelationReport(
          kind: .`init`, label: "Init line 1", distinct: 1, generated: 1,
          expressions: [
            CoverageExpression(location: "line 2", depth: 0, count: 1, cost: 0)
          ]),
        CoverageRelationReport(
          kind: .constraint, label: "C line 3", distinct: 2, generated: 2, expressions: []),
      ])
    let currentPrinter = createMessagePrinter(
      MessagePrinterOptions(isTool: true, version: .master))
    let (_, current) = try captureStdout {
      try printCoverage(currentPrinter, report, tlcOutputNowMs())
      return 0
    }
    XCTAssertTrue(current.contains("STARTMSG \(MessageCode.coverageStart):"), current)
    XCTAssertTrue(current.contains("STARTMSG \(MessageCode.coverageVariable):"), current)
    XCTAssertTrue(current.contains("<x line 1>: 2"), current)
    XCTAssertTrue(current.contains("STARTMSG \(MessageCode.coverageConstraint):"), current)
    XCTAssertTrue(current.contains("<C line 3>: 2:2"), current)
    let legacyPrinter = createMessagePrinter(
      MessagePrinterOptions(isTool: true, version: .v174))
    let (_, legacy) = try captureStdout {
      try printCoverage(legacyPrinter, report, tlcOutputNowMs())
      return 0
    }
    XCTAssertFalse(legacy.contains("STARTMSG \(MessageCode.coverageVariable):"), legacy)
    XCTAssertFalse(legacy.contains("STARTMSG \(MessageCode.coverageConstraint):"), legacy)
  }
}
