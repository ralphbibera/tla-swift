/// tla-ts src/errors.ts, without the errors of the JavaScript front end.

private func getUnexpectedThrowable(_ throwableClass: String) -> String {
  "TLC threw an unexpected exception.\nThis was probably caused by an error in the spec or model.\nSee the User Output or TLC Console for clues to what happened.\nThe exception was a \(throwableClass)\n"
}

func getUnexpectedException(_ exceptionClass: String) -> String {
  "\(getUnexpectedThrowable(exceptionClass)): "
}

let unexpectedStackOverflow =
  "\(getUnexpectedThrowable("java.lang.StackOverflowError"))java.lang.StackOverflowError"
let unexpectedException = getUnexpectedException("java.lang.RuntimeException")
let unexpectedEvalException = getUnexpectedException("tlc2.tool.EvalException")
let wrongInvocationException = getUnexpectedException("util.WrongInvocationException")
let fileNotFoundException = getUnexpectedException("java.io.FileNotFoundException")

/// JavaScript throws a RangeError when its stack is full. checkStack throws this instead.
final class EngineStackOverflow: Error {}

func isStackOverflow(_ error: any Error) -> Bool { error is EngineStackOverflow }

class TlaError: Error, @unchecked Sendable {
  private var text: String?
  private var describe: (() throws -> String)?
  final let cause: (any Error)?
  final var assignedExitCode: Int?

  init(_ message: String, cause: (any Error)? = nil) {
    text = message
    self.cause = cause
  }

  fileprivate init(describe: @escaping () throws -> String, cause: (any Error)?) {
    self.describe = describe
    self.cause = cause
  }

  /// A deferred message is formatted once, when it is first read, and formatting can fail.
  final var message: String {
    get throws {
      if let text { return text }
      let text = try describe?() ?? ""
      self.text = text
      describe = nil
      return text
    }
  }
}

class TlaEvaluationError: TlaError, @unchecked Sendable {
  final var unsortedSet: ObjectValue?

  override init(_ message: String, cause: (any Error)? = nil) { super.init(message, cause: cause) }

  init(deferred describe: @escaping () throws -> String, cause: (any Error)? = nil) {
    super.init(describe: describe, cause: cause)
  }

  final func formatMessage() throws { _ = try message }
}

struct SyntaxFailure {
  struct Proof {
    let stop: Point
    let exception: String
    let printed: String
  }

  let reason: String
  let line: Int
  let column: Int
  let isEnd: Bool
  var proof: Proof?
}

struct SanyError {
  let location: String
  let message: String
  /// SANY drops an error it already has only when the codes match too, so two errors can share text.
  var code: String?
}

struct SanyReport {
  let errors: [SanyError]
  let warnings: [SanyError]
  let isFatal: Bool
  var parseError: String?
}

class TlaSyntaxError: TlaError, @unchecked Sendable {
  final var failure: SyntaxFailure?
  final var sany: SanyReport?

  init(
    _ message: String, cause: (any Error)? = nil, failure: SyntaxFailure? = nil,
    sany: SanyReport? = nil
  ) {
    self.failure = failure
    self.sany = sany
    super.init(message, cause: cause)
  }
}

class TlaSanyFatalError: TlaSyntaxError, @unchecked Sendable {
  final let location: String?
  final let parseError: String?

  init(_ message: String, _ location: String?, _ parseError: String? = nil) {
    self.location = location
    self.parseError = parseError
    super.init(message)
  }
}

final class TlaMissingModuleError: TlaSanyFatalError, @unchecked Sendable {
  override init(_ name: String, _ importer: String?, _ location: String?) {
    super.init(
      "Cannot find source file for module \(name) imported in module \(importer ?? "undefined").",
      location)
  }
}

func createSanyError(
  _ errors: [SanyError], isFatal: Bool = false, parseError: String? = nil,
  warnings: [SanyError] = []
) -> TlaSyntaxError {
  TlaSyntaxError(
    errors.map { "\($0.location)\n\n\($0.message)" }.joined(separator: "\n\n"),
    sany: SanyReport(
      errors: errors, warnings: warnings, isFatal: isFatal, parseError: parseError))
}

func createMissingModuleError(_ name: String, _ importer: String?) -> TlaSyntaxError {
  let importer = importer ?? "undefined"
  return createSanyError(
    [
      SanyError(
        location: "In module \(importer)",
        message: "Cannot find source file for module \(name) imported in module \(importer).")
    ], isFatal: true)
}

func formatSanyWarnings(_ warnings: [SanyError]) -> String {
  let texts = warnings.map { "\($0.location)\n\n\($0.message)\n\n\n" }
  return "*** Warnings: \(warnings.count)\n\n\(texts.joined(separator: "\n"))"
}

func formatRange(_ range: SourceRange) -> String {
  "line \(range.start.line), col \(range.start.column) to line \(range.end.line), col \(range.end.column) of module \(range.module)"
}

func createSemanticError(_ message: String, _ range: SourceRange) -> TlaSyntaxError {
  createSanyError([SanyError(location: formatRange(range), message: message)])
}

final class TlaConfigError: TlaError, @unchecked Sendable {}

final class TlaStoppedAttemptError: TlaError, @unchecked Sendable {
  init() { super.init("") }
}

final class TlaOutOfMemoryError: TlaError, @unchecked Sendable {
  init(_ message: String = "Java heap space") { super.init(message) }
}

func isVirtualMachineError(_ error: any Error) -> Bool {
  isStackOverflow(error) || error is TlaOutOfMemoryError
}

let stackOverflowMessage =
  "This was a Java StackOverflowError. It was probably the result\nof an incorrect recursive function definition that caused TLC to enter\nan infinite loop when trying to compute the function or its application\nto an element in its putative domain."

final class TlaStackOverflowError: TlaEvaluationError, @unchecked Sendable {
  init() { super.init(stackOverflowMessage) }
}

func createStackOverflowError() -> TlaStackOverflowError {
  setExitCode(TlaStackOverflowError(), ExitStatus.error)
}

func createUnexpectedError(_ message: String) -> TlaEvaluationError {
  setExitCode(TlaEvaluationError("\(unexpectedException)\(message)"), ExitStatus.error)
}

final class TlaSequenceLimitError: TlaError, @unchecked Sendable {
  init(_ length: Int, _ most: Int) {
    super.init("tla-swift can't hold a sequence of \(length) elements, which holds at most \(most)")
  }
}

final class TlaStoreLimitError: TlaError, @unchecked Sendable {
  init(_ limit: Int, _ states: Int) {
    super.init(
      "tla-swift can't check this program within \(limit) stored values: its search passed them at \(states) distinct states"
    )
  }
}

final class TlaDumpLimitError: TlaError, @unchecked Sendable {
  let states: Int
  init(_ limit: Int, _ states: Int) {
    self.states = states
    super.init(
      "tla-swift can't dump a state graph within \(limit) characters: its dump passed them at \(states) states"
    )
  }
}

final class TlaCounterProofError: TlaError, @unchecked Sendable {
  init() {
    super.init(
      "tla-swift found a fault with a counter unknown that no real state has. Please report this program at https://github.com/ralphbibera/tla-swift/issues"
    )
  }
}

final class TlaDumpSizeError: TlaError, @unchecked Sendable {
  init(_ limit: Int) { super.init("tla-swift can't write a dump longer than \(limit) bytes") }
}

class TlaUncodedError: TlaEvaluationError, @unchecked Sendable {}

final class TlaHeadedError: TlaEvaluationError, @unchecked Sendable {
  let messageCode: Int
  let headline: String
  let inner: TlaEvaluationError

  init(_ messageCode: Int, _ headline: String, _ inner: TlaEvaluationError) throws {
    self.messageCode = messageCode
    self.headline = headline
    self.inner = inner
    super.init("\(headline)\n\(try inner.message)", cause: inner)
  }
}

final class TlaBoundValueError: TlaEvaluationError, @unchecked Sendable {}

final class TlaIncompleteSuccessorError: TlaEvaluationError, @unchecked Sendable {
  let state: [Value?]
  let action: String?
  let variables: [String]

  init(_ message: String, _ state: [Value?], _ action: String?, _ variables: [String]) {
    self.state = state
    self.action = action
    self.variables = variables
    super.init(message)
  }
}

final class TlaUnassignedError: TlaEvaluationError, @unchecked Sendable {
  let variable: String

  init(_ message: String, _ variable: String) {
    self.variable = variable
    super.init(message)
  }
}

class TlaModuleError: TlaEvaluationError, @unchecked Sendable {
  final let exitCode: Int

  init(_ message: String, _ exitCode: Int = ExitStatus.error) {
    self.exitCode = exitCode
    super.init(message)
  }

  init(deferred describe: @escaping () throws -> String, _ exitCode: Int = ExitStatus.error) {
    self.exitCode = exitCode
    super.init(deferred: describe)
  }
}

final class TlaNullPointerError: TlaEvaluationError, @unchecked Sendable {}

final class TlaAssertionError: TlaModuleError, @unchecked Sendable {
  let isStringMessage: Bool

  init(_ message: String, _ isStringMessage: Bool) {
    self.isStringMessage = isStringMessage
    super.init(message, ExitStatus.assertViolation)
  }
}

final class TlaFeatureUnsupportedError: TlaEvaluationError, @unchecked Sendable {
  init(_ message: String) {
    super.init(message)
    setExitCode(self, ExitStatus.error)
  }
}

final class TlaEndOfInputError: TlaUncodedError, @unchecked Sendable {
  init() {
    super.init(
      "PickSuccessor reached the end of standard input without an answer whether to extend the behavior."
    )
  }
}

final class TlaCorruptTraceError: TlaUncodedError, @unchecked Sendable {}

final class TlaMissingCheckpointError: TlaEvaluationError, @unchecked Sendable {
  init(_ directory: String) {
    super.init("The directory \(directory) holds no checkpoint to recover from.")
    setExitCode(self, ExitStatus.error)
  }
}

final class TlaAliasFormatError: TlaEvaluationError, @unchecked Sendable {}

func isTraceStateFailure(_ error: any Error) -> Bool {
  error is TlaEvaluationError && !(error is TlaAliasFormatError)
}

func getTracePrintFailure(_ error: any Error) throws -> String {
  // Deviation from TLC: it reports an overflow while it prints a trace as "TLC threw an unexpected exception" with a Java stack trace.
  if isStackOverflow(error) { return stackOverflowMessage }
  guard let error = error as? TlaAliasFormatError else { throw error }
  return try error.message
}

final class TlaSetBoundError: TlaEvaluationError, @unchecked Sendable {}

final class TlaFileError: TlaEvaluationError, @unchecked Sendable {
  let path: String
  let code: String
  let reason: String

  init(_ path: String, _ code: String, _ reason: String) {
    self.path = path
    self.code = code
    self.reason = reason
    super.init("\(path) (\(reason))")
  }
}

let tooManyStatesMessage = "Too many possible next states for the last state in the trace."

final class TlaTooManyStatesError: TlaEvaluationError, @unchecked Sendable {
  init() { super.init(tooManyStatesMessage) }
}

final class TlaWarningAsError: TlaEvaluationError, @unchecked Sendable {
  let code: Int

  init(_ code: Int, _ message: String) {
    self.code = code
    super.init(message)
  }
}

final class TlaIllegalStateError: TlaEvaluationError, @unchecked Sendable {
  let state: [Value?]

  init(_ state: [Value?]) {
    self.state = state
    super.init("current state is not a legal state")
  }
}

class TlaUnsupportedError: TlaError, @unchecked Sendable {}

final class TlaInvariantError: TlaError, @unchecked Sendable {}

final class TlaJavaException: TlaUnsupportedError, @unchecked Sendable {
  let unwound: String

  init(_ message: String, _ unwound: String) {
    self.unwound = unwound
    super.init(message)
  }
}

func getErrorExitCode(_ error: TlaError) -> Int {
  getExitCode(error)
    ?? (error is TlaSyntaxError
      ? ExitStatus.specParseError
      : error is TlaConfigError
        ? ExitStatus.configParseError
        : error is TlaEvaluationError ? ExitStatus.specEvaluationFailure : ExitStatus.error)
}

final class TlaWithheldValueError: TlaError, @unchecked Sendable {
  let definition: String

  init(_ definition: String) {
    self.definition = definition
    super.init(
      "tla-swift didn't send the startup value of \(definition) to the workers, and a worker read it"
    )
  }
}

final class PcalError: TlaError, @unchecked Sendable {
  let node: PcalNode?

  init(_ message: String, _ node: PcalNode? = nil) {
    self.node = node
    super.init(message)
  }
}

final class PcalRuntimeError: TlaError, @unchecked Sendable {}

final class PcalBugError: TlaError, @unchecked Sendable {
  init(_ message: String) {
    super.init(
      "You have discovered a bug in pcal.trans.\nSend the following information and the\ninput file to the current maintainer(s).\n\n -- \(message)."
    )
  }
}

class TlaProofError: TlaError, @unchecked Sendable {
  final let failure: String?
  final let exception: String
  final let locus: Locus?

  init(
    _ message: String, failure: String? = nil, exception: String? = nil, locus: Locus? = nil
  ) {
    let kept = exception == nil ? failure ?? message : nil
    self.locus = locus
    self.failure = kept
    self.exception = exception ?? "Failure(\(toJsonText(kept ?? message)))"
    super.init(message)
  }
}

final class TlaMissingBackendError: TlaError, @unchecked Sendable {}

final class TlapmBugError: TlaProofError, @unchecked Sendable {
  init(_ exception: String = "Assert_failure") {
    super.init("Oops, this seems to be a bug in TLAPM.", exception: exception)
  }
}

class TlaProverError: TlaError, @unchecked Sendable {}

final class TlaMethodError: TlaProverError, @unchecked Sendable {
  let locus: Locus?

  init(_ message: String, _ locus: Locus?) {
    self.locus = locus
    super.init(message)
  }
}
