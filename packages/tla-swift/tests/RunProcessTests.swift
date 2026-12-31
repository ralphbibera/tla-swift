import XCTest

@testable import TLA

final class RunProcessTests: XCTestCase {
  func testQuoteShellArgument() {
    XCTAssertEqual(quoteShellArgument("abc_123.-/+:=,@"), "abc_123.-/+:=,@")
    XCTAssertEqual(quoteShellArgument("a b"), "'a b'")
    XCTAssertEqual(quoteShellArgument("it's"), "'it'\\''s'")
  }

  func testPipelineConcatenatesOutput() async throws {
    let commands = [
      ProcessCommand(path: "sh", args: ["-c", "printf hello"]),
      ProcessCommand(path: "sh", args: ["-c", "cat; printf ' world'"]),
    ]
    let result = try await runPipeline(commands, ProcessOptions())
    XCTAssertEqual(result.ending, .complete)
    XCTAssertEqual(result.output, "hello world")
    XCTAssertEqual(result.errorOutput, "")
    XCTAssertNil(result.failure)
    XCTAssertGreaterThanOrEqual(result.timeUsedMs, 0)
  }

  func testExitFailureAndErrorOutput() async throws {
    let single = try await runPipeline(
      [ProcessCommand(path: "sh", args: ["-c", "echo oops >&2; exit 3"])], ProcessOptions())
    XCTAssertEqual(single.ending, .complete)
    XCTAssertEqual(single.failure, "exited with code 3")
    XCTAssertEqual(single.errorOutput, "oops\n")

    let brokenPipeline = try await runPipeline(
      [
        ProcessCommand(path: "sh", args: ["-c", "exit 2"]),
        ProcessCommand(path: "sh", args: ["-c", "cat"]),
      ], ProcessOptions())
    XCTAssertEqual(brokenPipeline.ending, .cutOff)
    XCTAssertEqual(brokenPipeline.failure, "exited with code 2")
  }

  func testTimeoutKillsProcessGroup() async throws {
    let directory = NSTemporaryDirectory() + "/tla--prover-test-\(UUID().uuidString)"
    try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(atPath: directory) }
    let marker = (directory as NSString).appendingPathComponent("marker")
    let script = "sleep 0.6; touch '\(marker)'"
    let start = DispatchTime.now().uptimeNanoseconds
    let result = try await runPipeline(
      [ProcessCommand(path: "sh", args: ["-c", script])],
      ProcessOptions(timeLimitMs: 100))
    let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
    XCTAssertEqual(result.ending, .timedOut)
    XCTAssertLessThan(elapsed, 1000)
    try? await Task.sleep(nanoseconds: 800_000_000)
    XCTAssertFalse(FileManager.default.fileExists(atPath: marker))
  }

  func testAbortSignalStopsProcess() async {
    let signal = CascadeSignal()
    let task = Task {
      try await runPipeline(
        [ProcessCommand(path: "sh", args: ["-c", "sleep 2"])],
        ProcessOptions(signal: signal))
    }
    try? await Task.sleep(nanoseconds: 50_000_000)
    signal.abort()
    do {
      _ = try await task.value
      XCTFail("Expected abort")
    } catch {
      let message = (error as? TlaProverError).map { try? $0.message } ?? nil
      XCTAssertTrue((message ?? String(describing: error)).contains("aborted"), "\(error)")
    }
  }

  func testWorkspaceWriteAndCleanup() throws {
    let workspace = try openWorkspace()
    let path = try workspace.writeFile("a.tla", "hello")
    XCTAssertEqual(try String(contentsOfFile: path, encoding: .utf8), "hello")
    let directory = workspace.directory
    XCTAssertTrue(FileManager.default.fileExists(atPath: directory))
    workspace.close()
    XCTAssertFalse(FileManager.default.fileExists(atPath: directory))
    XCTAssertThrowsError(try workspace.writeFile("b.tla", "world"))
  }

  func testAStopSignalStopsTheSolvers() throws {
    let directory = URL(fileURLWithPath: NSTemporaryDirectory())
      .appendingPathComponent("tla-stop-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let solver = directory.appendingPathComponent("z3")
    let started = directory.appendingPathComponent("started")
    try
      "#!/bin/sh\necho $$ > '\(started.path).new'\nmv '\(started.path).new' '\(started.path)'\nexec sleep 60\n"
      .write(to: solver, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes(
      [.posixPermissions: 0o755], ofItemAtPath: solver.path)
    let spec = directory.appendingPathComponent("M.tla")
    try "---- MODULE M ----\nEXTENDS Integers\nTHEOREM \\A x \\in Int : x < x + 1\nOBVIOUS\n====\n"
      .write(to: spec, atomically: true, encoding: .utf8)

    for (number, name) in [(SIGTERM, "SIGTERM"), (SIGINT, "SIGINT")] {
      try? FileManager.default.removeItem(at: started)
      let process = Process()
      process.executableURL = try findBuiltTla()
      process.arguments = ["tlapm", spec.path]
      process.currentDirectoryURL = directory
      process.environment = ["PATH": "\(directory.path):/usr/bin:/bin"]
      process.standardOutput = FileHandle.nullDevice
      process.standardError = FileHandle.nullDevice
      try process.run()
      while process.isRunning, !FileManager.default.fileExists(atPath: started.path) {
        usleep(10_000)
      }
      let text = try String(contentsOf: started, encoding: .utf8)
      let solverId = try XCTUnwrap(Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)))
      kill(process.processIdentifier, number)
      process.waitUntilExit()
      XCTAssertEqual(process.terminationReason, .uncaughtSignal, name)
      XCTAssertEqual(process.terminationStatus, number, name)
      usleep(200_000)
      XCTAssertEqual(kill(solverId, 0), -1, "\(name): the solver still runs")
      kill(solverId, SIGKILL)
    }
  }

  private func findBuiltTla() throws -> URL {
    for start in [Bundle.main.executableURL, Bundle(for: RunProcessTests.self).bundleURL] {
      var directory = start?.deletingLastPathComponent()
      while let current = directory, current.path != "/" {
        let candidate = current.appendingPathComponent("tla")
        if FileManager.default.isExecutableFile(atPath: candidate.path) { return candidate }
        directory = current.deletingLastPathComponent()
      }
    }
    return try XCTUnwrap(nil, "built tla executable not found")
  }
}
