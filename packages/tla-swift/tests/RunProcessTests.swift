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
}
