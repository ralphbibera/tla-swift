import XCTest

@testable import TLA

final class SolveTests: XCTestCase {
  private func request(
    backend: Backend = "z3", launch: SolverLaunch, text: String = "(check-sat)\n",
    timeLimitMs: Int = 1000, rlimit: Int? = nil
  ) -> SolveRequest {
    SolveRequest(
      backend: backend, launch: launch, file: "problem.smt2", text: text, timeLimitMs: timeLimitMs,
      rlimit: rlimit, signal: CascadeSignal())
  }

  func testShellLaunchSolvesThroughWorkspace() async throws {
    let session = try startSolving(SolvingOptions(workers: 2))
    defer { session.close() }
    XCTAssertEqual(session.workers, 2)
    let decision = try await session.solve(
      request(
        backend: "smt", launch: .shell(command: "test -s \"$file\" && printf 'unsat\\n'")))
    XCTAssertEqual(decision.verdict, .unsat)
    XCTAssertEqual(decision.ending, .complete)
    XCTAssertNil(decision.failure)
    XCTAssertEqual(decision.output, "unsat\n")
  }

  func testShellTimeoutReportsSeconds() async throws {
    let session = try startSolving()
    defer { session.close() }
    let decision = try await session.solve(
      request(backend: "smt", launch: .shell(command: "sleep 2"), timeLimitMs: 100))
    XCTAssertEqual(decision.verdict, .unknown)
    XCTAssertEqual(decision.ending, .timedOut)
    XCTAssertEqual(decision.failure, "timed out after 0.1 s")
  }

  func testInstalledSolverCommandsAndVerdict() async throws {
    let root = NSTemporaryDirectory() + "/tla--solve-\(UUID().uuidString)"
    try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(atPath: root) }
    let z3 = (root as NSString).appendingPathComponent("z3")
    try "#!/bin/sh\necho unsat\n".write(toFile: z3, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: z3)
    let launch = SolverLaunch.installed(InstalledSolver(solver: "z3", paths: [z3]))
    let commands = getCommands(launch, path: "/tmp/problem.smt2")
    XCTAssertEqual(commands.count, 1)
    XCTAssertEqual(commands[0].path, z3)
    XCTAssertEqual(commands[0].args.last, "/tmp/problem.smt2")
    XCTAssertTrue(commands[0].args.contains("-smt2"))

    let session = try startSolving()
    defer { session.close() }
    let decision = try await session.solve(request(backend: "z3", launch: launch))
    XCTAssertEqual(decision.verdict, .unsat)
    XCTAssertNil(decision.failure)
  }

  func testWritingToStoppedCommandKeepsProcessAlive() throws {
    let pipe = Pipe()
    try pipe.fileHandleForReading.close()
    writeInput(pipe.fileHandleForWriting, "(check-sat)\n")
    writeInput(pipe.fileHandleForWriting, "(check-sat)\n")
  }

  func testDescribeFailure() {
    let withError = ProcessResult(
      output: "", errorOutput: "  boom details\nsecond", ending: .complete,
      failure: "exited with code 1", timeUsedMs: 1)
    XCTAssertEqual(describeFailure(withError), "exited with code 1: boom details")
    let isabelle = ProcessResult(
      output: "*** Error message (line 12):\nmore", errorOutput: "", ending: .complete,
      failure: "exited with code 1", timeUsedMs: 1)
    XCTAssertEqual(describeFailure(isabelle), "exited with code 1: Error message")
    let outputOnly = ProcessResult(
      output: "\nfirst line\nsecond", errorOutput: "", ending: .complete,
      failure: "exited with code 1", timeUsedMs: 1)
    XCTAssertEqual(describeFailure(outputOnly), "exited with code 1: first line")
  }
}
