import Foundation
import XCTest

@testable import TLA

final class TraceValidationTests: XCTestCase {
  private let source = #"""
    ---- MODULE M ----
    EXTENDS Naturals
    VARIABLE x,y
    Init == x = 0 /\ y \in {1,2}
    Go == x' = y /\ y' = y
    Next == Go
    Safe == x < 2
    ====
    """#

  private func follow(
    _ text: String, invariant: Bool = false, in source: String? = nil
  ) throws -> TraceValidation {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try text.write(to: file, atomically: true, encoding: .utf8)
    defer { try? FileManager.default.removeItem(at: file) }
    let config = "INIT Init\nNEXT Next" + (invariant ? "\nINVARIANT Safe" : "")
    return try validateTrace(
      CheckOptions(source: .text(source ?? self.source), config: .text(config)),
      readTraceFile(file.path))
  }

  func testKeepsAllMatchingInitialStates() throws {
    let result = try follow(#"[{"x":0},{"x":2}]"#)
    guard case .allowed(2) = result.verdict else { return XCTFail("Expected a matching path") }
    XCTAssertEqual(result.generated, 4)
    XCTAssertEqual(result.distinct, 3)
  }

  func testRejectsImpossibleTransitionWithClosestState() throws {
    let result = try follow(#"[{"x":0},{"x":3}]"#)
    guard case .mismatch(let message, 1, _, let trace) = result.verdict else {
      return XCTFail("Expected mismatch")
    }
    XCTAssertEqual(
      message,
      "No step of the spec leads from step 0 of the trace to step 1. The closest that the spec comes: Go reaches x = 1."
    )
    XCTAssertEqual(trace.count, 1)
  }

  func testOnlyUnnamedStepsCanStutter() throws {
    guard case .allowed(2) = try follow(#"[{},{"x":0}]"#).verdict else {
      return XCTFail("Expected stuttering")
    }
    guard case .mismatch(_, 1, _, _) = try follow(#"[{},{"action":"Go","state":{"x":0}}]"#).verdict
    else { return XCTFail("Expected mismatch") }
  }

  func testNamesEachActionOnce() throws {
    let twice = source.replacingOccurrences(of: "Next == Go", with: #"Next == Go \/ Go"#)
    XCTAssertThrowsError(try follow(#"[{},{"action":"Bogus"}]"#, in: twice)) { error in
      XCTAssertEqual(
        (error as? TlaTraceError)?.message,
        "Step 1 of the trace names the action \"Bogus\", which the spec doesn't have. Its actions are Go."
      )
    }
  }

  func testRejectsIncompleteInput() {
    for input in [
      "[]", "bad", "[0]", #"[{"x":0.3}]"#, #"[{"z":0}]"#, #"[{"action":"Go"}]"#,
      #"[{},{"action":"Bogus"}]"#,
    ] {
      XCTAssertThrowsError(try follow(input), input)
    }
  }

  func testReportsInvariantOnMatchingPath() throws {
    let result = try follow("\u{feff}{}\n\n{\"x\":2}\n", invariant: true)
    guard case .invariant(let violation) = result.verdict else {
      return XCTFail("Expected violation")
    }
    XCTAssertEqual(violation.name, "Safe")
    XCTAssertEqual(violation.trace.count, 2)
    XCTAssertEqual(try formatValue(violation.trace[0].state.values[1]), "2")
  }
}
