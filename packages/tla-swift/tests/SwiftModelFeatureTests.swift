import XCTest

@testable import TLA

final class SwiftModelFeatureTests: XCTestCase {
  func testCheckEvaluatesValueFunctionInEveryState() throws {
    let source = """
      var count: Int = 0
      func increment() { if count < 2 { count += 1 } }
      func sample() -> Int { return count }
      """
    let contract = try SwiftSourceCompiler.compile(source: source, moduleName: "Check")
    XCTAssertTrue(try contract.translate().config.contains("INVARIANT sample"))
    let (status, transcript) = try runContractCheck(contract)
    XCTAssertEqual(status, 0, transcript)
    XCTAssertTrue(
      transcript.contains("4 states generated, 3 distinct states found"), transcript)
  }

  func testCheckTrapFailsWithTrace() throws {
    let source = """
      var items: [Int] = [1, 2]
      var count: Int = 0
      func increment() { if count < 2 { count += 1 } }
      func sample() -> Int { return items[count] }
      """
    let contract = try SwiftSourceCompiler.compile(source: source, moduleName: "CheckFail")
    let (status, transcript) = try runContractCheck(contract)
    XCTAssertEqual(status, 12, transcript)
    XCTAssertTrue(transcript.contains("Invariant sample is violated."), transcript)
    XCTAssertTrue(transcript.contains("State 3: <increment"), transcript)
    XCTAssertTrue(transcript.contains("count = 2"), transcript)
  }

  func testInvariantParametersAreQuantifiedOverTheirBounds() throws {
    let source = """
      var count: Int = 0
      func increment() { if count < 2 { count += 1 } }
      func inBounds(value: Int) -> Bool { return value - count <= 3 }
      """
    let contract = try SwiftSourceCompiler.compile(source: source, moduleName: "ParamInv")
    let module = try contract.translate().module
    XCTAssertTrue(module.contains("\\A value \\in -3..3 :"), module)
    let (status, transcript) = try runContractCheck(contract)
    XCTAssertEqual(status, 0, transcript)
    XCTAssertTrue(
      transcript.contains("4 states generated, 3 distinct states found"), transcript)
  }

  func testParameterizedInvariantFailsForAnOutOfBoundsArgument() throws {
    let source = """
      var count: Int = 0
      func increment() { if count < 2 { count += 1 } }
      func small(value: Int) -> Bool { return value - count < 1 }
      """
    let contract = try SwiftSourceCompiler.compile(source: source, moduleName: "ParamInvBad")
    let (status, transcript) = try runContractCheck(contract)
    XCTAssertEqual(status, 12, transcript)
    XCTAssertTrue(transcript.contains("Invariant small is violated"), transcript)
  }

  func testMultipleSwiftFilesCompileAsOneModel() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let code = try file("Store.swift", in: directory) {
      """
      func deposit(current: Int, amount: Int) -> Int {
        return current + amount
      }
      """
    }
    let model = try file("Model.tla.swift", in: directory) {
      """
      var balance: Int = 2
      func add() {
        if balance >= 3 { return }
        balance = deposit(current: balance, amount: 1)
      }
      func small() -> Bool { return balance < 4 }
      """
    }
    let contract = try SwiftMultiFileCompiler.compile(paths: [model.path, code.path])
    XCTAssertEqual(contract.name, "Model")
    XCTAssertTrue(try contract.translate().config.contains("INVARIANT small"))
    let (status, transcript) = try runContractCheck(contract)
    XCTAssertEqual(status, 0, transcript)
    XCTAssertTrue(
      transcript.contains("2 states generated, 2 distinct states found"), transcript)
  }

  private func runContractCheck(_ contract: Contract) throws -> (Int32, String) {
    let result = try contract.check()
    var lines: [String] = []
    if let failure = result.failure {
      lines.append(failure.message)
      if let initial = failure.initialState {
        lines.append(try formatState(initial))
      }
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

  func testMultiFileReportsStateChangingHelperActions() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let code = try file("Store.swift", in: directory) {
      """
      func bump() -> Int {
        balance = 1
        return balance
      }
      """
    }
    let model = try file("Model.tla.swift", in: directory) {
      """
      var balance: Int = 0
      func add() {
        if balance >= 3 { return }
        balance += 1
      }
      """
    }
    let contract = try SwiftMultiFileCompiler.compile(paths: [model.path, code.path])
    XCTAssertTrue(
      contract.notes.contains {
        $0.contains("does not run `bump` from Store.swift:1 as an action")
          && $0.contains("call it from a model action or move it to Model.tla.swift")
      }, "\(contract.notes)")
  }

  func testMultiFileErrorsNameTheFileThatContainsThem() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let model = try file("Model.swift", in: directory) {
      """
      var x: Int = 0
      func step() { oops() }
      """
    }
    let broken = try file("Broken.swift", in: directory) {
      """
      func oops() {
        let value: Int = true
      }
      """
    }
    XCTAssertThrowsError(try SwiftMultiFileCompiler.compile(paths: [model.path, broken.path])) {
      error in
      guard let error = error as? SwiftSourceFileError else {
        return XCTFail("Expected SwiftSourceFileError, got \(error)")
      }
      XCTAssertEqual(error.path, broken.path)
      XCTAssertEqual(error.line, 2)
    }
  }

  func testCheckReturnTypeMismatchIsRejected() {
    XCTAssertThrowsError(
      try SwiftSourceCompiler.compile(
        source: "var count: Int = 0\nfunc sample() -> Int { return \"bad\" }\n",
        moduleName: "Types")
    ) { error in
      XCTAssertTrue("\(error)".contains("returns String, not declared Int"), "\(error)")
    }
  }

  private func file(_ name: String, in directory: URL, _ source: () -> String) throws -> URL {
    let url = directory.appendingPathComponent(name)
    try source().write(to: url, atomically: true, encoding: .utf8)
    return url
  }
}
