import XCTest

@testable import TLA

final class SilProofTests: XCTestCase {
  func testInduction() async throws {
    try requireSolver()
    let source = """
      var balance = 0
      func deposit(_ n: Int) { if n > 0 { balance += n } }
      /// @always
      func solvent() -> Bool { balance >= 0 }
      """
    let options = TLA.ProveOptions(workers: 1, isCacheDisabled: true)
    let spec = try TLA.compile(source: source, fileName: "Ledger.swift")
    let result = try await TLA.prove(spec, options: options)
    XCTAssertTrue(result.obligations.contains { $0.status == .proved })
    XCTAssertTrue(result.obligations.allSatisfy { $0.status == .proved || $0.status == .trivial })
    let broken = try TLA.compile(
      source: source.replacingOccurrences(of: "+=", with: "-="), fileName: "Ledger.swift")
    let failed = try await TLA.prove(broken, options: options)
    XCTAssertTrue(failed.obligations.contains { $0.status == .failed })
  }
}
