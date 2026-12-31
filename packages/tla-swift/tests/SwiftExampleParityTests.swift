import Foundation
import XCTest

@testable import TLA

final class SwiftExampleParityTests: XCTestCase {
  private func run(_ arguments: [String]) throws -> (status: Int32, output: String) {
    let root = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
    var tla: URL?
    let starts = [
      Bundle.main.executableURL,
      Bundle(for: SwiftExampleParityTests.self).bundleURL,
    ]
    for start in starts {
      var directory = start?.deletingLastPathComponent()
      while let current = directory {
        let candidate = current.appendingPathComponent("tla")
        if FileManager.default.isExecutableFile(atPath: candidate.path) {
          tla = candidate
          break
        }
        if current.path == "/" { break }
        directory = current.deletingLastPathComponent()
      }
      if tla != nil { break }
    }
    let executable = try XCTUnwrap(tla, "built tla executable not found")
    let process = Process()
    process.executableURL = executable
    process.arguments = arguments
    process.currentDirectoryURL = root
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = pipe
    try process.run()
    let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    process.waitUntilExit()
    return (process.terminationStatus, output)
  }

  func testBuiltProgramChecksCounterExample() throws {
    let (status, output) = try run(["examples/swift-source/Counter.swift"])
    XCTAssertEqual(status, 0, output)
    XCTAssertTrue(output.contains("4 distinct states found"), output)
  }

  func testSimulatesSwiftWithoutClaimingEveryState() throws {
    let (status, output) = try run([
      "-simulate", "num=3", "examples/swift-source/Counter.swift",
    ])
    XCTAssertEqual(status, 0, output)
    XCTAssertTrue(output.contains("search: random runs"), output)
    XCTAssertFalse(output.contains("all reachable states"), output)
  }
}
