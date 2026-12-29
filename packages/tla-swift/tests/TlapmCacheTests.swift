import XCTest

@testable import TLA

final class TlapmCacheTests: XCTestCase {
  func testKnownResultsSaveAndLoadRoundTrip() throws {
    let directory = NSTemporaryDirectory() + "tla-swift-tlapm-cache-\(UUID().uuidString)"
    defer { try? FileManager.default.removeItem(atPath: directory) }
    try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
    let path = (directory as NSString).appendingPathComponent("fingerprints")
    let empty = Array(repeating: OcamlValue.number(0), count: 23)
    let known = getKnownResults(TlapmCacheFingerprintTable([("fingerprint", empty)]))
    known.results.set(
      "fingerprint",
      OrderedMap([
        (
          "zenon",
          .decided(
            method: Method(prover: "zenon", timeLimitMs: 10_000), verdict: .unsat,
            ending: .complete, timeUsedMs: 1, proof: nil, note: nil, errorOutput: "")
        )
      ]))
    try known.save(path)

    let table = TlapmCacheFingerprintTable()
    let failure = try loadFingerprints(table, path, false)
    XCTAssertNil(failure)
    let loaded = getKnownResults(table)
    XCTAssertEqual(loaded.results.get("fingerprint")?.get("zenon")?.isProved, true)
  }
}
