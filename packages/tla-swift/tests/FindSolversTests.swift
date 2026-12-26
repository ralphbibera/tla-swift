import XCTest
@testable import TLA

final class FindSolversTests: XCTestCase {
  private func makeExecutable(_ path: String) throws {
    try FileManager.default.createDirectory(
      atPath: (path as NSString).deletingLastPathComponent,
      withIntermediateDirectories: true)
    try "#!/bin/sh\nexit 0\n".write(toFile: path, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
  }

  func testFindsTlapmAndBackendDirectory() throws {
    let root = (NSTemporaryDirectory() as NSString).appendingPathComponent("tla--find-solver-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(atPath: root) }
    let bin = (root as NSString).appendingPathComponent("bin")
    let tlapm = (bin as NSString).appendingPathComponent("tlapm")
    try makeExecutable(tlapm)
    let environment = ["PATH": "\(bin):/usr/bin"]
    XCTAssertEqual(findTlapm(environment), tlapm)
    XCTAssertEqual(
      findTlapsDirectories(environment),
      [(root as NSString).appendingPathComponent("lib/tlapm")])
  }

  func testFindsSolversInBackendAndPathDirectories() throws {
    let root = (NSTemporaryDirectory() as NSString).appendingPathComponent("tla--find-solver-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(atPath: root) }
    let bin = (root as NSString).appendingPathComponent("bin")
    let pathDir = (root as NSString).appendingPathComponent("path")
    try makeExecutable((bin as NSString).appendingPathComponent("tlapm"))
    let z3 = (pathDir as NSString).appendingPathComponent("z3")
    try makeExecutable(z3)
    let backends = (root as NSString).appendingPathComponent("lib/tlapm/backends")
    let zenon = (backends as NSString).appendingPathComponent("bin/zenon")
    try makeExecutable(zenon)

    let lookups = findSolvers(["PATH": "\(bin):\(pathDir)"])
    XCTAssertEqual(lookups[.z3]?.kind, "installed")
    XCTAssertEqual(lookups[.z3]?.paths, [z3])
    XCTAssertEqual(lookups[.zenon]?.kind, "installed")
    XCTAssertEqual(lookups[.zenon]?.paths, [zenon])
    XCTAssertEqual(lookups[.cvc5]?.kind, "missing")
    XCTAssertEqual(lookups[.cvc5]?.executable, "cvc5")
    let searchPath = lookups[.cvc5]?.searchPath ?? ""
    XCTAssertTrue(searchPath.hasPrefix((backends as NSString).appendingPathComponent("bin")))
    XCTAssertTrue(searchPath.contains(pathDir))
  }
}
