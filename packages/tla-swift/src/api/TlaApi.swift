import Foundation

public struct TlaModule: Sendable {
  public let name: String
  public let extends: [String]
  public let constants: [String]
  public let variables: [String]
  public let definitions: [String]
  public let source: String
}

public struct TlaConfig: Sendable, Equatable {
  public var initial: String?
  public var next: String?
  public var specification: String?
  public var view: String?
  public var invariants: [String]
  public var properties: [String]
  public var constraints: [String]
  public var actionConstraints: [String]
  public var constants: [String: TlaValue]
  public var checksDeadlock: Bool
}

public struct TlaValue: Sendable, Equatable, CustomStringConvertible {
  public let text: String

  public init(text: String) {
    self.text = text
  }

  public var description: String { text }
}

public enum TLA {
  public struct CompiledSpec: Sendable {
    public let name: String
    public let source: String
    public let config: String
    public let fileName: String

    let isSwift: Bool
    let externalModules: [String: String]
    let classLimitNames: [String]
    let swiftSource: String?

    init(
      name: String,
      source: String,
      config: String,
      fileName: String,
      isSwift: Bool,
      externalModules: [String: String] = [:],
      classLimitNames: [String] = [],
      swiftSource: String? = nil
    ) {
      self.name = name
      self.source = source
      self.config = config
      self.fileName = fileName
      self.isSwift = isSwift
      self.externalModules = externalModules
      self.classLimitNames = classLimitNames
      self.swiftSource = swiftSource
    }
  }

  public enum ApiError: Error, Equatable, CustomStringConvertible, LocalizedError {
    case syntax(String, line: Int? = nil, column: Int? = nil)
    case config(String)
    case unsupported(String)
    case general(String)

    public var description: String {
      switch self {
      case .syntax(let message, _, _),
        .config(let message),
        .unsupported(let message),
        .general(let message):
        return message
      }
    }

    public var errorDescription: String? { description }
  }

  public enum CheckStatus: String, Sendable, Equatable {
    case success
    case assumptionViolation = "assumption-violation"
    case invariantViolation = "invariant-violation"
    case propertyViolation = "property-violation"
    case livenessViolation = "liveness-violation"
    case postconditionViolation = "postcondition-violation"
    case periodicViolation = "periodic-violation"
    case deadlock
    case error
  }

  public struct TraceStep: Sendable, Equatable {
    public let action: String?
    public let label: String?
    public let state: [String: TlaValue]
  }

  public struct Violation: Sendable, Equatable {
    public let name: String
    public let trace: [TraceStep]
    public let loopStart: Int?
    public let message: String?
  }

  public struct EvaluationFailure: Sendable, Equatable {
    public let code: Int
    public let message: String
    public let toolMessage: String
    public let trace: [TraceStep]
    public let exitCode: Int
  }

  public struct InitialStates: Sendable, Equatable {
    public let generated: Int
    public let distinct: Int
  }

  public struct CheckProgress: Sendable, Equatable {
    public enum Kind: String, Sendable {
      case progress
      case violation
      case success
    }

    public let kind: Kind
    public let generatedStates: Int
    public let distinctStates: Int
    public let queuedStates: Int
    public let depth: Int
    public let violation: Violation?
  }

  public struct CheckOptions: Sendable {
    public enum LivenessCheck: String, Sendable {
      case `default`
      case final
      case off
    }

    public var seed: Int64?
    public var workers: Int?
    public var livenessCheck: LivenessCheck?
    public var fingerprintPolynomial: Int?
    public var isLazyValueExpanded: Bool?
    public var isViewPrinted: Bool?
    public var isDiffTrace: Bool?
    public var maxSetSize: Int?
    public var isTool: Bool?
    public var isContinued: Bool?
    public var coverage: Double?
    public var onPrint: (@Sendable (String) -> Void)?
    public var onProgress: (@Sendable (CheckProgress) -> Void)?

    public init() {}
  }

  public struct CheckResult: Sendable, Equatable {
    public let status: CheckStatus
    public let violation: Violation?
    public let failure: EvaluationFailure?
    public let generatedStates: Int
    public let distinctStates: Int
    public let queuedStates: Int
    public let depth: Int
    public let initialStates: InitialStates?
  }

  public enum ProofStatus: String, Sendable, Equatable {
    case proved
    case trivial
    case failed
    case unsupported
  }

  public struct ProofObligation: Sendable, Equatable {
    public let id: Int
    public let location: String
    public let text: String
    public let status: ProofStatus
    public let prover: String?
    public let reason: String?
  }

  public struct ProveResult: Sendable, Equatable {
    public let obligations: [ProofObligation]
    public let missingProofCount: Int
    public let omittedProofCount: Int
  }

  public struct ProveOptions: Sendable {
    public var workers: Int?
    public var cacheDirectory: String?
    public var isCacheDisabled: Bool
    public var onObligation: (@Sendable (ProofObligation) -> Void)?

    public init(
      workers: Int? = nil,
      cacheDirectory: String? = nil,
      isCacheDisabled: Bool = false,
      onObligation: (@Sendable (ProofObligation) -> Void)? = nil
    ) {
      self.workers = workers
      self.cacheDirectory = cacheDirectory
      self.isCacheDisabled = isCacheDisabled
      self.onObligation = onObligation
    }
  }

  public static func compile(
    source: String, fileName: String, config: String? = nil
  ) throws -> CompiledSpec {
    let url = URL(fileURLWithPath: fileName)
    let ext = url.pathExtension.lowercased()
    let stem = url.deletingPathExtension().lastPathComponent
    let moduleName = stem.hasSuffix(".tla") ? String(stem.dropLast(4)) : stem
    if ext == "swift" {
      do {
        let contract = try SwiftSourceCompiler.compile(
          source: source, moduleName: moduleName, sourceDirectory: url.deletingLastPathComponent())
        let translated = try contract.translate()
        if let config {
          _ = try parseConfig(config)
        }
        return CompiledSpec(
          name: contract.name,
          source: translated.module,
          config: config ?? translated.config,
          fileName: fileName,
          isSwift: true,
          externalModules: contract.externalModules,
          classLimitNames: contract.classLimitNames,
          swiftSource: source
        )
      } catch let error as SwiftSourceError {
        throw ApiError.syntax(error.message, line: error.line, column: error.column)
      } catch let error as ContractError {
        throw ApiError.general(describeContractError(error))
      } catch let error as ApiError {
        throw error
      } catch {
        throw ApiError.general(describeEngineError(error))
      }
    }
    if isProgramPath(fileName) {
      throw ApiError.unsupported("tla-swift can't compile TypeScript or JavaScript sources yet")
    }
    let parsed = try parseModule(source)
    if let config {
      _ = try parseConfig(config)
    }
    return CompiledSpec(
      name: parsed.name,
      source: source,
      config: config ?? "",
      fileName: fileName,
      isSwift: false
    )
  }

  public static func parseModule(_ source: String) throws -> TlaModule {
    do {
      let parsed = try engineParseModule(source)
      return TlaModule(
        name: parsed.name,
        extends: parsed.extends,
        constants: parsed.constants.map(\.name),
        variables: parsed.variables.map(\.name),
        definitions: parsed.definitions.map(\.name),
        source: source
      )
    } catch let error as TlaSyntaxError {
      let message = describeEngineError(error)
      throw ApiError.syntax(message, line: error.failure?.line, column: error.failure?.column)
    } catch {
      throw ApiError.general(describeEngineError(error))
    }
  }

  public static func parseConfig(_ source: String) throws -> TlaConfig {
    do {
      let parsed = try engineParseConfig(source)
      var constants: [String: TlaValue] = [:]
      for constant in parsed.constants where constant.args?.isEmpty ?? true {
        constants[constant.name] = TlaValue(text: formatConfigValue(constant.value))
      }
      return TlaConfig(
        initial: parsed.`init`,
        next: parsed.next,
        specification: parsed.specification,
        view: parsed.view,
        invariants: parsed.invariants,
        properties: parsed.properties,
        constraints: parsed.constraints,
        actionConstraints: parsed.actionConstraints,
        constants: constants,
        checksDeadlock: parsed.checkDeadlock
      )
    } catch let error as TlaConfigError {
      throw ApiError.config(describeEngineError(error))
    } catch {
      throw ApiError.general(describeEngineError(error))
    }
  }

  public static func formatValue(_ value: TlaValue) -> String {
    value.text
  }

  // Single-threaded engine checks share process-global registries when isEngineMultiThreaded() is false.
  private static let apiCheckLock = NSLock()

  public static func check(
    _ spec: CompiledSpec, options: CheckOptions = CheckOptions()
  ) -> CheckResult {
    var engineOptions = engineMakeCheckOptions(spec, options)
    let onProgress = options.onProgress
    if let onProgress {
      engineOptions.onProgress = { progress in
        if let converted = convertProgress(progress) {
          onProgress(converted)
        }
      }
    }
    let clock = Clock { floor(Date().timeIntervalSince1970 * 1000) }
    do {
      let converted: CheckResult
      apiCheckLock.lock()
      do {
        defer {
          _ = resetStringOrder()
          apiCheckLock.unlock()
        }
        let result = try engineCheck(
          engineOptions, clock: clock, isSwift: spec.isSwift,
          classLimitNames: spec.classLimitNames)
        converted = convertResult(result)
      }
      if let onProgress, options.isContinued != true, let violation = converted.violation {
        onProgress(
          CheckProgress(
            kind: .violation,
            generatedStates: converted.generatedStates,
            distinctStates: converted.distinctStates,
            queuedStates: converted.queuedStates,
            depth: converted.depth,
            violation: violation
          )
        )
      }
      return converted
    } catch let error as TlaError {
      let message = describeEngineError(error)
      let exitCode = getErrorExitCode(error)
      return CheckResult(
        status: .error,
        violation: nil,
        failure: EvaluationFailure(
          code: exitCode,
          message: message,
          toolMessage: message,
          trace: [],
          exitCode: exitCode
        ),
        generatedStates: 0,
        distinctStates: 0,
        queuedStates: 0,
        depth: 0,
        initialStates: nil
      )
    } catch {
      let message = String(describing: error)
      return CheckResult(
        status: .error,
        violation: nil,
        failure: EvaluationFailure(
          code: ExitStatus.error,
          message: message,
          toolMessage: message,
          trace: [],
          exitCode: ExitStatus.error
        ),
        generatedStates: 0,
        distinctStates: 0,
        queuedStates: 0,
        depth: 0,
        initialStates: nil
      )
    }
  }

  public static func prove(
    _ spec: CompiledSpec, options: ProveOptions = ProveOptions()
  ) async throws -> ProveResult {
    let sourceOverride: String?
    if let swiftSource = spec.swiftSource {
      do {
        sourceOverride = try SwiftProofModule.module(source: swiftSource, moduleName: spec.name)
      } catch let error as SwiftSourceError {
        throw ApiError.syntax(error.message, line: error.line, column: error.column)
      }
    } else {
      sourceOverride = nil
    }
    var engineOptions = engineMakeProveOptions(spec, options, sourceOverride: sourceOverride)
    if let onObligation = options.onObligation {
      engineOptions.onObligation = { obligation in
        onObligation(convertObligation(obligation))
      }
    }
    do {
      let result = try await engineProve(engineOptions)
      return ProveResult(
        obligations: result.obligations.map(convertObligation),
        missingProofCount: result.missingProofCount,
        omittedProofCount: result.omittedProofCount
      )
    } catch let error as TlaError {
      throw ApiError.general(describeEngineError(error))
    } catch {
      throw ApiError.general(String(describing: error))
    }
  }
}

private func engineParseModule(_ source: String) throws -> Module {
  try parseModule(source)
}

private func engineParseConfig(_ source: String) throws -> ModelConfig {
  try parseConfig(source)
}

private func engineFormatValue(_ value: Value) -> String {
  do {
    return try formatValue(value)
  } catch {
    return describeEngineError(error)
  }
}

private func engineCheck(
  _ options: CheckOptions, clock: Clock, isSwift: Bool, classLimitNames: [String]
) throws -> CheckResult {
  var checkOptions = options
  if isSwift { checkOptions.isSwiftModel = true }
  var result = try checkSequentially(checkOptions, clock.now(), clock)
  Contract.applyClassLimit(&result, classLimitNames: classLimitNames)
  return result
}

private func engineProve(_ options: ProveOptions) async throws -> ProveResult {
  try await prove(options)
}

private func engineMakeCheckOptions(
  _ spec: TLA.CompiledSpec, _ options: TLA.CheckOptions
) -> CheckOptions {
  var engineOptions = CheckOptions(source: .text(spec.source), config: .text(spec.config))
  let name = spec.name
  let source = spec.source
  let externalModules = spec.externalModules
  engineOptions.loadModule = { $0 == name ? source : externalModules[$0] }
  engineOptions.seed = options.seed
  engineOptions.workers = options.workers
  engineOptions.livenessCheck = options.livenessCheck.flatMap {
    CheckOptions.LivenessCheck(rawValue: $0.rawValue)
  }
  engineOptions.fingerprintPolynomial = options.fingerprintPolynomial
  engineOptions.isLazyValueExpanded = options.isLazyValueExpanded
  engineOptions.isViewPrinted = options.isViewPrinted
  engineOptions.isDiffTrace = options.isDiffTrace
  engineOptions.maxSetSize = options.maxSetSize
  engineOptions.isTool = options.isTool
  engineOptions.isContinued = options.isContinued
  engineOptions.coverage = options.coverage
  engineOptions.onPrint = options.onPrint
  return engineOptions
}

private func engineMakeProveOptions(
  _ spec: TLA.CompiledSpec, _ options: TLA.ProveOptions, sourceOverride: String? = nil
) -> ProveOptions {
  var engineOptions = ProveOptions(source: sourceOverride ?? spec.source)
  let externalModules = spec.externalModules
  engineOptions.loadModule = { externalModules[$0] }
  engineOptions.workers = options.workers
  if options.isCacheDisabled {
    engineOptions.cache = .disabled
  } else if let directory = options.cacheDirectory {
    engineOptions.cache = .directory(directory)
  }
  return engineOptions
}

private func describeEngineError(_ error: any Error) -> String {
  guard let tlaError = error as? TlaError else { return String(describing: error) }
  do {
    return try tlaError.message
  } catch {
    return String(describing: error)
  }
}

private func formatConfigValue(_ value: ConfigValue) -> String {
  switch value {
  case .number(let number):
    return String(number)
  case .string(let text):
    return formatString(TlaString.get(text))
  case .boolean(let flag):
    return flag ? "TRUE" : "FALSE"
  case .modelValue(let name):
    return name
  case .set(let elements):
    return "{" + elements.map(formatConfigValue).joined(separator: ", ") + "}"
  }
}

private func convertStatus(_ status: CheckStatus) -> TLA.CheckStatus {
  switch status {
  case .success: return .success
  case .assumptionViolation: return .assumptionViolation
  case .invariantViolation: return .invariantViolation
  case .propertyViolation: return .propertyViolation
  case .livenessViolation: return .livenessViolation
  case .postconditionViolation: return .postconditionViolation
  case .periodicViolation: return .periodicViolation
  case .deadlock: return .deadlock
  case .error: return .error
  }
}

private func convertStateRecord(_ record: StateRecord) -> [String: TlaValue] {
  var result: [String: TlaValue] = [:]
  let count = min(record.names.count, record.values.count)
  result.reserveCapacity(count)
  for index in 0..<count {
    result[record.names[index].text] = TlaValue(text: engineFormatValue(record.values[index]))
  }
  return result
}

private func convertTrace(_ steps: [TraceStep]) -> [TLA.TraceStep] {
  steps.map { step in
    TLA.TraceStep(
      action: step.action,
      label: step.label,
      state: convertStateRecord(step.state)
    )
  }
}

private func convertViolation(_ violation: Violation) -> TLA.Violation {
  TLA.Violation(
    name: violation.name,
    trace: convertTrace(violation.trace),
    loopStart: violation.loopStart,
    message: violation.message
  )
}

private func convertFailure(_ failure: EvaluationFailure) -> TLA.EvaluationFailure {
  TLA.EvaluationFailure(
    code: failure.code,
    message: failure.message,
    toolMessage: failure.toolMessage,
    trace: convertTrace(failure.trace),
    exitCode: failure.exitCode
  )
}

private func convertResult(_ result: CheckResult) -> TLA.CheckResult {
  TLA.CheckResult(
    status: convertStatus(result.status),
    violation: result.violation.map(convertViolation),
    failure: result.failure.map(convertFailure),
    generatedStates: result.generatedStates,
    distinctStates: result.distinctStates,
    queuedStates: result.queuedStates,
    depth: result.depth,
    initialStates: result.initialStates.map {
      TLA.InitialStates(generated: $0.generated, distinct: $0.distinct)
    }
  )
}

private func convertProgress(_ progress: CheckProgress) -> TLA.CheckProgress? {
  switch progress {
  case .progress(let stats):
    return TLA.CheckProgress(
      kind: .progress,
      generatedStates: stats.generatedStates,
      distinctStates: stats.distinctStates,
      queuedStates: stats.queuedStates,
      depth: stats.depth,
      violation: nil
    )
  case .violation(let violationProgress):
    return TLA.CheckProgress(
      kind: .violation,
      generatedStates: 0,
      distinctStates: 0,
      queuedStates: 0,
      depth: 0,
      violation: convertViolation(violationProgress.violation)
    )
  default:
    return nil
  }
}

private func convertObligation(_ obligation: ProofObligation) -> TLA.ProofObligation {
  let status: TLA.ProofStatus
  switch obligation.status {
  case .proved: status = .proved
  case .trivial: status = .trivial
  case .failed: status = .failed
  case .unsupported: status = .unsupported
  }
  return TLA.ProofObligation(
    id: obligation.id,
    location: obligation.location,
    text: obligation.text,
    status: status,
    prover: obligation.prover,
    reason: obligation.reason
  )
}
