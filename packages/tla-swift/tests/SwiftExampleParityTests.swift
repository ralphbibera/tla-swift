import XCTest

@testable import TLA

final class SwiftExampleParityTests: XCTestCase {
  struct Example {
    let name: String
    let file: String
    let generated: Int
    let distinct: Int
    let status: Int32
  }

  private let examples: [Example] = [
    Example(
      name: "asynch-interface", file: "AsynchInterface.swift", generated: 30, distinct: 12, status: 0),
    Example(name: "channel", file: "Channel.swift", generated: 16, distinct: 8, status: 0),
    Example(name: "die-hard", file: "DieHard.swift", generated: 73, distinct: 14, status: 12),
    Example(name: "hour-clock", file: "HourClock.swift", generated: 24, distinct: 12, status: 0),
    Example(
      name: "hour-clock2", file: "HourClock2.swift", generated: 24, distinct: 12, status: 0),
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
      XCTAssertEqual(status, example.status, "\(example.name):\n\(transcript)")
      XCTAssertTrue(
        transcript.contains("\(example.generated) states generated, \(example.distinct) distinct states found"),
        "\(example.name):\n\(transcript)")
    }
  }
}
