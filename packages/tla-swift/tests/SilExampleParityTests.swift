import Foundation
import XCTest

@testable import TLA

final class SilExampleParityTests: XCTestCase {
  struct Example {
    let name: String
    let file: String
    let distinct: Int
    let status: Int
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
    Example(name: "prisoners", file: "Prisoners.swift", distinct: 214, status: 0),
    Example(name: "inner-fifo", file: "InnerFIFO.swift", distinct: 3864, status: 0),
    Example(
      name: "missionaries-and-cannibals", file: "MissionariesAndCannibals.swift",
      distinct: 61, status: 12),
    Example(name: "readers-writers", file: "ReadersWriters.swift", distinct: 390, status: 0),
    Example(name: "game-of-life", file: "GameOfLife.swift", distinct: 512, status: 0),
    Example(name: "token-ring", file: "TokenRing.swift", distinct: 3125, status: 0),
    Example(
      name: "dining-philosophers", file: "DiningPhilosophers.swift", distinct: 58, status: 0),
    Example(
      name: "single-lane-bridge", file: "SingleLaneBridge.swift", distinct: 188, status: 0),
  ]

  func testClassicExamples() throws {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .appendingPathComponent("fixtures/swift/examples")
    for example in examples {
      let file = root.appendingPathComponent(example.name).appendingPathComponent(example.file)
      let model = try compileSil([file.path], calls: 1)
      XCTAssertFalse(model.notes.contains { $0.contains("NOT COVERED") }, example.name)
      var options = CheckOptions(source: .text(model.module), config: .text(model.config))
      options.allowsWideIntegers = true
      options.loadModule = { $0 == silLibraryModuleName ? silLibraryModule : nil }
      let result = try parallelCheck(options)
      XCTAssertEqual(
        tlcExitCodes[result.status], example.status,
        "\(example.name) \(result.failure?.message ?? "")")
      XCTAssertEqual(result.distinctStates, example.distinct, example.name)
    }
  }
}
