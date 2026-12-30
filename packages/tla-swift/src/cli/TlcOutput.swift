/// tla-ts src/cli/tlc-output.ts
import Foundation

private func printTraceOutput(_ printer: MessagePrinter, _ lines: [OutputLine]?) throws {
  guard let lines else { return }
  for line in lines {
    switch line {
    case .text(let text):
      printer.printOutput(text)
    case .initialStatesProgress(let progress):
      try printInitialStatesProgress(printer, progress.count)
    case .warning(let warning):
      try printer.print(warning.code, .warning, warning.text)
    case .exception(let failure):
      try printer.print(
        failure.code,
        .error,
        printer.isTool ? failure.toolMessage : failure.message
      )
    case .violation(let violationProgress):
      _ = try printViolation(violationProgress.status, violationProgress.violation, printer)
    case .initialStateViolation(let initial):
      let headline = getInitialViolationHeadline(initial.status, initial.name)
      try printer.print(headline.code, .error, "\(headline.text)\n\(initial.text)")
    }
  }
}

private let behaviorHeading = (
  code: MessageCode.behaviorUpToThisPoint,
  text: "The behavior up to this point is:"
)

private let counterExampleHeading = (
  code: MessageCode.counterExample,
  text: "The following behavior constitutes a counter-example:\n"
)

enum TraceMode {
  case errorTrace
  case counterExample
  case finalLasso

  var heading: (code: Int, text: String) {
    switch self {
    case .errorTrace: return behaviorHeading
    case .counterExample, .finalLasso: return counterExampleHeading
    }
  }

  var isLastDiffed: Bool {
    switch self {
    case .errorTrace: return false
    case .counterExample, .finalLasso: return true
    }
  }
}

private func printTraceState(
  _ printer: MessagePrinter, _ level: Int, _ step: TraceStep, _ text: String
) throws {
  var label = step.label ?? step.action
  if !printer.actionLabels.isEmpty, let name = label?.prefix(while: { $0 != " " && $0 != "(" }) {
    label = printer.actionLabels[String(name)] ?? label
  }
  try printer.print(
    MessageCode.statePrint2,
    .state,
    "\(level): <\(label ?? "Initial predicate")>\n\(text)"
  )
}

private func printTrace(
  _ printer: MessagePrinter,
  _ trace: [TraceStep],
  _ mode: TraceMode,
  _ isFailed: Bool
) throws {
  let heading = mode.heading
  let isRebuiltAfterHeading = mode != .errorTrace && printer.version == .v174
  if !trace.isEmpty || isFailed {
    try printer.print(heading.code, .error, heading.text)
  }
  do {
    for index in 0..<trace.count {
      let step = trace[index]
      if index > 0 || isRebuiltAfterHeading {
        try printTraceOutput(printer, step.output)
      }
      try printTraceOutput(printer, step.aliasOutput)
      let isDiffed =
        printer.isDiffTrace
        && index > 0
        && (mode.isLastDiffed || index < trace.count - 1)
      let stateText: String
      if let text = step.text {
        stateText = text
      } else {
        let base = isDiffed ? try getDiffBase(step.state, trace[index - 1].state) : nil
        stateText = try formatState(step.state, base, index + 1)
      }
      try printTraceState(printer, index + 1, step, stateText)
    }
  } catch {
    // TLC's LiveCheck#check calls System.exit(1) once it reports what a LiveWorker threw.
    if mode == .finalLasso, let evaluationError = error as? TlaEvaluationError {
      let failure =
        isTraceStateFailure(evaluationError)
        ? try getTraceFailure(evaluationError, [])
        : TraceFailure(
          code: MessageCode.general,
          message: try evaluationError.message,
          toolMessage: try evaluationError.message,
          output: []
        )
      throw setExitCode(TlaEvaluationError(failure.message), ExitStatus.abort)
    }
    if isTraceStateFailure(error), let evaluationError = error as? TlaEvaluationError {
      try printTraceFailure(printer, try getTraceFailure(evaluationError, []))
    } else {
      try printer.print(MessageCode.general, .error, try getTracePrintFailure(error))
    }
  }
}

private func getTemporalHeadline(_ names: [String], _ innerVersion: TlcVersion) -> String {
  if innerVersion == .v174 || names.isEmpty {
    return "Temporal properties were violated.\n"
  }
  if names.count == 1 {
    return "Temporal property \(names[0]) was violated.\n"
  }
  let head = names.dropLast().joined(separator: ", ")
  let comma = names.count > 2 ? "," : ""
  return "Temporal properties \(head)\(comma) and \(names[names.count - 1]) were violated.\n"
}

private func formatFingerprintTrace(_ sources: [Expression]) -> String {
  var filtered: [Expression] = []
  filtered.reserveCapacity(sources.count)
  for index in 0..<sources.count {
    let source = sources[index]
    if index == 0 || source !== sources[index - 1] {
      filtered.append(source)
    }
  }
  return filtered.enumerated()
    .map { index, source in "\(index)) \(describeRange(source))\n" }
    .reversed()
    .joined()
}

private func formatCallStack(_ expressions: [Expression]) -> String {
  if expressions.isEmpty { return "    The error call stack is empty.\n" }
  var lines: [String] = []
  for index in 0..<expressions.count {
    let expression = expressions[index]
    if index > 0 && expression === expressions[index - 1] { continue }
    guard let range = expression.location.range else { continue }
    lines.append(
      "\(lines.count). Line \(range.start.line), column \(range.start.column) to line \(range.end.line), column \(range.end.column) in \(range.module)\n"
    )
  }
  return "\(lines.joined())\n"
}

private func printPostcondition(_ printer: MessagePrinter, _ postcondition: Postcondition?) throws {
  guard let postcondition else { return }
  if let counts = postcondition.counts { printer.printOutput(counts) }
  try printer.print(
    postcondition.code,
    .error,
    formatInnerMessage(postcondition.code, postcondition.message, printer.isTool)
  )
}

private func printTraceFailure(_ printer: MessagePrinter, _ traceFailure: TraceFailure?) throws {
  guard let traceFailure else { return }
  try printTraceOutput(printer, traceFailure.output)
  try printer.print(
    traceFailure.code,
    .error,
    printer.isTool ? traceFailure.toolMessage : traceFailure.message
  )
}

private func getViolationHeadline(
  _ status: CheckStatus,
  _ violation: Violation,
  _ isInitial: Bool,
  _ printer: MessagePrinter
) -> (code: Int, text: String)? {
  let name = violation.name
  let temporal = (
    code: MessageCode.temporalPropertyViolated,
    text: getTemporalHeadline(violation.properties ?? [name], printer.version)
  )
  switch status {
  case .success, .error:
    return nil
  case .assumptionViolation:
    if let message = violation.message {
      return (
        code: MessageCode.assumptionEvaluationError,
        text: formatInnerMessage(
          MessageCode.assumptionEvaluationError,
          "Evaluating assumption \(name) failed.\n\(message)",
          printer.isTool
        )
      )
    }
    return (code: MessageCode.assumptionFalse, text: "Assumption \(name) is false.")
  case .deadlock:
    return (code: MessageCode.deadlockReached, text: "Deadlock reached.")
  case .invariantViolation:
    return isInitial
      ? getInitialViolationHeadline(.invariantViolation, name)
      : (code: MessageCode.invariantViolatedBehavior, text: "Invariant \(name) is violated.")
  case .propertyViolation:
    return temporal
  case .livenessViolation:
    if violation.loopStart != nil { return temporal }
    return isInitial
      ? getInitialViolationHeadline(.livenessViolation, name)
      : (
        code: MessageCode.actionPropertyViolatedBehavior,
        text: "Action property \(name) is violated."
      )
  case .postconditionViolation:
    let code = violation.postcondition?.code ?? MessageCode.general
    return (
      code: code,
      text: formatInnerMessage(
        code,
        violation.message ?? "Postcondition \(name) is false.",
        printer.isTool
      )
    )
  // TLC returns TLC_ASSUMPTION_FALSE for a FALSE _PERIODIC without printing its message.
  case .periodicViolation:
    return nil
  }
}

@discardableResult
func printViolation(
  _ status: CheckStatus,
  _ violation: Violation,
  _ printer: MessagePrinter,
  _ lassoMode: TraceMode = .counterExample
) throws -> Bool {
  let loopStart = violation.loopStart
  let isInitial =
    loopStart == nil
    && violation.trace.count == 1
    && violation.traceFailure == nil
    && (status == .invariantViolation || status == .livenessViolation)
  let headline = getViolationHeadline(status, violation, isInitial, printer)
  let isProperty = status == .propertyViolation
  let isLasso = loopStart != nil && !isProperty
  let isCounterExample = isProperty || isLasso
  let isRebuiltFirst = isCounterExample && printer.version != .v174
  if isRebuiltFirst { try printTraceOutput(printer, violation.trace.first?.output) }
  if let counts = violation.counts { printer.printOutput(counts) }
  if isInitial { try printTraceOutput(printer, violation.trace[0].aliasOutput) }
  if let headline {
    let text: String
    if isInitial {
      let stateText = try violation.trace[0].text ?? formatInitialState(violation.trace[0].state)
      text = "\(headline.text)\n\(stateText)"
    } else {
      text = headline.text
    }
    try printer.print(headline.code, .error, text)
  }
  if !isInitial {
    if !isCounterExample { try printTraceOutput(printer, violation.trace.first?.output) }
    try printTrace(
      printer,
      violation.trace,
      isLasso ? lassoMode : isProperty ? .counterExample : .errorTrace,
      violation.traceFailure != nil
    )
  }
  try printTraceFailure(printer, violation.traceFailure)
  try printTraceOutput(printer, violation.traceOutput)
  if isLasso, let loopStart {
    let label = violation.loopLabel
    let suffix = label.map { ": <\($0)>\n" } ?? ""
    // Deviation from TLC: LiveWorker#printTrace prints a cycle that ends on its first state's fingerprint as stuttering, numbered after that first state.
    if loopStart == violation.trace.count - 1 {
      try printer.print(MessageCode.statePrint3, .state, "\(loopStart + 2): Stuttering")
    } else if printer.isTool {
      try printer.print(MessageCode.backToState, .state, "\(loopStart + 1): Back to state\(suffix)")
    } else {
      writeStdout("Back to state \(loopStart + 1)\(suffix)\n")
    }
  }
  if let warning = violation.warning, printer.version != .v174 {
    try printer.print(warning.code, .warning, warning.text)
  }
  let postcondition =
    violation.unwitnessed
    ?? (status == .postconditionViolation ? nil : violation.postcondition)
  try printTraceOutput(printer, violation.postconditionOutput)
  try printPostcondition(printer, postcondition)
  try printTraceOutput(printer, violation.trailingOutput)
  return !isInitial && status != .assumptionViolation
}

private func printNestedExpressions(_ printer: MessagePrinter, _ callStack: [Expression]) throws {
  try printer.print(
    MessageCode.nestedExpression,
    .error,
    "The error occurred when TLC was evaluating the nested\nexpressions at the following positions:\n\(formatCallStack(callStack))"
  )
}

private func printSuccess(
  _ printer: MessagePrinter, _ optimistic: Double, _ actual: Double?
) throws {
  var lines = [
    "Model checking completed. No error has been found.",
    "  Estimates of the probability that TLC did not check all reachable states",
    "  because two distinct states had the same fingerprint:",
    "  calculated (optimistic):  val = \(try formatProbability(optimistic))",
  ]
  if let actual {
    lines.append("  based on the actual fingerprints:  val = \(try formatProbability(actual))")
  }
  try printer.print(MessageCode.success, .none, lines.joined(separator: "\n"))
}

func printDepthFirst(
  _ printer: MessagePrinter,
  _ output: DepthFirstOutput,
  _ startTime: Int
) throws {
  switch output {
  case .message(let code, let isError, let message, let toolMessage):
    try printer.print(
      code,
      isError ? .error : .none,
      printer.isTool ? toolMessage : message
    )
  case .coverage(let coverage):
    try printCoverage(printer, coverage, startTime)
  case .state(let number, let text, let isInvariant):
    try printer.print(
      isInvariant ? MessageCode.statePrint2 : MessageCode.statePrint1,
      .state,
      "\(number):\(isInvariant ? " " : "")\n\(text)"
    )
  case .nestedExpressions(let callStack):
    try printNestedExpressions(printer, callStack)
  case .traceSpec:
    return
  case .success(let optimistic, let actual):
    try printSuccess(printer, optimistic, actual)
  }
}

func printFailure(_ failure: EvaluationFailure, _ printer: MessagePrinter) throws {
  let message = printer.isTool ? failure.toolMessage : failure.message
  func printCallStack() throws {
    if let fingerprint = failure.fingerprint {
      let trace =
        failure.callStack?.isEmpty == false && printer.version != .v174
        ? formatCallStack(failure.callStack ?? [])
        : formatFingerprintTrace(fingerprint.sources)
      try printer.print(
        MessageCode.fingerprintFailed,
        .error,
        "TLC was unable to fingerprint.\n\nFingerprint Stack Trace:\n\(trace)\nReason:\n\(formatNestedMessage(fingerprint.reason, printer.isTool))"
      )
      return
    }
    if let callStack = failure.callStack {
      try printNestedExpressions(printer, callStack)
    }
  }
  if let liveCallStack = failure.liveCallStack {
    try printNestedExpressions(printer, liveCallStack)
  }
  let initialState = try failure.initialState.map {
    "While working on the initial state:\n\(try formatErrorState($0))"
  }
  try printer.print(
    initialState != nil ? MessageCode.initialState : failure.code,
    .error,
    initialState.map { "\(message)\n\($0)" } ?? message
  )
  try printTraceOutput(printer, failure.trace.first?.output)
  try printTrace(printer, failure.trace, .errorTrace, failure.traceFailure != nil)
  try printTraceFailure(printer, failure.traceFailure)
  try printTraceOutput(printer, failure.traceOutput)
  try printPostcondition(printer, failure.postcondition)
  try printTraceOutput(printer, failure.trailingOutput)
  try printCallStack()
}

private func printEndlessCounter(_ printer: MessagePrinter, _ counter: EndlessCounter) throws {
  try printer.print(
    MessageCode.success,
    .none,
    "Model checking completed. No error has been found."
  )
  try printer.print(
    MessageCode.stats,
    .none,
    "tla-swift stopped because \(counter.name) counts \(counter.isCountingUp ? "up" : "down") for ever and nothing reads it. It checked every state that differs in more than that number, so the result holds for every value of \(counter.name)."
  )
}

func printResult(
  _ result: CheckResult,
  _ printer: MessagePrinter,
  _ timing: Timing,
  _ endlessCounter: EndlessCounter? = nil
) throws {
  if let endlessCounter, result.status == .success {
    try printEndlessCounter(printer, endlessCounter)
    return
  }
  if let failure = result.failure {
    // TLC's DoInitFunctor prints each initial state that runs out of memory as it finds it, which the check reports as progress.
    if failure.code != MessageCode.outOfMemoryTooManyInit && failure.statistics != .first {
      try printFailure(failure, printer)
    }
  } else if let violation = result.violation {
    if try !printViolation(result.status, violation, printer, .finalLasso) { return }
    if let additionalViolation = result.additionalViolation {
      _ = try printViolation(.propertyViolation, additionalViolation, printer)
    }
    if let liveCallStack = result.liveCallStack {
      try printNestedExpressions(printer, liveCallStack)
    }
  } else if result.status == .success {
    try printLivenessEnd(printer, timing)
    try printSuccess(
      printer,
      getOptimisticProbability(result.distinctStates, result.generatedStates),
      result.fingerprintDistance.map { try getActualProbability($0) }
    )
  }
  if result.failure?.statistics == .omitted { return }
  if result.status != .success { try printLivenessEnd(printer, timing) }
  if let coverage = result.coverage {
    try printCoverage(printer, coverage, timing.startTime)
  }
  if printer.isTool {
    let minutes = Double(max(tlcOutputNowMs() - timing.startTime, 1)) / 60_000
    let statistics = SearchStatistics(
      generatedStates: result.generatedStates,
      distinctStates: result.distinctStates,
      queuedStates: result.queuedStates,
      depth: result.depth,
      coverage: result.coverage
    )
    try printProgress(
      printer,
      statistics,
      (
        generated: Int((Double(result.generatedStates) / minutes).rounded(.down)),
        distinct: Int((Double(result.distinctStates) / minutes).rounded(.down))
      )
    )
  }
  try printer.print(
    MessageCode.stats,
    .none,
    "\(result.generatedStates) states generated, \(result.distinctStates) distinct states found, \(result.queuedStates) states left on queue."
  )
  let is174 = printer.version == .v174
  let outDegrees = is174 ? (result.outDegrees ?? result.violationOutDegrees) : result.outDegrees
  if !is174 || outDegrees != nil {
    try printer.print(
      MessageCode.searchDepth,
      .none,
      "The depth of the complete state graph search is \(is174 ? max(result.depth, 1) : result.depth)."
    )
  }
  if let outDegree = outDegrees.flatMap(getOutDegreeSummary) {
    try printer.print(MessageCode.stateGraphOutdegree, .none, outDegree)
  }
  if let failure = result.failure, failure.statistics == .first {
    try printFailure(failure, printer)
  }
}

private func formatBigInteger(_ value: BigInteger) -> String {
  let zero = BigInteger(0)
  let ten = BigInteger(10)
  if !(value > zero) { return "0" }
  var current = value
  var digits: [UInt8] = []
  while current > zero {
    let digit = current.remainder(dividingBy: ten).clamped
    digits.append(UInt8(ascii: "0") + UInt8(digit))
    current = current.divided(by: 10)
  }
  return String(decoding: digits.reversed(), as: UTF8.self)
}

func printSimulation(
  _ printer: MessagePrinter,
  _ output: SimulationOutput,
  _ startTime: Int
) throws {
  switch output {
  case .message(let code, let level, let message, let toolMessage):
    try printer.print(code, level, printer.isTool ? toolMessage : message)
  case .coverage(let coverage):
    try printCoverage(printer, coverage, startTime)
  case .behavior(let trace, let levels, let printedStates, let printFailure, let trailingOutput):
    if !trace.isEmpty {
      try printer.print(behaviorHeading.code, .error, behaviorHeading.text)
    }
    for index in 0..<trace.count {
      let step = trace[index]
      try printTraceOutput(printer, step.aliasOutput)
      if index < printedStates.count {
        try printTraceState(printer, levels[index], step, printedStates[index])
      }
    }
    try printTraceOutput(printer, trailingOutput)
    if let printFailure {
      try printer.print(MessageCode.general, .error, printFailure)
    }
  case .errorState(let state, let level):
    try printer.print(MessageCode.errorState, .none, "The error state is:\n")
    try printer.print(
      MessageCode.statePrint1,
      .state,
      ":\n\(try formatState(state, nil, level))"
    )
  case .traceSpec:
    return
  case .progress(let statistics):
    let is174 = printer.version == .v174
    if printer.isTool {
      try printer.print(
        MessageCode.simulationProgress,
        .none,
        "Progress(\(is174 ? -1 : statistics.traces)) at \(formatTlcDate(Date())): \(statistics.generatedStates) states generated, -1 distinct states found, -1 states left on queue."
      )
      return
    }
    let variance = statistics.levelM2 / Double(statistics.traces + 1)
    let roundedVariance = Int((variance + 0.5).rounded(.down))
    let roundedDeviation = Int((sqrt(variance) + 0.5).rounded(.down))
    try printer.print(
      MessageCode.simulationProgress,
      .none,
      is174
        ? "Progress: \(statistics.generatedStates) states checked."
        : "Progress: \(statistics.generatedStates) states checked, \(statistics.traces) traces generated (trace length: mean=\(statistics.levelMean), var(x)=\(roundedVariance), sd=\(roundedDeviation))"
    )
  case .summary(let statistics):
    let is174 = printer.version == .v174
    if printer.isTool {
      try printer.print(
        MessageCode.simulationProgress,
        .none,
        "Progress(\(is174 ? -1 : statistics.traces)) at \(formatTlcDate(Date())): \(statistics.generatedStates) states generated, -1 distinct states found, -1 states left on queue."
      )
    }
    try printer.print(
      MessageCode.simulationStats,
      .none,
      "The number of states generated: \(statistics.generatedStates)\nSimulation using seed \(statistics.seed) and aril \(formatBigInteger(statistics.aril))"
    )
  }
}
