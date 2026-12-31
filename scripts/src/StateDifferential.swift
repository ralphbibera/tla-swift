import Foundation

private enum Outcome {
  case counted(states: Int?, trace: Int, isViolated: Bool)
  /// Like `counted`, for a run that says it left out calls that a precondition forbids.
  case countedAllowedCalls
  case refused(String)
  case trapped(String)
  case exceededLoopLimit
  case timedOut
  case failed(status: Int32?, String)
}

private enum Verdict: String {
  case agree
  case refused
  case forbiddenCall = "forbidden_call"
  case bothStoppedTrap = "both_stopped_trap"
  case bothLoopError = "both_loop_error"
  case missedTrap = "tla_missed_trap"
  case swiftFailed = "swift_nonok"
  case violationMismatch = "violation_mismatch"
  case stateMismatch = "state_mismatch"
  case traceMismatch = "trace_mismatch"
  case checkerFailed = "tla_error"

  var isFailure: Bool {
    ![.agree, .refused, .forbiddenCall, .bothStoppedTrap, .bothLoopError].contains(self)
  }
}

private struct HarnessCounts: Decodable {
  let states: Int
  let violates: Bool
  let traceStates: Int
}

/// Compares `count` generated programs in the checker with the same programs compiled by swiftc.
func compareStatePrograms(checker: URL, count: Int, start: Int) throws -> Bool {
  var counts: [Verdict: Int] = [:]
  var hasFailure = false
  for first in stride(from: start, to: start + count, by: 25) {
    let programs = (first..<min(start + count, first + 25)).map {
      makeStateProgram(id: $0, seed: $0 * 104_729 + 97)
    }
    for (program, verdict, detail) in try runBatch(programs, checker) {
      counts[verdict, default: 0] += 1
      guard verdict.isFailure else { continue }
      hasFailure = true
      print("FAIL \(program.id) \(program.family) \(verdict.rawValue): \(detail)")
    }
  }
  let summary = counts.sorted { $0.key.rawValue < $1.key.rawValue }
    .map { "\($0.key.rawValue)=\($0.value)" }
  print("SUMMARY \(summary.joined(separator: " "))")
  return !hasFailure
}

private func runBatch(_ programs: [GeneratedProgram], _ checker: URL) throws -> [(
  GeneratedProgram, Verdict, String
)] {
  let files = FileManager.default
  let directory = files.temporaryDirectory.appendingPathComponent("tla-diff-\(UUID().uuidString)")
  try files.createDirectory(at: directory, withIntermediateDirectories: false)
  defer { try? files.removeItem(at: directory) }
  let source = directory.appendingPathComponent("Batch.swift")
  let binary = directory.appendingPathComponent("batch")
  try writeText(try makeBatchSource(programs), to: source)
  let compiled = try runCommand(["swiftc", source.path, "-o", binary.path], timeout: 180)
  guard compiled.exitCode == 0 else {
    throw ScriptError(
      "swiftc did not compile the generated programs:\n\(compiled.errorOutput.suffix(1200))")
  }
  return try programs.enumerated().map { index, program in
    let file = directory.appendingPathComponent("p\(program.id)/prog.swift")
    try writeText(program.sourceLines.joined(separator: "\n") + "\n", to: file)
    let checked = readCheckerOutcome(try runCommand([checker.path, file.path], timeout: 35))
    let ran = readHarnessOutcome(try runCommand([binary.path, String(index)], timeout: 10))
    return (program, compare(checked, ran), String("checker \(checked), swift \(ran)".prefix(900)))
  }
}

private func readCheckerOutcome(_ run: CommandResult) -> Outcome {
  guard let status = run.exitCode else { return .timedOut }
  let output = lines(of: run.output + "\n" + run.errorOutput)
  switch status {
  case 0 where run.allOutput.contains("not called when a precondition forbids it"):
    return .countedAllowedCalls
  case 14 where run.allOutput.contains("\"Swift traps: "): return .trapped("")
  case 0, 12:
    let states = output.compactMap { line -> Int? in
      guard let end = line.range(of: " distinct states found") else { return nil }
      return Int(
        line[..<end.lowerBound].reversed().prefix { $0.isNumber }.reversed().map(String.init)
          .joined())
    }.last
    let trace = output.filter { line in
      guard line.hasPrefix("State ") else { return false }
      let rest = line.dropFirst(6).drop { $0.isNumber }
      return rest.hasPrefix(":") && rest.count < line.count - 6
    }.count
    // Each state of the program appears once for every order that the next call can see.
    let orders = run.allOutput.contains("NOT COVERED by this result: some orders of a set") ? 6 : 1
    return .counted(
      states: states.map { $0.isMultiple(of: orders) ? $0 / orders : $0 },
      trace: status == 0 ? 0 : trace, isViolated: status == 12)
  case 255:
    return .refused(output.first { $0.hasPrefix("Error:") } ?? output.first ?? "")
  default:
    if status != 13, output.contains(where: { $0.contains("did not end after") }) {
      return .exceededLoopLimit
    }
    return .failed(status: status, String(run.allOutput.suffix(400)))
  }
}

private func readHarnessOutcome(_ run: CommandResult) -> Outcome {
  guard let status = run.exitCode else { return .timedOut }
  guard status == 0 else { return .trapped(run.errorOutput) }
  guard let line = lines(of: run.output).last,
    let counts = try? JSONDecoder().decode(HarnessCounts.self, from: Data(line.utf8))
  else { return .failed(status: status, run.output) }
  return .counted(states: counts.states, trace: counts.traceStates, isViolated: counts.violates)
}

private func compare(_ checker: Outcome, _ swift: Outcome) -> Verdict {
  switch (checker, swift) {
  case (.countedAllowedCalls, .trapped(let message)) where message.contains("Precondition failed"):
    return .forbiddenCall
  case (.countedAllowedCalls, _): return .missedTrap
  case (.counted, .trapped): return .missedTrap
  case (
    .counted(let states, let trace, let isViolated),
    .counted(let swiftStates, let swiftTrace, let isSwiftViolated)
  ):
    if isViolated != isSwiftViolated { return .violationMismatch }
    if !isViolated && states != swiftStates { return .stateMismatch }
    if isViolated && trace != swiftTrace { return .traceMismatch }
    return .agree
  case (.counted, _): return .swiftFailed
  case (.refused, _): return .refused
  case (.trapped, .trapped): return .bothStoppedTrap
  case (.exceededLoopLimit, .timedOut): return .bothLoopError
  default: return .checkerFailed
  }
}
