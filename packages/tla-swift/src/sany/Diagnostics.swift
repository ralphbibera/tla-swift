struct Diagnostic {
  let location: Location
  let message: String
  let isWarning: Bool
}

final class Diagnostics {
  private(set) var items: [Diagnostic] = []

  func error(_ message: String, at location: Location) {
    items.append(Diagnostic(location: location, message: message, isWarning: false))
  }

  func warning(_ message: String, at location: Location) {
    items.append(Diagnostic(location: location, message: message, isWarning: true))
  }

  var hasErrors: Bool { items.contains { !$0.isWarning } }
  var hasWarnings: Bool { items.contains { $0.isWarning } }
}

struct SanyFatalError: Error {
  let location: String?
  let message: String
}

struct SanyParseFailure: Error {
  let message: String
  let moduleName: String
}
