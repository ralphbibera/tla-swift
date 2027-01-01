import Foundation

typealias ObservedState = OrderedMap<[UInt16], JsonElement>

func readTraceFile(_ path: String) throws -> [ObservedState] {
  guard FileManager.default.fileExists(atPath: path) else {
    throw TlaTraceError("The trace file \(path) doesn't exist")
  }
  return try parseObservedTrace(String(contentsOfFile: path, encoding: .utf8), path)
}

func parseObservedTrace(_ source: String, _ path: String) throws -> [ObservedState] {
  var text = source
  if text.first == "\u{feff}" { text.removeFirst() }
  func parseStep(_ text: String, _ place: String) throws -> JsonElement {
    do {
      _ = try JSONSerialization.jsonObject(with: Data(text.utf8), options: [.fragmentsAllowed])
      return try readJson(Array(text.utf16))
    } catch {
      throw TlaTraceError(
        "\(place) isn't JSON: \(error). A trace file holds a JSON array of steps, or one step in JSON on each line."
      )
    }
  }
  var steps: [JsonElement] = []
  if text.trimmingCharacters(in: .whitespacesAndNewlines).first == "[" {
    guard case .array(let array) = try parseStep(text, path) else {
      throw TlaTraceError("Expected an array of steps in \(path)")
    }
    steps = array
  } else {
    for (index, line) in text.components(separatedBy: "\n").enumerated()
    where !line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      steps.append(try parseStep(line, "Line \(index+1) of \(path)"))
    }
  }
  return try steps.enumerated().map { index, step in
    guard case .object(let state) = step else {
      throw TlaTraceError("Step \(index) of \(path) isn't an object")
    }
    return state
  }
}

func checkTraceFile(_ path: String, _ options: CheckOptions, _ printer: MessagePrinter) throws
  -> Int
{
  let result: TraceValidation
  do {
    result = try validateTrace(options, readTraceFile(path))
  } catch let error as TlaTraceError {
    writeStderr("TlaTraceError: \(error.message)\n")
    return ExitStatus.error
  }
  let status: Int
  switch result.verdict {
  case .allowed(let length):
    let count = length == 1 ? "its 1 step" : "all of its \(length) steps"
    try printer.print(
      MessageCode.success, .none,
      "The spec allows the trace: a behavior of the spec matches \(count).")
    status = ExitStatus.success
  case .contracts(let length):
    let count = length == 1 ? "its 1 step keeps" : "all of its \(length) steps keep"
    try printer.print(
      MessageCode.success, .none, "The contracts allow the trace: \(count) to them.")
    status = ExitStatus.success
  case .brokenContractState(let name, let index):
    try printer.print(
      MessageCode.general, .error,
      "Invariant \(silWritten(name)) is violated at step \(index) of the trace.")
    status = ExitStatus.safetyViolation
  case .mismatch(let message, let index, let step, let trace):
    try printer.print(MessageCode.general, .error, message)
    let isCall = options.programView?.hasContracts == true
    let action = isCall ? "" : step.action.map { " (\($0))" } ?? ""
    let call = isCall && index > 0 ? step.program.map { [$0.call] } ?? [] : []
    let fields =
      call
      + step.state.entries.map {
        "\(String(decoding:$0.key,as:UTF16.self)) = \(formatObserved($0.value))"
      }
    let values = fields.isEmpty ? "no variables" : fields.joined(separator: "\n")
    try printer.print(
      MessageCode.general, .none, "Step \(index) of the trace\(action):\n\(values)\n")
    try printTrace(printer, trace, .errorTrace, false)
    status = ExitStatus.traceMismatch
  case .invariant(let violation):
    _ = try printViolation(.invariantViolation, violation, printer)
    status = ExitStatus.safetyViolation
  case .assumption(let violation):
    _ = try printViolation(.assumptionViolation, violation, printer)
    status = ExitStatus.assumptionViolation
  }
  try printer.print(
    MessageCode.stats, .none,
    "\(result.generated) states generated, \(result.distinct) distinct states found, 0 states left on queue."
  )
  return status
}
