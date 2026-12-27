import Foundation

func formatSanyMessage(_ message: SanyMessage) -> String {
  "\(formatSanyLocation(message.location))\n\n\(message.text)"
}

func formatSanyErrors(_ messages: [SanyMessage]) -> String {
  let errors = messages.filter { !$0.isWarning }
  let warnings = messages.filter { $0.isWarning }
  var text = ""
  if !errors.isEmpty {
    text += "The TLA+ module has \(errors.count) semantic error(s); first error: \(errors[0].text)\n\n"
    text += "*** Errors: \(errors.count)\n\n"
  }
  for error in errors { text += "\(formatSanyMessage(error))\n\n\n" }
  if !warnings.isEmpty { text += "*** Warnings: \(warnings.count)\n\n" }
  for warning in warnings { text += "\(formatSanyMessage(warning))\n\n\n" }
  return text
}

@discardableResult
func reportSanyMessages(
  _ messages: [SanyMessage], _ reporter: Reporter, errorBlockRepeats: Int = 1
) -> Bool {
  guard !messages.isEmpty else { return false }
  let errors = messages.filter { !$0.isWarning }
  let warnings = messages.filter { $0.isWarning }
  if !warnings.isEmpty {
    reporter.line("*** Warnings: \(warnings.count)\n")
    for warning in warnings {
      reporter.line("\(formatSanyMessage(warning))\n\n\n")
    }
  }
  if !errors.isEmpty {
    reporter.line(
      "The TLA+ module has \(errors.count) semantic error(s); first error: \(errors[0].text)")
    for _ in 0..<max(1, errorBlockRepeats) {
      reporter.line("Semantic errors:\n\n*** Errors: \(errors.count)\n")
      for error in errors {
        reporter.line("\(formatSanyMessage(error))\n\n")
      }
    }
    reporter.report(Code.starting)
    reporter.error(Code.parsingFailed)
    return true
  }
  return false
}
