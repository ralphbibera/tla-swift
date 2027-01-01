/// tla-ts src/check-failure.ts, lines 36-205

func getTraceFailure(_ error: TlaEvaluationError, _ output: [OutputLine]) throws -> TraceFailure {
  let failure = try getFailureMessage(
    try isEvalException(error)
      ? TlaEvaluationError("\(unexpectedEvalException)\(try error.message)")
      : error,
    true)
  return TraceFailure(
    code: failure.code, message: failure.message, toolMessage: failure.toolMessage, output: output)
}

func getUnexpectedPrefix(_ error: TlaEvaluationError) throws -> String {
  return try isEvalException(error)
    ? unexpectedEvalException
    : error is TlaSetBoundError
      ? wrongInvocationException
      : error is TlaFileError
        ? fileNotFoundException
        : unexpectedException
}

func getUncaughtFailure(_ failure: TlaEvaluationError) throws -> UncaughtFailure {
  var coded: CodedMessage? = nil
  if try !isEvalException(failure) {
    coded = getCodedMessage(try failure.message)
  }
  if let coded {
    let message = try failure.message
    return UncaughtFailure(
      code: coded.code,
      message: message,
      toolMessage: formatInnerMessage(coded.code, message, true),
      isSummarized: false)
  }
  let prefix = try getUnexpectedPrefix(failure)
  let message = try failure.message
  return UncaughtFailure(
    code: MessageCode.general,
    message: "\(prefix)\(message)",
    toolMessage: "\(prefix)\(formatNestedMessage(message, true))",
    isSummarized: prefix != unexpectedException)
}

private func getInitialExitCode(_ error: TlaEvaluationError) throws -> Int {
  let coded = getCodedMessage(try error.message)
  if let code = getExitCode(error) { return code }
  if let coded, try !isEvalException(error) { return getMessageExitStatus(coded.code) }
  return ExitStatus.error
}

private func getReplayExitCode(_ error: TlaEvaluationError) -> Int {
  let inner = error.cause
  if let inner = inner as? TlaEvaluationError { return getReplayExitCode(inner) }
  if let moduleError = error as? TlaModuleError { return moduleError.exitCode }
  return ExitStatus.specEvaluationFailure
}

private func getCodeExitCode(_ error: TlaEvaluationError) -> Int {
  if let code = getExitCode(error) { return code }
  if let moduleError = error as? TlaModuleError { return moduleError.exitCode }
  return ExitStatus.error
}

func getFailureExitCode(
  _ error: TlaEvaluationError,
  _ failureOptions: FailureOptions,
  _ is174: Bool
) throws -> Int {
  // A translated program stops like this where the checker can't follow it.
  if isRefusal(try error.message) { return ExitStatus.error }
  let isReplayed =
    failureOptions.callStack != nil || failureOptions.isReplaySkipped == true
  switch failureOptions.phase {
  case .initial:
    if isReplayed { return ExitStatus.specEvaluationFailure }
    return is174 ? ExitStatus.success : try getInitialExitCode(error)
  case .behaviorGraph:
    return getCodeExitCode(error)
  case .liveness:
    if failureOptions.fingerprint != nil { return ExitStatus.specEvaluationFailure }
    if failureOptions.callStack != nil {
      return getReplayExitCode(failureOptions.replayError ?? error)
    }
    if let moduleError = error as? TlaModuleError { return moduleError.exitCode }
    return getErrorExitCode(error)
  default:
    if !isReplayed && failureOptions.phase == .next && !is174 { return getCodeExitCode(error) }
    if !isReplayed { return getErrorExitCode(error) }
    if failureOptions.fingerprint != nil { return ExitStatus.specEvaluationFailure }
    return getReplayExitCode(failureOptions.replayError ?? error)
  }
}

func getReplayFailure(
  _ environment: Environment,
  _ replay: (Environment) throws -> Void
) throws -> ReplayFailure? {
  let tracing = createTracingEnvironment(environment)
  guard let callStack = tracing.callStack else { return nil }
  do {
    try replay(tracing)
    return nil
  } catch {
    if isStackOverflow(error) { return ReplayFailure(callStack: [], fingerprint: nil) }
    if error is TlaOutOfMemoryError {
      return ReplayFailure(callStack: callStack.expressions, fingerprint: callStack.fingerprint)
    }
    guard let tlaError = error as? TlaEvaluationError else { return nil }
    return ReplayFailure(
      callStack: callStack.expressions,
      fingerprint: callStack.fingerprint,
      replayError: tlaError)
  }
}

private func freezeFingerprintFailure(
  _ error: TlaEvaluationError,
  _ receivers: ValueArray,
  _ callStack: CallStack
) throws -> TlaEvaluationError {
  let sources = getValueSources(callStack, receivers.items.map { Optional($0) })
  if !sources.isEmpty || error is TlaSetBoundError {
    // TLC's ModelChecker prints the frames an evaluation froze while it fingerprinted the state, in place of the fingerprint trace.
    if !callStack.isFrozen { callStack.expressions.removeAll() }
    callStack.isFrozen = true
    if !sources.isEmpty {
      callStack.fingerprint = FingerprintFailure(sources: sources, reason: try error.message)
    }
  }
  return error
}

func traceFingerprintFailure<Input>(
  _ error: TlaEvaluationError,
  _ fingerprint: (Input) throws -> Any,
  _ input: Input,
  _ callStack: CallStack,
  _ coverage: Coverage?
) throws -> TlaEvaluationError {
  let depth = callStack.expressions.count
  let failure = try runUncounted(coverage) {
    try getFingerprintFailure({ (value: Input) in _ = try fingerprint(value) }, input)
  }
  if callStack.expressions.count > depth {
    callStack.expressions.removeLast(callStack.expressions.count - depth)
  }
  return try freezeFingerprintFailure(error, failure?.receivers ?? ValueArray(), callStack)
}

func formatReplayed(_ state: StateRecord, _ callStack: CallStack) throws -> String {
  var text = ""
  let failure = try getFingerprintFailure(
    { (printed: StateRecord) in
      text = try formatInitialState(printed)
    }, state)
  if let failure {
    throw try freezeFingerprintFailure(failure.error, failure.receivers, callStack)
  }
  return text
}

func fingerprintReplayed(_ fingerprintState: State, _ order: [Int], _ callStack: CallStack) throws {
  for index in order {
    let failure = try getFingerprintFailure(fingerprintValue, fingerprintState[index])
    if let failure {
      throw try freezeFingerprintFailure(failure.error, failure.receivers, callStack)
    }
  }
}
