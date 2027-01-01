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

    /// The Swift code to compile again for a proof.
    enum Swift: Sendable {
      case text(String)
      case files([String])
    }
    let swift: Swift?
    var isSwift: Bool { swift != nil }
    let externalModules: [String: String]
    let model: SilModel?
    /// Whether the caller wrote the configuration, which the search then keeps.
    let hasOwnConfig: Bool
    /// The same program for the rules about each other state.
    var others: [CompiledSpec] = []

    init(
      name: String,
      source: String,
      config: String,
      fileName: String,
      swift: Swift?,
      externalModules: [String: String] = [:],
      model: SilModel? = nil,
      hasOwnConfig: Bool = false
    ) {
      self.name = name
      self.source = source
      self.config = config
      self.fileName = fileName
      self.swift = swift
      self.externalModules = externalModules
      self.model = model
      self.hasOwnConfig = hasOwnConfig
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
    case traceMismatch = "trace-mismatch"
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

    public var trace: String?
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

  public struct TraceMismatch: Sendable, Equatable {
    public enum Reason: String, Sendable {
      case initialState = "initial-state"
      case transition, action
    }
    public let step: Int
    public let reason: Reason
    public let state: [String: String]
    public let action: String?
    public let message: String
    public let trace: [TraceStep]
  }

  public struct CheckResult: Sendable, Equatable {
    public let mismatch: TraceMismatch?
    public let status: CheckStatus
    public let violation: Violation?
    public let failure: EvaluationFailure?
    public let generatedStates: Int
    public let distinctStates: Int
    public let queuedStates: Int
    public let depth: Int
    public let initialStates: InitialStates?
    /// What a check of Swift code leaves out and takes for granted. Empty for a TLA+ module.
    // Deviation from tla-ts: compile() computes these lines, and its API drops them.
    public internal(set) var notes: [String] = []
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
    /// What a proof of Swift code leaves out and assumes. Empty for a TLA+ module.
    public let notes: [String]
  }

  /// A program that decides obligations.
  public enum Backend: String, Sendable, CaseIterable {
    case smt, z3, cvc5, verit, yices, zenon, isabelle, ls4, spass, tptp, zipper
  }

  /// What a proof step that names no backend runs.
  public enum Backends: Sendable {
    /// These backends in order, with a limit in seconds for the ones that have an entry.
    case list([Backend], timeLimits: [Backend: Double] = [:])
    /// The installed tlapm, on the whole module.
    case tlapm
  }

  public struct ProveOptions: Sendable {
    public var backends: Backends?
    public var workers: Int?
    public var cacheDirectory: String?
    public var isCacheDisabled: Bool
    public var onObligation: (@Sendable (ProofObligation) -> Void)?

    public init(
      backends: Backends? = nil,
      workers: Int? = nil,
      cacheDirectory: String? = nil,
      isCacheDisabled: Bool = false,
      onObligation: (@Sendable (ProofObligation) -> Void)? = nil
    ) {
      self.backends = backends
      self.workers = workers
      self.cacheDirectory = cacheDirectory
      self.isCacheDisabled = isCacheDisabled
      self.onObligation = onObligation
    }
  }

  public static func compile(
    source: String, fileName: String, config: String? = nil, modules: [String: String] = [:]
  ) throws -> CompiledSpec {
    let url = URL(fileURLWithPath: fileName)
    let ext = url.pathExtension.lowercased()
    if ext == "swift" {
      guard modules.isEmpty else {
        throw ApiError.unsupported("modules apply to a TLA+ source, not to a Swift file")
      }
      do {
        let models = try withSwiftFile(source, url) { file in
          try withLargeStack {
            try compileSilGroups(
              [file.path], calls: nil, sourceDirectory: url.deletingLastPathComponent())
          }
        }
        guard let config else { return makeSpec(models, fileName: fileName, swift: .text(source)) }
        _ = try parseConfig(config)
        guard models.count == 1, let model = models.first else {
          throw ApiError.unsupported("a config applies to a file whose rules are about one state")
        }
        return CompiledSpec(
          name: "Program", source: model.module, config: config, fileName: fileName,
          swift: .text(source), externalModules: model.modules, model: model, hasOwnConfig: true)
      } catch let error as SilError {
        throw ApiError.general(error.description)
      } catch let error as ApiError {
        throw error
      } catch {
        throw ApiError.general(describeEngineError(error))
      }
    }
    let parsed = try withLargeStack { try parseModule(source) }
    if let config {
      _ = try parseConfig(config)
    }
    return CompiledSpec(
      name: parsed.name,
      source: source,
      config: config ?? "",
      fileName: fileName,
      swift: nil,
      externalModules: modules
    )
  }

  private static func makeSpec(
    _ models: [SilModel], fileName: String, swift: CompiledSpec.Swift
  ) -> CompiledSpec {
    let specs = models.map { model in
      CompiledSpec(
        name: "Program", source: model.module, config: model.config, fileName: fileName,
        swift: swift, externalModules: model.modules, model: model)
    }
    var spec = specs[0]
    spec.others = Array(specs.dropFirst())
    return spec
  }

  /// Compiles Swift files together, as `tla` does with files named one by one. A file in a Swift
  /// package is compiled with its module.
  public static func compile(files: [String]) throws -> CompiledSpec {
    guard let first = files.first, files.allSatisfy(isSwiftSourcePath) else {
      throw ApiError.unsupported("compile(files:) takes one or more Swift files")
    }
    do {
      let models = try withLargeStack { try compileSilGroups(files, calls: nil) }
      return makeSpec(models, fileName: first, swift: .files(files))
    } catch let error as SilError {
      throw ApiError.general(error.description)
    } catch {
      throw ApiError.general(describeEngineError(error))
    }
  }

  public static func parseModule(_ source: String) throws -> TlaModule {
    do {
      let parsed = try withLargeStack { try engineParseModule(source) }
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

  /// Checks each state of a Swift file in turn, and returns the first failure.
  public static func check(
    _ spec: CompiledSpec, options: CheckOptions = CheckOptions()
  ) -> CheckResult {
    let specs: [CompiledSpec]
    do { specs = try selectSpecs(spec, trace: options.trace) } catch {
      return makeFailure(describeCheckError(error))
    }
    let results = specs.map { checkOne($0, options) }
    var notes = results.flatMap(\.notes)
    if options.trace == nil, let given = specs.last?.model?.given {
      if let uncalled = given.uncalled, results.allSatisfy({ $0.status == .success }) {
        var failed = makeFailure(uncalled, exitCode: ExitStatus.specEvaluationFailure)
        failed.notes = notes
        return failed
      }
      if let partly = given.partly { notes.append(partly) }
    }
    if var first = results.first(where: { $0.status != .success }) ?? results.first,
      results.count == 1 || first.status != .success
    {
      first.notes = notes
      return first
    }
    return CheckResult(
      mismatch: nil, status: .success, violation: nil, failure: nil,
      generatedStates: results.reduce(0) { $0 + $1.generatedStates },
      distinctStates: results.reduce(0) { $0 + $1.distinctStates }, queuedStates: 0,
      depth: results.map(\.depth).max() ?? 0, initialStates: nil, notes: notes)
  }

  /// The checks of a program. A trace needs the program compiled for its values, and has one check.
  private static func selectSpecs(_ spec: CompiledSpec, trace: String?) throws -> [CompiledSpec] {
    guard let trace, let swift = spec.swift else { return [spec] + spec.others }
    let steps = try parseObservedTrace(trace, "trace")
    let models =
      switch swift {
      case .text(let source):
        try withSwiftFile(source, URL(fileURLWithPath: spec.fileName)) { file in
          try withLargeStack {
            try compileSilGroups(
              [file.path], calls: nil,
              sourceDirectory: URL(fileURLWithPath: spec.fileName).deletingLastPathComponent(),
              trace: steps)
          }
        }
      case .files(let files):
        try withLargeStack { try compileSilGroups(files, calls: nil, trace: steps) }
      }
    return try selectChecks(models, isTraced: true, isDumped: false).map { model in
      CompiledSpec(
        name: spec.name, source: model.module,
        config: spec.hasOwnConfig ? spec.config : model.config,
        fileName: spec.fileName, swift: swift, externalModules: model.modules, model: model,
        hasOwnConfig: spec.hasOwnConfig)
    }
  }

  private static func describeCheckError(_ error: any Error) -> String {
    (error as? TlaTraceError)?.message ?? (error as? SilError)?.description
      ?? describeEngineError(error)
  }

  private static func makeFailure(
    _ message: String, exitCode: Int = ExitStatus.error
  ) -> CheckResult {
    CheckResult(
      mismatch: nil, status: .error, violation: nil,
      failure: EvaluationFailure(
        code: exitCode, message: message, toolMessage: message, trace: [], exitCode: exitCode),
      generatedStates: 0, distinctStates: 0, queuedStates: 0, depth: 0, initialStates: nil)
  }

  private static func checkOne(_ spec: CompiledSpec, _ options: CheckOptions) -> CheckResult {
    var engineOptions = engineMakeCheckOptions(spec, options)
    var notes =
      spec.model?.getShownNotes(isTraced: options.trace != nil).filter(isLimitNote) ?? []
    engineOptions.onPrint = { text in
      if let note = getPrintedNote(text), spec.isSwift { notes.append(note) }
      (options.onPrint ?? logStdout)(spec.isSwift ? silWritten(text) : text)
    }
    let onProgress = options.onProgress
    if let onProgress {
      engineOptions.onProgress = { progress in
        if let converted = convertProgress(progress, isSwift: spec.isSwift) {
          onProgress(converted)
        }
      }
    }
    let clock = Clock { floor(Date().timeIntervalSince1970 * 1000) }
    do {
      var converted = try withLargeStack {
        silEngineLock.lock()
        defer {
          _ = resetStringOrder()
          silEngineLock.unlock()
        }
        if let trace = options.trace {
          engineOptions.allowsWideIntegers = spec.isSwift
          engineOptions.programView = spec.model?.view
          let found = try validateTrace(engineOptions, parseObservedTrace(trace, "trace"))
          return convertTraceResult(found, isSwift: spec.isSwift)
        }
        return convertResult(
          try engineCheck(engineOptions, clock: clock, spec: spec) {
            if isLimitNote($0) { notes.append($0) }
          }, isSwift: spec.isSwift)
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
      converted.notes = notes
      return converted
    } catch {
      var failure = makeFailure(
        describeCheckError(error),
        exitCode: (error as? TlaError).map(getErrorExitCode) ?? ExitStatus.error)
      failure.notes = notes
      return failure
    }
  }

  public static func prove(
    _ spec: CompiledSpec, options: ProveOptions = ProveOptions()
  ) async throws -> ProveResult {
    var engineOptions = engineMakeProveOptions(spec, options)
    var notes: [String] = []
    if let swift = spec.swift {
      engineOptions.isTyped = true
      do {
        let proof =
          switch swift {
          case .text(let source):
            try withSwiftFile(source, URL(fileURLWithPath: spec.fileName)) { file in
              try withLargeStack { try makeSilProof([file.path], name: spec.name) }
            }
          case .files(let files): try withLargeStack { try makeSilProof(files, name: spec.name) }
          }
        notes = proof.notes
        engineOptions.source = proof.source
      } catch {
        throw ApiError.unsupported(String(describing: error))
      }
    }
    if let onObligation = options.onObligation {
      engineOptions.onObligation = { obligation in
        onObligation(convertObligation(obligation))
      }
    }
    let signal = CascadeSignal()
    engineOptions.signal = signal
    do {
      let result = try await withTaskCancellationHandler {
        try await engineProve(engineOptions)
      } onCancel: {
        signal.abort()
      }
      return ProveResult(
        obligations: result.obligations.map(convertObligation),
        missingProofCount: result.missingProofCount,
        omittedProofCount: result.omittedProofCount,
        notes: notes
      )
    } catch {
      try Task.checkCancellation()
      throw ApiError.general(describeEngineError(error))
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
  _ options: CheckOptions, clock: Clock, spec: TLA.CompiledSpec, onNote: (String) -> Void
) throws -> CheckResult {
  var checkOptions = options
  checkOptions.allowsWideIntegers = spec.isSwift
  func check(_ options: CheckOptions) throws -> CheckResult {
    try checkSequentially(options, clock.now(), clock)
  }
  if let model = spec.model {
    return try checkSilSearch(
      checkOptions, model: model, calls: nil, hasOwnConfig: spec.hasOwnConfig, check: check,
      onNote: onNote)
  }
  return try checkSequentially(checkOptions, clock.now(), clock)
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
  _ spec: TLA.CompiledSpec, _ options: TLA.ProveOptions
) -> ProveOptions {
  var engineOptions = ProveOptions(source: spec.source)
  let externalModules = spec.externalModules
  engineOptions.loadModule = { externalModules[$0] }
  engineOptions.workers = options.workers
  switch options.backends {
  case .list(let backends, let timeLimits):
    engineOptions.backends = .list(
      backends.map {
        BackendLimit(name: $0.rawValue, timeLimitMs: timeLimits[$0].map { $0 * 1000 })
      })
  case .tlapm: engineOptions.backends = .tlapm
  case nil: break
  }
  if options.isCacheDisabled {
    engineOptions.cache = .disabled
  } else if let directory = options.cacheDirectory {
    engineOptions.cache = .directory(directory)
  }
  return engineOptions
}

func describeEngineError(_ error: any Error) -> String {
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

private func convertStateRecord(_ record: StateRecord, isSwift: Bool) -> [String: TlaValue] {
  var result: [String: TlaValue] = [:]
  let count = min(record.names.count, record.values.count)
  result.reserveCapacity(count)
  for index in 0..<count {
    let text = engineFormatValue(record.values[index])
    result[record.names[index].text] = TlaValue(text: isSwift ? silWritten(text) : text)
  }
  return result
}

private func convertTrace(_ steps: [TraceStep], isSwift: Bool) -> [TLA.TraceStep] {
  steps.map { step in
    TLA.TraceStep(
      action: isSwift ? step.action.map(silWritten) : step.action,
      label: isSwift ? step.label.map(silWritten) : step.label,
      state: convertStateRecord(step.state, isSwift: isSwift)
    )
  }
}

private func convertViolation(_ violation: Violation, isSwift: Bool) -> TLA.Violation {
  TLA.Violation(
    name: isSwift ? silWritten(violation.name) : violation.name,
    trace: convertTrace(violation.trace, isSwift: isSwift),
    loopStart: violation.loopStart,
    message: isSwift ? violation.message.map(silWritten) : violation.message
  )
}

private func convertFailure(_ failure: EvaluationFailure, isSwift: Bool) -> TLA.EvaluationFailure {
  TLA.EvaluationFailure(
    code: failure.code,
    message: isSwift ? silWritten(failure.message) : failure.message,
    toolMessage: isSwift ? silWritten(failure.toolMessage) : failure.toolMessage,
    trace: convertTrace(failure.trace, isSwift: isSwift),
    exitCode: failure.exitCode
  )
}

private func convertTraceResult(_ result: TraceValidation, isSwift: Bool) -> TLA.CheckResult {
  let status: TLA.CheckStatus
  let depth: Int
  var mismatch: TLA.TraceMismatch?
  var violation: TLA.Violation?
  switch result.verdict {
  case .allowed(let steps), .contracts(let steps):
    status = .success
    depth = steps
  case .assumption(let failed):
    status = .assumptionViolation
    depth = 0
    violation = convertViolation(failed, isSwift: isSwift)
  case .invariant(let failed):
    status = .invariantViolation
    depth = failed.trace.count - 1
    violation = convertViolation(failed, isSwift: isSwift)
  case .brokenContractState(let name, let index):
    status = .invariantViolation
    depth = index
    violation = convertViolation(Violation(name: name, trace: []), isSwift: isSwift)
  case .mismatch(let message, let index, let step, let prefix):
    status = .traceMismatch
    depth = index
    var state: [String: String] = [:]
    for entry in step.state.entries {
      state[String(decoding: entry.key, as: UTF16.self)] = formatObserved(entry.value)
    }
    mismatch = TLA.TraceMismatch(
      step: index, reason: index == 0 ? .initialState : step.action == nil ? .transition : .action,
      state: state, action: step.action, message: isSwift ? silWritten(message) : message,
      trace: convertTrace(prefix, isSwift: isSwift))
  }
  return TLA.CheckResult(
    mismatch: mismatch, status: status, violation: violation, failure: nil,
    generatedStates: result.generated, distinctStates: result.distinct, queuedStates: 0,
    depth: depth, initialStates: nil)
}

private func convertResult(_ result: CheckResult, isSwift: Bool) -> TLA.CheckResult {
  TLA.CheckResult(
    mismatch: nil, status: convertStatus(result.status),
    violation: result.violation.map { convertViolation($0, isSwift: isSwift) },
    failure: result.failure.map { convertFailure($0, isSwift: isSwift) },
    generatedStates: result.generatedStates,
    distinctStates: result.distinctStates,
    queuedStates: result.queuedStates,
    depth: result.depth,
    initialStates: result.initialStates.map {
      TLA.InitialStates(generated: $0.generated, distinct: $0.distinct)
    }
  )
}

private func convertProgress(_ progress: CheckProgress, isSwift: Bool) -> TLA.CheckProgress? {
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
      violation: convertViolation(violationProgress.violation, isSwift: isSwift)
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

private func withSwiftFile<Result>(_ source: String, _ url: URL, _ body: (URL) throws -> Result)
  throws -> Result
{
  let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
    "tla-api-\(UUID().uuidString)", isDirectory: true)
  try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  defer {
    do { try FileManager.default.removeItem(at: directory) } catch {
      logStderr("Could not remove \(directory.path): \(error)")
    }
  }
  let file = directory.appendingPathComponent(url.lastPathComponent)
  try Data(source.utf8).write(to: file)
  return try body(file)
}
