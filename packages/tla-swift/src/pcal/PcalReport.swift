import Foundation

final class PcalModuleValidator {
  private let reporter: Reporter
  private let rootName: String
  private let version: String?
  private let session: PcalSession
  private var warnings: [(module: String, text: String)] = []
  private var errors: [(module: String, text: String)] = []

  init(reporter: Reporter, rootName: String, version: String? = nil) {
    self.reporter = reporter
    self.rootName = rootName
    self.version = version
    session = createPcalSession { reporter.line($0) }
  }

  func validate(moduleName: String, source: String) {
    let normalized = source.replacingOccurrences(of: "\r\n", with: "\n")
      .replacingOccurrences(of: "\r", with: "\n")
    let lines = normalized.components(separatedBy: "\n")
    let results: Set<PcalValidationResult>
    do {
      results = try validatePcalModule(session, lines, version)
    } catch {
      return
    }
    let isTlaChanged = results.contains(.tlaDivergenceExists)
    let isPcalChanged = results.contains(.pcalDivergenceExists)
    let oneChange =
      isTlaChanged == isPcalChanged
      ? nil
      : "The \(isTlaChanged ? "TLA+ translation" : "PlusCal algorithm") in module \(moduleName) has changed since its last translation."
    let text: String?
    if isTlaChanged && isPcalChanged {
      text = "Both the PlusCal algorithm and its TLA+ translation in module \(moduleName) have changed since the last translation."
    } else if let oneChange {
      text = oneChange
    } else if results.contains(.errorEncountered) {
      text = "An unexpected problem was encountered attempting to validate the specification for \(moduleName)"
    } else {
      text = nil
    }
    let isWarning = !results.contains(.errorEncountered) || isTlaChanged || isPcalChanged
    if let text, !warnings.contains(where: { $0.text == text }) {
      if isWarning {
        warnings.append((moduleName, text))
      } else {
        errors.append((moduleName, text))
      }
    }
  }

  func report() {
    if !warnings.isEmpty {
      reporter.line("Warnings (\(warnings.count)) during syntax parsing of \(rootName):")
      reporter.line("")
      for warning in warnings {
        reporter.line("In module \(warning.module)")
        reporter.line("")
        reporter.line(warning.text)
        reporter.line("")
        reporter.line("")
      }
    }
    if !errors.isEmpty {
      reporter.line("*** Errors: \(errors.count)")
      reporter.line("")
      for error in errors {
        reporter.line("In module \(error.module)")
        reporter.line("")
        reporter.line(error.text)
        reporter.line("")
        reporter.line("")
      }
    }
  }
}
