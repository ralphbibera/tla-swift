import Foundation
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

  func testBuiltProgramChecksCounterExample() throws {
    let root = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
    let example = root.appendingPathComponent("examples/swift-source/Counter.swift")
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
    process.arguments = [example.path]
    process.currentDirectoryURL = root
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = pipe
    try process.run()
    let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    process.waitUntilExit()
    XCTAssertEqual(process.terminationStatus, 0, output)
    XCTAssertTrue(output.contains("4 distinct states found"), output)
  }

  func testClassicExamplesMatchTlaTs() throws {
    let root = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()
      .appendingPathComponent("fixtures/swift/examples")
    for example in examples {
      let path = root.appendingPathComponent(example.name).appendingPathComponent(example.file)
      let source = try String(contentsOf: path, encoding: .utf8)
      let moduleName = path.deletingPathExtension().lastPathComponent
      let contract = try SwiftSourceCompiler.compile(source: source, moduleName: moduleName)
      let (status, transcript) = try runContractCheck(contract)
      if let expected = example.status {
        XCTAssertEqual(status, expected, "\(example.name):\n\(transcript)")
      }
      XCTAssertTrue(
        transcript.contains("\(example.distinct) distinct states found"),
        "\(example.name):\n\(transcript)")
    }
  }

  func testLivenessCheckDuringSearchMatchesFinalResult() throws {
    let root = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()
      .appendingPathComponent("fixtures/swift/examples")
    for example in examples where example.distinct <= 100 {
      let path = root.appendingPathComponent(example.name).appendingPathComponent(example.file)
      let source = try String(contentsOf: path, encoding: .utf8)
      let moduleName = path.deletingPathExtension().lastPathComponent
      let contract = try SwiftSourceCompiler.compile(source: source, moduleName: moduleName)
      for expanded in [1, 3, 8, 21] where expanded <= example.distinct {
        var calls = 0
        let clock = Clock {
          calls += 1
          return calls > expanded ? 100_000 : 0
        }
        let (status, transcript) = try runContractCheck(contract, clock: clock)
        if let expected = example.status {
          XCTAssertEqual(status, expected, "\(example.name) after \(expanded):\n\(transcript)")
        }
      }
    }
  }

  private func runContractCheck(
    _ contract: Contract,
    clock: Clock = Clock { floor(Date().timeIntervalSince1970 * 1000) }
  ) throws -> (Int32, String) {
    let result = try contract.check(clock: clock)
    var lines: [String] = []
    if let failure = result.failure {
      lines.append(failure.message)
      for (index, step) in failure.trace.enumerated() {
        lines.append("State \(index + 1): <\(step.label ?? step.action ?? "Initial predicate")>")
        lines.append(try step.text ?? formatState(step.state))
      }
    } else if let violation = result.violation {
      switch result.status {
      case .invariantViolation:
        lines.append("Invariant \(violation.name) is violated.")
      case .deadlock:
        lines.append("Error: Deadlock reached.")
      case .livenessViolation:
        lines.append("Action property \(violation.name) is violated.")
      default:
        lines.append("\(result.status.rawValue): \(violation.name)")
      }
      for (index, step) in violation.trace.enumerated() {
        lines.append("State \(index + 1): <\(step.label ?? step.action ?? "Initial predicate")>")
        lines.append(try step.text ?? formatState(step.state))
      }
    } else if result.status == .success {
      lines.append("Model checking completed. No error has been found.")
    }
    lines.append(
      "\(result.generatedStates) states generated, \(result.distinctStates) distinct states found, \(result.queuedStates) states left on queue."
    )
    let status = Int32(result.failure?.exitCode ?? tlcExitCodes[result.status] ?? ExitStatus.error)
    return (status, lines.joined(separator: "\n"))
  }
}
