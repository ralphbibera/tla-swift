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
    let root = (NSTemporaryDirectory() as NSString).appendingPathComponent(
      "tla--find-solver-\(UUID().uuidString)")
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
    let root = (NSTemporaryDirectory() as NSString).appendingPathComponent(
      "tla--find-solver-\(UUID().uuidString)")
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
    if case .installed(let foundZ3) = lookups["z3"] {
      XCTAssertEqual(foundZ3.paths, [z3])
    } else {
      XCTFail("expected installed z3")
    }
    if case .installed(let foundZenon) = lookups["zenon"] {
      XCTAssertEqual(foundZenon.paths, [zenon])
    } else {
      XCTFail("expected installed zenon")
    }
    if case .missing(let missingCvc5) = lookups["cvc5"] {
      XCTAssertEqual(missingCvc5.executable, "cvc5")
      XCTAssertTrue(
        missingCvc5.searchPath.hasPrefix((backends as NSString).appendingPathComponent("bin")))
      XCTAssertTrue(missingCvc5.searchPath.contains(pathDir))
    } else {
      XCTFail("expected missing cvc5")
    }
  }
}
