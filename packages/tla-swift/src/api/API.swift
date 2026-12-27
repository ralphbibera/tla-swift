import Foundation

/// A TLA+ module and TLC configuration ready to check or prove.
public struct CompiledSpec: Sendable {
  public let name: String
  public let source: String
  public let config: String
  public let fileName: String

  let isSwift: Bool
  let externalModules: [String: String]

  init(
    name: String, source: String, config: String, fileName: String, isSwift: Bool,
    externalModules: [String: String] = [:]
  ) {
    self.name = name
    self.source = source
    self.config = config
    self.fileName = fileName
    self.isSwift = isSwift
    self.externalModules = externalModules
  }
}

/// A parsed TLA+ module.
public struct TlaModule: Sendable {
  public let name: String
  public let extends: [String]
  public let constants: [String]
  public let variables: [String]
  public let definitions: [String]
  public let source: String

  init(
    name: String, extends: [String], constants: [String], variables: [String],
    definitions: [String], source: String
  ) {
    self.name = name
    self.extends = extends
    self.constants = constants
    self.variables = variables
    self.definitions = definitions
    self.source = source
  }
}

typealias TlaCoreModule = Module
typealias TlaCoreExpression = Expression

/// The public API of tla-swift.
public enum TLA {
  typealias Module = TlaCoreModule
  typealias Expression = TlaCoreExpression

  /// Compiles a TLA+ module with its configuration, or a Swift source file.
  public static func compile(
    source: String, fileName: String, config: String? = nil
  ) throws -> CompiledSpec {
    let url = URL(fileURLWithPath: fileName)
    let moduleName = url.deletingPathExtension().lastPathComponent
    if url.pathExtension.lowercased() == "swift" {
      do {
        let contract = try SwiftSourceCompiler.compile(
          source: source, moduleName: moduleName, sourceDirectory: url.deletingLastPathComponent())
        let translated = try contract.translate()
        if let config {
          _ = try Config.parse(config)
        }
        return CompiledSpec(
          name: contract.name, source: translated.module,
          config: config ?? translated.config, fileName: fileName, isSwift: true,
          externalModules: contract.externalModules)
      } catch let error as SwiftSourceError {
        throw TlaSyntaxError(
          error.message,
          location: Location(
            module: moduleName, beginLine: error.line, beginColumn: error.column,
            endLine: error.line, endColumn: error.column))
      } catch let error as ContractError {
        throw TlaError("\(error)")
      }
    }
    if url.pathExtension.lowercased() == "ts" || url.pathExtension.lowercased() == "js" {
      throw TlaUnsupportedError("tla-swift can't compile TypeScript or JavaScript sources yet")
    }
    let parsed = try parseModuleSyntax(source)
    if let config {
      do {
        _ = try Config.parse(config)
      } catch let error as ConfigError {
        throw tlaConfigError(error)
      }
    }
    return CompiledSpec(
      name: parsed.name, source: source, config: config ?? "", fileName: fileName, isSwift: false)
  }

  /// Parses a TLA+ module without checking it.
  public static func parseModule(_ source: String) throws -> TlaModule {
    let parsed = try parseModuleSyntax(source)
    return TlaModule(
      name: parsed.name, extends: parsed.extends, constants: parsed.constants.map(\.name),
      variables: parsed.variables.map(\.name), definitions: parsed.definitions.map(\.name),
      source: source)
  }

  /// Parses a TLC configuration without checking a module.
  public static func parseConfig(_ source: String) throws -> TlaConfig {
    try TlaConfig.parse(source)
  }

  /// Formats a value from a trace as TLA+ text.
  public static func formatValue(_ value: TlaValue) -> String {
    value.text
  }

  /// Checks the proofs of a compiled specification and returns the obligations as data.
  public static func prove(
    _ spec: CompiledSpec, options: ProveOptions = ProveOptions()
  ) async throws -> ProveResult {
    var options = options
    options.source = spec.source
    if options.loadModule == nil {
      options.loadModule = { name in spec.externalModules[name] }
    }
    do {
      return try await runProve(options)
    } catch let error as TlaError {
      throw error
    } catch {
      throw TlaError("\(error)")
    }
  }

  /// Model checks a compiled specification and returns the result as data.
  public static func check(_ spec: CompiledSpec, options: CheckOptions = CheckOptions()) -> CheckResult {
    var options = options
    let outcome = CheckOutcome()
    options.outcome = outcome
    let output = CheckOutputCollector()
    let reporter = Reporter { text in
      output.append(text)
      options.onPrint?(text)
    }
    let code = ModelChecker.run(
      module: spec.name, config: spec.config, options: options, reporter: reporter
    ) { name in
      if name == spec.name { return spec.source }
      return spec.externalModules[name]
    }
    if code != 0 && outcome.status == .success {
      outcome.status = statusForExitCode(Int(code))
    }
    if outcome.status == .error, outcome.failure == nil {
      let message = output.failureMessage ?? reporter.format(Code.general, [])
      outcome.failure = EvaluationFailure(
        code: Int(code), message: message, toolMessage: message, trace: outcome.trace,
        exitCode: Int32(code))
    }
    return outcome.makeResult()
  }
}

private final class CheckOutputCollector: @unchecked Sendable {
  private let lock = NSLock()
  private var lines: [String] = []

  func append(_ text: String) {
    lock.lock()
    defer { lock.unlock() }
    let newLines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    lines.append(contentsOf: newLines)
  }

  var failureMessage: String? {
    lock.lock()
    defer { lock.unlock() }
    for line in lines.reversed() {
      let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
      if trimmed.hasPrefix("Error: ") {
        let message = trimmed
          .dropFirst("Error: ".count)
          .trimmingCharacters(in: .whitespacesAndNewlines)
        if !message.isEmpty { return message }
      }
    }
    for line in lines.reversed() {
      let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
      if !trimmed.isEmpty { return trimmed }
    }
    return nil
  }
}

func parseModuleSyntax(_ source: String) throws -> SyntaxModule {
  do {
    return try parseModule(source)
  } catch let error as SyntaxParseError {
    throw TlaSyntaxError(
      error.message,
      location: Location(
        module: "", beginLine: error.line, beginColumn: error.column, endLine: error.line,
        endColumn: error.column))
  } catch let error as SanyParseFailure {
    throw TlaSyntaxError(error.message)
  } catch let error as SanyFatalError {
    throw TlaSyntaxError(error.message)
  }
}

private func tlaConfigError(_ error: ConfigError) -> TlaConfigError {
  let reporter = Reporter { _ in }
  let message = reporter.format(error.code, error.parameters)
  return TlaConfigError(message)
}

private func statusForExitCode(_ code: Int) -> CheckStatus {
  switch code {
  case Code.assumptionFalse: return .assumptionViolation
  case Code.invariantViolatedInitial, Code.invariantViolatedBehavior: return .invariantViolation
  case Code.propertyViolatedInitial, Code.actionPropertyViolatedBehavior: return .propertyViolation
  case Code.temporalPropertyViolated: return .livenessViolation
  case Code.postconditionFalse: return .postconditionViolation
  case Code.deadlockReached: return .deadlock
  case 0: return .success
  default: return .error
  }
}


private func runProve(_ options: ProveOptions) async throws -> ProveResult {
  try await prove(options)
}
