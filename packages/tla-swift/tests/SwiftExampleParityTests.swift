import XCTest

@testable import TLA

final class SwiftExampleParityTests: XCTestCase {
  struct Example {
    let name: String
    let file: String
    let distinct: Int
    let status: Int32?
  }

  private let examples: [Example] = [
    Example(name: "asynch-interface", file: "AsynchInterface.swift", distinct: 12, status: 0),
    Example(name: "channel", file: "Channel.swift", distinct: 8, status: 0),
    Example(name: "die-hard", file: "DieHard.swift", distinct: 14, status: 12),
    Example(name: "hour-clock", file: "HourClock.swift", distinct: 12, status: 0),
    Example(name: "hour-clock2", file: "HourClock2.swift", distinct: 12, status: 0),
    Example(name: "lock", file: "Lock.swift", distinct: 12, status: 0),
    Example(name: "peterson", file: "Peterson.swift", distinct: 42, status: 0),
    Example(
      name: "transaction-commit", file: "TransactionCommit.swift", distinct: 34, status: 0),
    Example(name: "two-phase", file: "TwoPhase.swift", distinct: 288, status: 0),
    Example(name: "prisoners", file: "Prisoners.swift", distinct: 214, status: nil),
    Example(name: "inner-fifo", file: "InnerFIFO.swift", distinct: 3864, status: 0),
    Example(
      name: "missionaries-and-cannibals", file: "MissionariesAndCannibals.swift",
      distinct: 61, status: 12),
    Example(name: "readers-writers", file: "ReadersWriters.swift", distinct: 390, status: 0),
    Example(name: "game-of-life", file: "GameOfLife.swift", distinct: 512, status: 0),
  ]

  func testClassicExamplesMatchTlaTs() throws {
    let root = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()
      .appendingPathComponent("fixtures/swift/examples")
    for example in examples {
      let path = root.appendingPathComponent(example.name).appendingPathComponent(example.file)
      let source = try String(contentsOf: path, encoding: .utf8)
      let moduleName = path.deletingPathExtension().lastPathComponent
      let contract = try SwiftSourceCompiler.compile(source: source, moduleName: moduleName)
      var transcript = ""
      let status = try contract.check(reporter: Reporter { transcript += $0 })
      if let expected = example.status {
        XCTAssertEqual(status, expected, "\(example.name):\n\(transcript)")
      }
      XCTAssertTrue(
        transcript.contains("\(example.distinct) distinct states found"),
        "\(example.name):\n\(transcript)")
    }
  }
}
