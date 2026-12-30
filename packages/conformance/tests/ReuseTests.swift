import Foundation
import XCTest

@testable import conformance

final class ReuseTests: XCTestCase {
  private let worker = CheckerWorker()

  private func checker() throws -> URL {
    for start in [Bundle.main.executableURL, Bundle(for: ReuseTests.self).bundleURL] {
      var directory = start?.deletingLastPathComponent()
      while let current = directory, current.path != "/" {
        let candidate = current.appendingPathComponent("tla")
        if FileManager.default.isExecutableFile(atPath: candidate.path) { return candidate }
        directory = current.deletingLastPathComponent()
      }
    }
    throw ReplayError("Built tla executable not found")
  }

  private func check(
    _ expression: String, seed: Int = 4, shadow: Bool = false, timeout: Int = 10
  ) throws -> (Int32, String) {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    addTeardownBlock { try FileManager.default.removeItem(at: directory) }
    func write(_ file: String, _ text: String) throws {
      try text.write(to: directory.appendingPathComponent(file), atomically: true, encoding: .utf8)
    }
    if shadow { try write("Integers.tla", "---- MODULE Integers ----\nLocalValue == 42\n====") }
    try write("M.cfg", "")
    try write(
      "M.tla",
      """
      ---- MODULE M ----
      EXTENDS Integers, TLC
      ASSUME \(expression)
      ====
      """)
    let arguments = ["-tool", "-seed", String(seed), "-fp", "0", "-noGenerateSpecTE", "M.tla"]
    func run(_ worker: CheckerWorker?) throws -> ProcessResult {
      try runProcess(
        executable: checker(), arguments: arguments, directory: directory,
        timeout: timeout, worker: worker)
    }
    let result = try run(worker)
    if let signal = result.signal { return (-signal, result.timedOut ? "timeout" : "signal") }
    let fresh = try run(nil)
    func transcript(_ result: ProcessResult) throws -> String {
      try normalize(
        String(decoding: result.stdout, as: UTF8.self), directory: directory, model: true)
    }
    XCTAssertNil(fresh.signal)
    XCTAssertFalse(result.timedOut)
    XCTAssertEqual(result.exitCode, fresh.exitCode)
    XCTAssertEqual(try transcript(result), try transcript(fresh))
    return (result.exitCode, try transcript(result))
  }

  func testRegistersAndErrorsDoNotSurvive() throws {
    XCTAssertEqual(try check("TLCSet(1, 42)").0, 0)
    let pid = try XCTUnwrap(worker.processID)
    XCTAssertNotEqual(try check("PrintT(TLCGet(1))").0, 0)
    XCTAssertEqual(try check("TRUE").0, 0)
    XCTAssertEqual(worker.processID, pid)
  }

  func testSeedsAndLocalModulePrecedence() throws {
    let random = "PrintT(RandomElement(1..100000))"
    let first = try check(random, seed: 7)
    XCTAssertEqual(first.0, 0)
    let pid = try XCTUnwrap(worker.processID)
    XCTAssertNotEqual(try check(random, seed: 23).1, first.1)
    XCTAssertEqual(try check("LocalValue = 42", shadow: true).0, 0)
    XCTAssertEqual(try check(random, seed: 7).1, first.1)
    XCTAssertEqual(worker.processID, pid)
  }

  func testSignalAndTimeoutDiscardOnlyTheAffectedProcess() throws {
    XCTAssertEqual(try check("TRUE").0, 0)
    XCTAssertEqual(kill(try XCTUnwrap(worker.processID), SIGKILL), 0)
    let killed = try check("TRUE")
    XCTAssertEqual(killed.0, -SIGKILL)
    XCTAssertEqual(killed.1, "signal")
    XCTAssertEqual(try check("TRUE").0, 0)
    XCTAssertEqual(kill(try XCTUnwrap(worker.processID), SIGSTOP), 0)
    XCTAssertEqual(try check("TRUE", timeout: 1).1, "timeout")
    XCTAssertEqual(try check("TRUE").0, 0)
  }
}
