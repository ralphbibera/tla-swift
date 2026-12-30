import XCTest

@testable import TLA

final class SolverPoolTests: XCTestCase {
  private func makeScript(_ body: String) throws -> String {
    let root = NSTemporaryDirectory() + "/tla--solver-pool-\(UUID().uuidString)"
    try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
    let path = (root as NSString).appendingPathComponent("session.sh")
    try ("#!/bin/sh\n" + body).write(toFile: path, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
    return path
  }

  func testSessionReusesChildProcess() async throws {
    let scriptPath = try makeScript(
      """
      while IFS= read -r line; do
        case "$line" in
          "(reset)") ;;
          "(echo "*) eval "$line" ;;
          *) echo "answer:$$:$line" ;;
        esac
      done
      """)
    let pool = openSolverPool()
    let command = ProcessCommand(path: scriptPath, args: [])
    let first = try await pool.ask(command, rlimit: 100, "hello", ProcessOptions())
    XCTAssertEqual(first.ending, .complete)
    XCTAssertNil(first.failure)
    let firstOutput = first.output.trimmingCharacters(in: .whitespacesAndNewlines)
    XCTAssertTrue(firstOutput.hasPrefix("answer:"), first.output)
    XCTAssertTrue(firstOutput.hasSuffix(":hello"), first.output)
    let second = try await pool.ask(command, rlimit: 100, "world", ProcessOptions())
    XCTAssertEqual(second.ending, .complete)
    let firstPid = firstOutput.split(separator: ":").dropFirst().first
    let secondPid = second.output.trimmingCharacters(in: .whitespacesAndNewlines)
      .split(separator: ":").dropFirst().first
    XCTAssertEqual(firstPid, secondPid)
  }

  func testSessionReportsErrorLine() async throws {
    let scriptPath = try makeScript(
      """
      while IFS= read -r line; do
        case "$line" in
          "(reset)") ;;
          "(echo "*) eval "$line" ;;
          "(error)") echo "(error bad)" ;;
          *) echo "ok:$line" ;;
        esac
      done
      """)
    let pool = openSolverPool()
    let result = try await pool.ask(
      ProcessCommand(path: scriptPath, args: []), rlimit: nil, "(error)", ProcessOptions())
    XCTAssertEqual(result.ending, .complete)
    XCTAssertEqual(result.failure, "reported an error")
    XCTAssertTrue(result.output.contains("(error bad)"), result.output)
  }

  func testSessionTimeoutWhileStreamingOutput() async throws {
    let pool = openSolverPool()
    let result = try await pool.ask(
      ProcessCommand(path: "sh", args: ["-c", "while true; do printf 'chunk\\n'; done"]),
      rlimit: nil, "hello", ProcessOptions(timeLimitMs: 100))
    XCTAssertEqual(result.ending, .timedOut)
  }

  func testSessionTimeoutStopsChild() async throws {
    let pool = openSolverPool()
    let result = try await pool.ask(
      ProcessCommand(path: "sh", args: ["-c", "sleep 2"]), rlimit: nil, "hello",
      ProcessOptions(timeLimitMs: 100))
    XCTAssertEqual(result.ending, .timedOut)
  }
}
