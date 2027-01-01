/// tla-ts src/tlc/messages.ts, the functions
import Foundation

enum MessageLevel: Int {
  case none = 0
  case error = 1
  case tlcBug = 2
  case warning = 3
  case state = 4
}

private let levelPrefixes: [MessageLevel: String] = [
  .none: "",
  .error: "Error: ",
  .tlcBug: "TLC Bug: ",
  .warning: "Warning: ",
  .state: "State ",
]

struct MessagePrinterOptions {
  let isTool: Bool
  var isWarningEnabled: Bool?
  var isDiffTrace: Bool?
  var version: TlcVersion?
  var suppressedCodes: [Int]?
  var errorCodes: [Int]?
  var onOutput: ((String) -> Void)?
}

final class MessagePrinter {
  let isTool: Bool
  let isDiffTrace: Bool
  let version: TlcVersion
  /// Whether the model is of Swift code, whose names then print as written.
  var isProgram = false
  private let options: MessagePrinterOptions
  private var warnings: Set<String> = []

  init(_ options: MessagePrinterOptions) {
    self.options = options
    isTool = options.isTool
    isDiffTrace = options.isDiffTrace ?? false
    version = options.version ?? .master
  }

  func printOutput(_ text: String) {
    (options.onOutput ?? logStdout)(isProgram ? silWritten(text) : text)
  }

  func print(_ code: Int, _ level: MessageLevel, _ text: String) throws {
    let isWarning = level == .warning
    if isWarning && options.errorCodes?.contains(code) == true {
      throw TlaWarningAsError(code, text)
    }
    if isWarning && options.isWarningEnabled == false { return }
    if level != .error && options.suppressedCodes?.contains(code) == true { return }
    let hint =
      isWarning && !options.isTool && warnings.count == 0
      ? "\n(Use the -nowarning option to disable this warning.)"
      : ""
    let message = formatMessage(
      options.isTool, code, level, "\(isProgram ? silWritten(text) : text)\(hint)")
    if isWarning && warnings.contains(message) { return }
    if isWarning { warnings.insert(message) }
    logStdout(message)
  }
}

struct CodedMessage {
  let code: Int
  let isEvalException: Bool
}

private struct CodedMessagePattern {
  /// The template's text between its %n% places.
  let parts: [[UInt8]]
  let message: CodedMessage

  func matches(_ text: [UInt8]) -> Bool {
    guard parts.count > 1 else { return text == parts[0] }
    let first = parts[0]
    let last = parts[parts.count - 1]
    guard text.count >= first.count + last.count, text.starts(with: first),
      text.suffix(last.count).elementsEqual(last)
    else { return false }
    let end = text.count - last.count
    var position = first.count
    for part in parts[1..<(parts.count - 1)] {
      while position + part.count <= end,
        !text[position..<(position + part.count)].elementsEqual(part)
      { position += 1 }
      if position + part.count > end { return false }
      position += part.count
    }
    return true
  }
}

private let codedMessagePatterns: [CodedMessagePattern] = {
  let placePattern = #/%[0-9]+%/#

  return codedMessages.map { codedMessage in
    CodedMessagePattern(
      parts: codedMessage.template.split(separator: placePattern, omittingEmptySubsequences: false)
        .map { Array($0.utf8) },
      message: CodedMessage(
        code: codedMessage.code, isEvalException: codedMessage.isEvalException))
  }
}()

private let javaExceptionPrefixes = [
  "tlc2.tool.EvalException: ", "util.Assert$TLCRuntimeException: ",
  "util.Assert$TLCDetailedRuntimeException: ",
]

func formatMessage(_ isTool: Bool, _ code: Int, _ level: MessageLevel, _ text: String) -> String {
  isTool
    ? "@!@!@STARTMSG \(code):\(level.rawValue) @!@!@\n\(text)\n@!@!@ENDMSG \(code) @!@!@"
    : "\(levelPrefixes[level] ?? "")\(text)"
}

func formatPrompt(_ isTool: Bool, _ text: String, _ code: Int?) -> String {
  code == nil ? text : formatMessage(isTool, code!, MessageLevel.none, text)
}

func createMessagePrinter(_ options: MessagePrinterOptions) -> MessagePrinter {
  MessagePrinter(options)
}

func getCodedMessage(_ text: String) -> CodedMessage? {
  let uncodedMessagePattern =
    #/^Overflow when computing the number of elements in( |:\n\[(?![A-Za-z0-9_]+: ))|\nis an element of a set of [0-9]+-tuples\.\z|^In computing ENABLED, TLC encountered a temporal formula \(a (~> b|-\+-> formula)\)\./#

  if text.firstMatch(of: uncodedMessagePattern) != nil { return nil }
  let bytes = Array(text.utf8)
  return codedMessagePatterns.first { $0.matches(bytes) }?.message
}

func isEvalException(_ error: TlaEvaluationError) throws -> Bool {
  try error is TlaModuleError || getCodedMessage(error.message)?.isEvalException == true
}

private let innerMessagePrefixes: [Int: String] = [
  1000: "\n: ",
  2105: "failed.\n",
  2154: "but it produced the following error:\n",
  2171: "Parsing or semantic analysis failed.",
  2213: ":\n",
  2281: " - specifically: ",
  2405: "failed.\n",
]

func formatInnerMessage(_ code: Int, _ text: String, _ isTool: Bool) -> String {
  guard isTool, let prefix = innerMessagePrefixes[code],
    let range = text.range(of: prefix, options: .literal)
  else { return text }
  return
    "\(text[..<range.upperBound])\(formatNestedMessage(String(text[range.upperBound...]), isTool))"
}

func formatNestedMessage(_ text: String, _ isTool: Bool) -> String {
  let prefix = javaExceptionPrefixes.first { text.hasPrefix($0) } ?? ""
  let inner = String(text.dropFirst(prefix.count))
  let code = isTool ? getCodedMessage(inner)?.code : nil
  return code == nil
    ? text
    : "\(prefix)@!@!@STARTMSG \(code!):\(MessageLevel.none.rawValue) @!@!@\n\(formatInnerMessage(code!, inner, isTool))\n@!@!@ENDMSG \(code!) @!@!@"
}

func zeroPad(_ value: Int, _ length: Int = 2) -> String {
  let text = String(value)
  return String(repeating: "0", count: max(0, length - text.count)) + text
}

func formatTlcDuration(_ milliseconds: Int) -> String {
  let seconds = (milliseconds / 1000) % 60
  let minutes = (milliseconds / 60_000) % 60
  let hours = milliseconds / 3_600_000
  if milliseconds > 86_400_000 { return "\(hours / 24)d \(zeroPad(hours % 24))h" }
  if milliseconds > 3_600_000 { return "\(zeroPad(hours % 24))h \(zeroPad(minutes))min" }
  return milliseconds > 60_000
    ? "\(zeroPad(minutes))min \(zeroPad(seconds))s"
    : "\(zeroPad(seconds))s"
}

func formatTlcDate(_ date: Date) -> String {
  let parts = Calendar(identifier: .gregorian).dateComponents(
    [.year, .month, .day, .hour, .minute, .second], from: date)
  return
    "\(parts.year ?? 0)-\(zeroPad(parts.month ?? 0))-\(zeroPad(parts.day ?? 0)) \(zeroPad(parts.hour ?? 0)):\(zeroPad(parts.minute ?? 0)):\(zeroPad(parts.second ?? 0))"
}

func withHeadline(_ error: any Error, _ code: Int, _ headline: String) throws -> any Error {
  guard let evaluationError = error as? TlaEvaluationError else { return error }
  return setExitCode(
    try TlaHeadedError(code, headline, evaluationError), getErrorExitCode(evaluationError))
}

private func messagesGetUnexpectedPrefix(_ error: TlaEvaluationError) -> String {
  error is TlaSetBoundError ? wrongInvocationException : unexpectedException
}

private let unexpectedHeadline = String(unexpectedException.prefix { $0 != "\n" })

private let wrappedEvalException = "\(unexpectedException)tlc2.tool.EvalException: "
private let wrappedRuntimeException = "\(unexpectedException)util.Assert$TLCRuntimeException: "

func getWrappedException(_ error: TlaEvaluationError) throws -> String {
  try isEvalException(error) ? wrappedEvalException : wrappedRuntimeException
}

func withUnexpectedException<Result>(_ compute: () throws -> Result) throws -> Result {
  do {
    return try compute()
  } catch {
    guard let error = error as? TlaEvaluationError else { throw error }
    if try isEvalException(error) {
      throw TlaEvaluationError("\(unexpectedEvalException)\(try error.message)")
    }
    if getCodedMessage(try error.message) != nil { throw error }
    throw TlaEvaluationError("\(messagesGetUnexpectedPrefix(error))\(try error.message)")
  }
}

func withProcessException<Result>(_ compute: () throws -> Result) throws -> Result {
  do {
    return try withUnexpectedException(compute)
  } catch {
    var coded: CodedMessage?
    if let evaluationError = error as? TlaEvaluationError {
      coded = getCodedMessage(try evaluationError.message)
    }
    throw setExitCode(error, coded.map { getMessageExitStatus($0.code) } ?? ExitStatus.error)
  }
}

private let unexpectedExceptionPrefixes = [
  wrappedEvalException,
  wrappedRuntimeException,
  unexpectedException,
  unexpectedEvalException,
]

func formatErrorMessage(_ error: TlaEvaluationError) throws -> String {
  if let headed = error as? TlaHeadedError {
    return "\(headed.headline)\n\(try formatErrorMessage(headed.inner))"
  }
  let message = try error.message
  if error is TlaUncodedError { return message }
  let prefix = unexpectedExceptionPrefixes.first { message.hasPrefix($0) } ?? ""
  return "\(prefix)\(formatNestedMessage(String(message.dropFirst(prefix.count)), true))"
}

struct FailureMessage {
  let code: Int
  let message: String
  let toolMessage: String
}

func getFailureMessage(_ error: TlaEvaluationError, _ isNextState: Bool) throws -> FailureMessage {
  let message = try error.message
  if let headed = error as? TlaHeadedError {
    return FailureMessage(
      code: headed.messageCode, message: message, toolMessage: try formatErrorMessage(error))
  }
  if error is TlaStackOverflowError {
    return FailureMessage(
      code: isNextState ? MessageCode.stackOverflow : MessageCode.general, message: message,
      toolMessage: message)
  }
  if isNextState && error.cause is TlaOutOfMemoryError {
    return FailureMessage(
      code: MessageCode.outOfMemory, message: outOfMemoryMessage, toolMessage: outOfMemoryMessage)
  }
  if try isNextState && isEvalException(error) {
    return FailureMessage(
      code: getCodedMessage(message)?.code ?? MessageCode.general, message: message,
      toolMessage: message)
  }
  let isUnexpected =
    isNextState && !message.hasPrefix(unexpectedHeadline) && !(error is TlaUncodedError)
  let prefix = isUnexpected ? messagesGetUnexpectedPrefix(error) : ""
  return FailureMessage(
    code: MessageCode.general, message: "\(prefix)\(message)",
    toolMessage: "\(prefix)\(try formatErrorMessage(error))")
}
