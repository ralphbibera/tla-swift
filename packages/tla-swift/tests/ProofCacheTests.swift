import XCTest
@testable import TLA

final class ProofCacheTests: XCTestCase {
  func testCachesFailuresForInstalledSolverAndSkipsMissingSolver() throws {
    let directory = NSTemporaryDirectory() + "tla-swift-proof-cache-\(UUID().uuidString)"
    defer { try? FileManager.default.removeItem(atPath: directory) }
    var lookups = findSolvers([:])
    lookups[.z3] = .installed(InstalledSolver(solver: .z3, paths: ["/bin/sh"]))
    let method = ProofMethod(prover: "z3", timeLimitMs: 5_000)
    let cache = openProofCache(directory, lookups)
    cache.add("fingerprint", method, "false")

    let reopened = openProofCache(directory, lookups)
    XCTAssertEqual(reopened.find("fingerprint", method)?.failure, "false")

    var missing = findSolvers([:])
    missing[.z3] = .missing(
      MissingSolver(solver: .z3, executable: "z3", searchPath: "/nonexistent"))
    let missingCache = openProofCache(directory + "-missing", missing)
    missingCache.add("fingerprint", method, "false")
    XCTAssertNil(missingCache.find("fingerprint", method))
  }
}
