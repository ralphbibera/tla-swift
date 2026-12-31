import Foundation
import XCTest

@testable import TLA

final class CliOutputTests: XCTestCase {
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

  private func runModule(
    _ source: String, config: String, extraArgs: [String] = [], directory: URL? = nil
  ) throws -> (Int, String) {
    let ownedDir = directory == nil
    let dir =
      directory
      ?? FileManager.default.temporaryDirectory.appendingPathComponent(
        "cli-output-tests-\(UUID().uuidString)")
    if ownedDir {
      try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    defer { if ownedDir { try? FileManager.default.removeItem(at: dir) } }
    let specPath = dir.appendingPathComponent("M.tla").path
    let cfgPath = dir.appendingPathComponent("M.cfg").path
    try source.write(toFile: specPath, atomically: true, encoding: .utf8)
    try config.write(toFile: cfgPath, atomically: true, encoding: .utf8)
    let args = ["-config", cfgPath] + extraArgs + [specPath]
    let modulesDir = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .appendingPathComponent("modules").path
    let java = JavaProperties(systemProperties: OrderedMap(), libraries: [dir.path, modulesDir])
    return try captureStdout {
      try checkSpecs(args, java)
    }
  }

  func testStartupBannerClosesSystemParenthesisAfterStateQueue() throws {
    let parsed = try parseTlcArguments(["M.tla"])
    guard case .arguments(let rawArgs) = parsed else {
      return XCTFail("expected parsed arguments")
    }
    let seeded = drawSeeds(rawArgs, 1)
    let printer = createMessagePrinter(MessagePrinterOptions(isTool: false))
    let (_, output) = try captureStdout {
      try printStartupBanner(printer, seeded)
      return 0
    }
    XCTAssertTrue(
      output.contains("64bit, MSBDiskFPSet, DiskStateQueue).\n"), output)
    XCTAssertFalse(output.contains("64bit),"), output)
  }

  func testTraceSpecPathFollowsFinishedLine() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
      "cli-output-tests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let traceSpecPath = directory.appendingPathComponent("M_TTrace_1.tla").path
    let (status, output) = try runModule(
      #"""
      ---- MODULE M ----
      EXTENDS Naturals
      VARIABLE x
      Init == x = 0
      Next == x < 1 /\ x' = x + 1
      Inv == x = 0
      ====
      """#, config: "INIT Init\nNEXT Next\nINVARIANT Inv",
      extraArgs: ["-dumpTrace", "tla", traceSpecPath], directory: directory)
    XCTAssertEqual(status, 12, output)
    let finished = output.range(of: "Finished in")?.lowerBound
    let traceSpec = output.range(of: "Trace exploration spec path:")?.lowerBound
    XCTAssertNotNil(finished, output)
    XCTAssertNotNil(traceSpec, output)
    if let finished, let traceSpec {
      XCTAssertLessThan(finished, traceSpec, output)
    }
  }

  func testParseErrorPrintsStartingBeforeParsingFailed() throws {
    let (status, output) = try runModule(
      #"""
      ---- MODULE M ----
      VARIABLE x
      Init == x = = 0
      ====
      """#, config: "INIT Init")
    XCTAssertEqual(status, 150, output)
    let starting = output.range(of: "Starting...")?.lowerBound
    let failed = output.range(of: "Error: Parsing or semantic analysis failed.")?.lowerBound
    XCTAssertNotNil(starting, output)
    XCTAssertNotNil(failed, output)
    if let starting, let failed {
      XCTAssertLessThan(starting, failed, output)
    }
  }

  func testLivenessCheckReportsProgressBeforeCheckingTemporalProperties() throws {
    let (status, output) = try runModule(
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
    let checking = output.range(of: "Checking temporal properties for the complete state space")?
      .lowerBound
    XCTAssertNotNil(progress, output)
    XCTAssertNotNil(checking, output)
    if let progress, let checking {
      XCTAssertLessThan(progress, checking, output)
    }
  }
  func testNestedModuleErrorJoinsGeneralErrorLine() throws {
    let source =
      "---- MODULE M ----\nEXTENDS Naturals\nVARIABLE x\nInit == x = 1 \\div 0\nNext == x' = x\n===="
    let (status, output) = try runModule(
      source, config: "INIT Init\nNEXT Next\n")
    XCTAssertEqual(status, 75)
    XCTAssertTrue(output.contains("Error: The second argument of \\div is 0.\n"), output)
    XCTAssertFalse(output.contains("Error: TLC threw an unexpected exception."), output)
  }

  func testNestedModuleErrorWrapsInnerMessageInToolMode() throws {
    let source =
      "---- MODULE M ----\nEXTENDS Naturals\nVARIABLE x\nInit == x = 1 \\div 0\nNext == x' = x\n===="
    let (status, output) = try runModule(
      source, config: "INIT Init\nNEXT Next\n", extraArgs: ["-tool"])
    XCTAssertEqual(status, 75)
    XCTAssertTrue(output.contains("@!@!@STARTMSG 1000:1 @!@!@\n@!@!@STARTMSG 2179:0 @!@!@"), output)
  }

  func testAPatternChecksEachSwiftFileOnItsOwn() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID())")
    try FileManager.default.createDirectory(
      at: folder.appendingPathComponent("rules"), withIntermediateDirectories: true)
    defer { do { try FileManager.default.removeItem(at: folder) } catch { XCTFail("\(error)") } }
    func write(_ name: String, _ text: String) throws -> String {
      let file = folder.appendingPathComponent(name)
      try text.write(to: file, atomically: true, encoding: .utf8)
      return file.path
    }
    func run(_ specs: [String]) throws -> (status: Int, headings: [String], output: String) {
      let java = JavaProperties(systemProperties: OrderedMap(), libraries: [])
      let (status, output) = try captureStdout {
        try checkSpecs(["-noGenerateSpecTE"] + specs, java)
      }
      let headings = output.split(separator: "\n").filter { $0.hasPrefix("Checking ") }
      return (status, headings.map(String.init), output)
    }
    let app = try write(
      "App.swift", "var n = 0\nfunc up() { if n < 4 { n += 1 } }\n")
    let low = try write("rules/A.swift", "/// @always\nfunc low() -> Bool { n < 5 }\n")
    let tight = try write("rules/B.swift", "/// @always\nfunc low() -> Bool { n < 3 }\n")
    let pattern = folder.appendingPathComponent("rules/*.swift").path
    let each = try run([app, pattern])
    XCTAssertEqual(each.status, 12)
    XCTAssertEqual(each.headings, ["Checking A.swift", "Checking B.swift"])
    XCTAssertTrue(each.output.contains("No error has been found"))
    XCTAssertTrue(each.output.contains("Invariant low is violated"))
    let together = try run([app, low])
    XCTAssertEqual(together.status, 0)
    XCTAssertEqual(together.headings, [])
    XCTAssertEqual(try run([app, low, tight]).status, 255)
    XCTAssertEqual(try run([app, folder.appendingPathComponent("rules/A*.swift").path]).status, 0)
  }
}
