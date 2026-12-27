import XCTest

@testable import TLA

final class CliOutputTests: XCTestCase {
  private func runModule(
    _ source: String, config: String, options: CheckOptions = CheckOptions()
  ) -> (Int32, String) {
    var output = ""
    let reporter = Reporter { output += $0 }
    reporter.isToolMode = false
    let status = ModelChecker.run(
      module: "M", config: config, options: options, reporter: reporter
    ) { $0 == "M" ? source : nil }
    return (status, output)
  }

  func testStartupBannerClosesSystemParenthesisAfterStateQueue() {
    let options = CheckOptions()
    var output = ""
    let visible = Reporter { output += $0 }
    visible.printStartupBanner(options)
    XCTAssertTrue(
      output.contains("64bit, MSBDiskFPSet, DiskStateQueue).\n"), output)
    XCTAssertFalse(output.contains("64bit),"), output)
  }

  func testTraceSpecPathFollowsFinishedLine() {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
      "cli-output-tests-\(UUID().uuidString)")
    do {
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    } catch {
      XCTFail("\(error)")
      return
    }
    defer { try? FileManager.default.removeItem(at: directory) }
    var options = CheckOptions()
    options.sourcePath = directory.appendingPathComponent("M.tla").path
    options.traceSpecModule = "M_TTrace_1"
    options.traceSpecDirectory = directory.path
    options.traceSpecPath = directory.appendingPathComponent("M_TTrace_1.tla").path
    options.traceSpecDisplayPath = "./M_TTrace_1.tla"
    let (status, output) = runModule(
      #"""
      ---- MODULE M ----
      EXTENDS Naturals
      VARIABLE x
      Init == x = 0
      Next == x < 1 /\ x' = x + 1
      Inv == x = 0
      ====
      """#, config: "INIT Init\nNEXT Next\nINVARIANT Inv", options: options)
    XCTAssertEqual(status, 12, output)
    let finished = output.range(of: "Finished in")?.lowerBound
    let traceSpec = output.range(of: "Trace exploration spec path: ./M_TTrace_1.tla")?.lowerBound
    XCTAssertNotNil(finished, output)
    XCTAssertNotNil(traceSpec, output)
    if let finished, let traceSpec {
      XCTAssertLessThan(finished, traceSpec, output)
    }
  }

  func testParseErrorPrintsStartingBeforeParsingFailed() {
    var options = CheckOptions()
    options.sourcePath = "/tmp/M.tla"
    let (status, output) = runModule(
      #"""
      ---- MODULE M ----
      VARIABLE x
      Init == x = = 0
      ====
      """#, config: "INIT Init", options: options)
    XCTAssertEqual(status, 150, output)
    let starting = output.range(of: "Starting...")?.lowerBound
    let failed = output.range(of: "Error: Parsing or semantic analysis failed.")?.lowerBound
    XCTAssertNotNil(starting, output)
    XCTAssertNotNil(failed, output)
    if let starting, let failed {
      XCTAssertLessThan(starting, failed, output)
    }
  }

  func testLivenessCheckReportsProgressBeforeCheckingTemporalProperties() {
    let (status, output) = runModule(
      #"""
      ---- MODULE M ----
      EXTENDS Naturals
      VARIABLE x
      Init == x = 0
      Next == x' = 1 - x
      Spec == Init /\ [][Next]_x /\ WF_x(Next)
      Prop == []<>(x = 0)
      ====
      """#, config: "SPECIFICATION Spec\nPROPERTY Prop\nCHECK_DEADLOCK FALSE")
    XCTAssertEqual(status, 0, output)
    let progress = output.range(of: "Progress(")?.lowerBound
    let checking = output.range(of: "Checking temporal properties for the complete state space")?.lowerBound
    XCTAssertNotNil(progress, output)
    XCTAssertNotNil(checking, output)
    if let progress, let checking {
      XCTAssertLessThan(progress, checking, output)
    }
  }
  func testNestedModuleErrorJoinsGeneralErrorLine() {
    let source = "---- MODULE M ----\nEXTENDS Naturals\nVARIABLE x\nInit == x = 1 \\div 0\nNext == x' = x\n===="
    let (status, output) = runModule(
      source, config: "INIT Init\nNEXT Next\n", options: CheckOptions())
    XCTAssertEqual(status, 75)
    XCTAssertTrue(output.contains("Error: The second argument of \\div is 0.\n"), output)
    XCTAssertFalse(output.contains("Error: TLC threw an unexpected exception."), output)
  }

  func testNestedModuleErrorWrapsInnerMessageInToolMode() {
    let source = "---- MODULE M ----\nEXTENDS Naturals\nVARIABLE x\nInit == x = 1 \\div 0\nNext == x' = x\n===="
    var output = ""
    let reporter = Reporter { output += $0 }
    reporter.isToolMode = true
    let status = ModelChecker.run(
      module: "M", config: "INIT Init\nNEXT Next\n", options: CheckOptions(),
      reporter: reporter
    ) { $0 == "M" ? source : nil }
    XCTAssertEqual(status, 75)
    XCTAssertTrue(output.contains("@!@!@STARTMSG 1000:1 @!@!@\n@!@!@STARTMSG 2179:0 @!@!@"), output)
  }

}
