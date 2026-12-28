import Foundation

public struct CheckOptions {
  public var checksDeadlock = true
  public var checksSwiftDeadlock = false
  public var swiftCalls = 2
  public var printsFrame = false
  public var continuesAfterViolation = false
  public var seed: Int64 = 0
  public var depthFirstDepth: Int?
  public var fingerprintPolynomial = 0
  public var traceExports: [TraceExportRequest] = []
  public var traceSpecModule: String?
  public var traceSpecDirectory: String?
  public var traceSpecPath: String?
  public var traceSpecDisplayPath: String?
  public var traceSpecFile: String?
  public var dumpPath: String?
  public var dumpIsDot = false
  public var dumpDotColorize = false
  public var dumpDotActionLabels = false
  public var dumpDotSnapshot = false
  public var dumpDotConstrained = false
  public var dumpDotStuttering = false
  public var dumpDotStrict = false
  public var lnCheck = "default"
  public var diffTrace = false
  /// TLC's `-coverage`, in minutes. Nil disables coverage counting.
  public var coverage: Int?
  public var isSimulation = false
  public var simulationMode = "simulate"
  public var simulationDepth = 100
  public var simulationTraceCount: Int64 = Int64.max
  public var simulationAril: Int64 = 0
  public var simulationFile: String?
  public var simulationActionStatistics: ActionStatistics?
  public var simulationScheduler = "random"
  public var loadTraceFormat: String?
  public var loadTracePath: String?
  public var runtimeInvariants: [String] = []
  public var userFile: String?
  public var postConditions: [String] = []
  public var terse = false
  public var useView = false
  public var maxSetSize: Int32?
  public var workers = 1
  public var checkTypes = false
  public var clock: () -> Int = { Int(Date().timeIntervalSince1970 * 1000) }
  public var sourcePath: String?
  public var systemProperties: [String: String] = [:]
  public var communityModulesOverrides = true
  public var tlcVersion = "master"
  /// Receives progress events while a check runs through the public API.
  public var onProgress: (@Sendable (CheckProgress) -> Void)?
  /// Receives each line the checker prints through the public API.
  public var onPrint: (@Sendable (String) -> Void)?
  var outcome: CheckOutcome?
  var referenceTrace: SwiftReferenceTrace?
  var swiftAsyncTrace: SwiftAsyncTrace?

  public init() {}
}

/// Checks a specification breadth first, with TLC's order and output.
final class Checker {
  private struct Entry {
    let state: State
    let predecessor: Int?
    let action: Action?
    let level: Int
    let fingerprint: UInt64
  }

  /// Ends the search after the error is already reported.
  private struct Stop: Error {
    let code: Int
  }

  private let specification: Specification
  private let evaluator: Evaluator
  private let options: CheckOptions
  private let outcome: CheckOutcome
  private let reporter: Reporter
  private let makeWorkerSpecification: (() throws -> Specification)?
  private(set) var isAbortedForSequential = false
  // Only the single checker thread owning this instance touches the field.
  @exclusivity(unchecked) private var seen: [UInt64: Int] = [:]
  // Only the single checker thread owning this instance touches the field.
  @exclusivity(unchecked) private var entries: [Entry] = []
  // Only the single checker thread owning this instance touches the field.
  @exclusivity(unchecked) private var transitions: [[LiveStep]] = []
  @exclusivity(unchecked) private var liveSuccessorLists: [LiveSuccessorList] = []
  private var livePendingPositions: [UInt64: Int] = [:]
  private var livePendingFingerprints: [UInt64] = []
  private let specName: String?
  private var liveChecker: LiveLivenessChecker?
  // Only the single checker thread owning this instance touches the field.
  @exclusivity(unchecked) private var position = 0
  // Only the single checker thread owning this instance touches the field.
  @exclusivity(unchecked) private var generatedCount = 0
  private var outDegrees: [Int: Int] = [:]
  private var continuedViolation: Int?
  private var pendingDeadlock = false
  private var possibleCounts: [Int] = []
  private var postconditionEvaluated = false
  // Only the single checker thread owning this instance touches the field.
  @exclusivity(unchecked) private var level = 1
  private var initialCount = 0
  private var stateWriter: StateWriter?
  private var livenessDump: LivenessDump?
  private var lastTrace: [(State, Action?)] = []
  private var counterexampleClosingAction: (from: State, to: State, action: Action)?
  private let coverage: Coverage?
  private var checkSession: CheckSession
  private var coverageNodes: [CoverageKind: [ObjectIdentifier: Int]] = [:]
  private let startedAt: Int
  private var nextPeriodicAt: Int
  private var lastLivenessStates = 0
  private var livenessRuntimeRatio = 0.0

  init(
    _ specification: Specification, _ options: CheckOptions, _ reporter: Reporter,
    specName: String? = nil, makeWorkerSpecification: (() throws -> Specification)? = nil
  ) {
    self.specName = specName
    checkSession = CheckSession.current
    self.specification = specification
    evaluator = specification.evaluator
    var options = options
    let outcome = options.outcome ?? CheckOutcome()
    options.outcome = outcome
    self.outcome = outcome
    self.options = options
    self.reporter = reporter
    startedAt = options.clock()
    nextPeriodicAt = startedAt + 3000
    checkSession.fingerprintState = { state in
      try specification.fingerprint(of: state, polynomialIndex: options.fingerprintPolynomial)
    }
    self.makeWorkerSpecification = makeWorkerSpecification
    if options.coverage != nil {
      let coverage = Coverage(module: specification.module)
      self.coverage = coverage
      evaluator.coverage = coverage
      registerCoverage(coverage)
    } else {
      coverage = nil
    }
  }

  private func coverageLabel(
    name: String, definition: OperatorDefinition?, expression: Expression
  ) -> String {
    guard let definition else { return "Action \(expression.location.description)" }
    let head = definitionHead(definition) ?? definition.location
    let body = definition.body.location
    if expression.location != body {
      let location = expression.location
      return "\(definition.name) \(head.description) (\(location.beginLine) \(location.beginColumn) \(location.endLine) \(location.endColumn))"
    }
    return "\(definition.name) \(head.description)"
  }

  private func definitionHead(_ definition: OperatorDefinition) -> Location? {
    let location = definition.location
    guard location.beginLine > 0 else { return nil }
    return Location(
      module: location.module, beginLine: location.beginLine,
      beginColumn: location.beginColumn, endLine: location.beginLine,
      endColumn: location.beginColumn + max(definition.name.count, 1) - 1)
  }

  private func relationLabel(name: String, definition: OperatorDefinition?) -> String {
    if let definition {
      let head = definitionHead(definition) ?? definition.location
      return "\(definition.name) \(head.description)"
    }
    return name
  }

  private func registerCoverage(_ coverage: Coverage) {
    func add(
      _ kind: CoverageKind, _ label: String, _ expression: Expression,
      definition: OperatorDefinition? = nil, predicate: Location? = nil
    ) {
      let node = coverage.addRelation(
        kind: kind, label: label, expression: expression, predicateLocation: predicate)
      coverageNodes[kind, default: [:]][ObjectIdentifier(expression)] = node
    }
    for action in specification.initial {
      add(
        .initial,
        coverageLabel(
          name: action.definition?.name ?? "Init", definition: action.definition,
          expression: action.expression),
        action.expression, definition: action.definition)
    }
    for action in specification.actions {
      add(
        .next,
        coverageLabel(
          name: action.definition?.name ?? "Next", definition: action.definition,
          expression: action.expression),
        action.expression, definition: action.definition)
    }
    func propertyLabel(_ name: String, _ action: Action) -> String {
      if let definition = action.definition {
        return relationLabel(name: name, definition: definition)
      }
      return "Action \(action.expression.location.description)"
    }
    for (name, action) in specification.invariants {
      add(.invariant, propertyLabel(name, action), action.expression)
    }
    for (name, action) in specification.impliedActions {
      add(.implied, propertyLabel(name, action), action.expression)
    }
    for (name, action) in specification.impliedInitials {
      add(.implied, propertyLabel(name, action), action.expression)
    }
    for definition in specification.actionConstraints {
      add(
        .constraint,
        relationLabel(name: definition.name, definition: definition), definition.body,
        definition: definition)
    }
    for definition in specification.constraints {
      add(
        .constraint,
        relationLabel(name: definition.name, definition: definition), definition.body,
        definition: definition)
    }
  }

  private func coverageNode(_ kind: CoverageKind, _ expression: Expression) -> Int? {
    coverageNodes[kind]?[ObjectIdentifier(expression)]
  }

  private func withoutCoverage<Result>(_ body: () throws -> Result) rethrows -> Result {
    let saved = evaluator.coverage
    evaluator.coverage = nil
    defer { evaluator.coverage = saved }
    return try body()
  }

  private func specificationValue() -> Value {
    func locationValue(_ location: Location) -> Value {
      .record(
        RecordValue(
          names: [
            "beginLine", "beginColumn", "endLine", "endColumn", "module",
          ].map(InternedString.get),
          values: [
            .integer(Int32(location.beginLine)), .integer(Int32(location.beginColumn)),
            .integer(Int32(location.endLine)), .integer(Int32(location.endColumn)),
            .string(location.module),
          ], isNormalized: false))
    }
    func actionRecords(
      _ actions: [(name: String, action: Action)], kind: CoverageKind? = nil
    ) -> Value {
      .set(
        EnumeratedSet(
          actions.map { item in
            var displayName = item.action.propertyName ?? item.name
            if displayName == item.action.expression.location.description
              || displayName == "Initial predicate" || displayName == "Action"
            {
              displayName = "UnnamedAction"
            }
            var names = [InternedString.get("name"), InternedString.get("location")]
            var values = [Value.string(displayName), locationValue(item.action.expression.location)]
            if let definition = item.action.definition, !definition.parameters.isEmpty,
              item.action.parameters.count == definition.parameters.count
            {
              let parameterNames = definition.parameters.map { $0.name }
              names.append(InternedString.get("context"))
              values.append(
                .record(
                  RecordValue(
                    names: parameterNames.map { InternedString.get($0) },
                    values: item.action.parameters, isNormalized: false)))
              names.append(InternedString.get("parameters"))
              values.append(.tuple(TupleValue(parameterNames.map { .string($0) })))
            }
            if let coverage, let kind,
              let counts = coverage.actionCounts(kind: kind, expression: item.action.expression)
            {
              names.append(InternedString.get("coverage"))
              values.append(
                .record(
                  RecordValue(
                    names: counts.map { InternedString.get($0.0) },
                    values: counts.map { .integer(Int32($0.1)) }, isNormalized: false)))
            }
            return .record(RecordValue(names: names, values: values, isNormalized: false))
          }, isNormalized: false))
    }
    func actionRecords(_ actions: [Action], kind: CoverageKind) -> Value {
      let named = actions.map { action in
        (
          name: action.name ?? action.definition?.name
            ?? (kind == .initial ? "Initial predicate" : "Action"),
          action: action
        )
      }
      return actionRecords(named, kind: kind)
    }
    func records(_ pairs: [(String, Location)]) -> Value {
      .set(
        EnumeratedSet(
          pairs.map { name, location in
            .record(
              RecordValue(
                names: [InternedString.get("name"), InternedString.get("location")],
                values: [.string(name), locationValue(location)], isNormalized: false))
          }, isNormalized: false))
    }
    let variables = specification.module.variables.map { ($0.name, $0.location) }
    func constraintRecords(_ definitions: [OperatorDefinition]) -> Value {
      records(definitions.map { ($0.name, $0.location) })
    }
    let fields: [(String, Value)] = [
      ("impliedinits", actionRecords(specification.impliedInitials, kind: .implied)),
      ("impliedactions", actionRecords(specification.impliedActions)),
      ("invariants", actionRecords(specification.invariants, kind: .invariant)),
      ("impliedtemporals", actionRecords(specification.impliedTemporals)),
      ("temporals", actionRecords(specification.temporals)),
      ("actions", actionRecords(specification.actions, kind: .next)),
      ("inits", actionRecords(specification.initial, kind: .initial)),
      ("variables", records(variables)),
      ("actionconstraints", constraintRecords(specification.actionConstraints)),
      ("constraints", constraintRecords(specification.constraints)),
    ]
    return .record(
      RecordValue(
        names: fields.map { InternedString.get($0.0) }, values: fields.map(\.1),
        isNormalized: false))
  }

  func fields(_ state: State) -> [(String, Value)] {
    checkSession.traceBuilds += 1
    return specification.module.variables.compactMap { variable in
      state[variable].map { (variable.name, $0) }
    }
  }

  func traceFields(to index: Int) -> [[(String, Value)]] {
    var path: [Int] = []
    var current: Int? = index
    while let step = current {
      path.append(step)
      current = entries[step].predecessor
    }
    return path.reversed().map { fields(entries[$0].state) }
  }

  private func syncSession() {
    let session = checkSession
    session.generated = generatedCount
    session.distinct = seen.count
    session.queue = max(0, entries.count - position)
    session.diameter = generatedCount == 0 ? 0 : level
    session.initial = initialCount
    syncOutcome()
  }

  private func makeTraceSteps() -> [TraceStep] {
    lastTrace.map { state, action in
      var values: [String: TlaValue] = [:]
      for variable in specification.module.variables {
        if let value = state[variable] {
          values[variable.name] = TlaValue(value)
        }
      }
      let name = action.map { $0.definition?.name ?? $0.name ?? "UnnamedAction" }
      return TraceStep(
        action: name, label: action?.label,
        location: action?.labelLocation ?? action?.expression.location, state: values)
    }
  }

  private func syncOutcome() {
    outcome.generatedStates = generatedCount
    outcome.distinctStates = seen.count
    outcome.queuedStates = max(0, entries.count - position)
    outcome.depth = generatedCount == 0 ? 0 : level
    if outcome.initialStates == nil && initialCount > 0 {
      outcome.initialStates = InitialStates(generated: generatedCount, distinct: initialCount)
    }
    if !lastTrace.isEmpty {
      outcome.trace = makeTraceSteps()
      if let failure = outcome.failure {
        outcome.failure = EvaluationFailure(
          code: failure.code, message: failure.message, toolMessage: failure.toolMessage,
          trace: outcome.trace, initialState: failure.initialState, exitCode: failure.exitCode)
      }
    }
    if let onProgress = options.onProgress {
      onProgress(
        CheckProgress(
          kind: .progress, generatedStates: outcome.generatedStates,
          distinctStates: outcome.distinctStates, queuedStates: outcome.queuedStates,
          depth: outcome.depth, violation: nil))
    }
  }

  private func recordViolation(
    _ status: CheckStatus, _ name: String? = nil, loopStart: Int? = nil
  ) {
    outcome.status = status
    outcome.violationName = name
    outcome.loopStart = loopStart
    if !lastTrace.isEmpty { outcome.trace = makeTraceSteps() }
    if let onProgress = options.onProgress {
      let violation = outcome.violationName.map {
        Violation(name: $0, trace: outcome.trace, loopStart: loopStart, message: nil)
      }
      onProgress(
        CheckProgress(
          kind: .violation, generatedStates: outcome.generatedStates,
          distinctStates: outcome.distinctStates, queuedStates: outcome.queuedStates,
          depth: outcome.depth, violation: violation))
    }
  }

  private func recordFailure(_ code: Int, _ message: String) {
    outcome.status = .error
    outcome.failure = EvaluationFailure(
      code: code, message: message, toolMessage: message, trace: makeTraceSteps())
  }

  private func recordEvaluationFailure(_ error: Error) {
    if let fingerprint = error as? FingerprintFailure {
      recordEvaluationFailure(fingerprint.error)
      return
    }
    if let traceError = error as? TraceReplayLoadError {
      let message = traceError.detail ?? "\(traceError.path) (\(traceError.reason))"
      recordFailure(Code.nestedExpression, message)
      return
    }
    if let configError = error as? ConfigError {
      recordFailure(
        configError.code, reporter.format(configError.code, configError.parameters))
      return
    }
    if let evaluation = error as? EvaluationError {
      let code = evaluation.isFromModule || evaluation.isCodedEvaluator
        ? evaluation.code : Code.general
      recordFailure(code, evaluation.message)
      return
    }
    recordFailure(Code.general, Self.describe(error))
  }

  /// Returns the code of the error found, or 0.
  func run() -> Int {
    checkSession = CheckSession.current
    evaluator.session = checkSession
    checkSession.fingerprintState = { state in
      try self.specification.fingerprint(
        of: state, polynomialIndex: self.options.fingerprintPolynomial)
    }
    checkSession.isSeenState = { state in
      guard let fingerprint = try? self.specification.fingerprint(
        of: state, polynomialIndex: self.options.fingerprintPolynomial)
      else { return false }
      return self.seen[fingerprint] != nil
    }
    if let path = options.dumpPath {
      var dump = StateDump(path: path)
      dump.dot = options.dumpIsDot
      dump.colorize = options.dumpDotColorize
      dump.actionLabels = options.dumpDotActionLabels
      dump.snapshot = options.dumpDotSnapshot
      dump.constrained = options.dumpDotConstrained
      dump.stuttering = options.dumpDotStuttering
      dump.strict = options.dumpDotStrict
      dump.isDiffTrace = options.diffTrace
      let writeFile: WriteFile = { path, data in
        try data.write(to: URL(fileURLWithPath: path))
      }
      stateWriter = try? createStateWriter(
        dump: dump, writeFile: writeFile, version: .master)
      if dump.dot {
        livenessDump = createLivenessDump(
          dump: dump, writeFile: writeFile, version: .master)
      }
    }
    defer { try? stateWriter?.close() }
    defer { try? livenessDump?.close() }
    let session = checkSession
    session.variableNames = specification.module.variables.map(\.name)
    session.registers = [:]
    session.namedRegisters = [:]
    session.idleRegisters = nil
    session.idleNamedRegisters = nil
    session.broadcastsRegisters = false
    session.properties = options.systemProperties
    session.level = 0
    session.generated = 0
    initialCount = 0
    session.distinct = 0
    session.queue = 0
    session.diameter = 1
    session.initial = 0
    session.shouldStop = false
    session.checkerStarted = false
    session.startedAt = Date()
    session.traceView = nil
    session.tlcCache = [:]
    session.specificationRecord = { [weak self] in self?.specificationValue() ?? .emptyTuple }
    session.checkDeadlock = options.checksDeadlock
    possibleCounts = [Int](repeating: 0, count: specification.possibleChecks.count)
    func unstartedTLCSetKey(_ expression: Expression) -> String? {
      if expression.operation == .apply, expression.symbol?.name == "TLCSet",
        let argument = expression.arguments.first
      {
        if argument.operation == .numeral { return argument.text }
        if argument.operation == .string { return "\"\(argument.text)\"" }
      }
      for argument in expression.arguments {
        if let key = unstartedTLCSetKey(argument) { return key }
      }
      for bound in expression.bounds {
        if let domain = bound.domain, let key = unstartedTLCSetKey(domain) { return key }
      }
      if let other = expression.other, let key = unstartedTLCSetKey(other) { return key }
      for update in expression.updates {
        for part in update.path {
          if let key = unstartedTLCSetKey(part) { return key }
        }
        if let key = unstartedTLCSetKey(update.value) { return key }
      }
      return nil
    }
    for property in specification.impliedTemporals {
      if let key = unstartedTLCSetKey(property.action.expression) {
        reporter.error(
          Code.general,
          [
            "TLC threw an unexpected exception.\nThis was probably caused by an error in the spec or model.\nSee the User Output or TLC Console for clues to what happened.\nThe exception was a tlc2.tool.EvalException\n: TLCSet can't set \(key) before model checking starts."
          ])
        return 255
      }
    }
    for tautology in specification.impliedTemporalFairnessTautologies() {
      EvaluationError.reporter.warn(
        Code.liveFormulaAndFairnessTautology,
        [
          tautology.name, tautology.location.description,
          tautology.specName, tautology.specLocation.description,
        ])
    }
    do {
      if !specification.impliedTemporals.isEmpty {
        let properties = specification.impliedTemporals.map {
          LiveTemporalProperty(name: $0.name, expression: $0.action.expression, context: $0.action.context)
        }
        let temporals = specification.temporals.map {
          LiveTemporalProperty(name: $0.name, expression: $0.action.expression, context: $0.action.context)
        }
        liveChecker = try withoutCoverage {
          try makeLiveChecker(properties: properties, temporals: temporals)
        }
      }
      if let liveChecker {
        reporter.report(Code.liveImplied, .none, [String(liveChecker.branches)])
      }
    } catch {
      return reportLiveError(error)
    }
    let checking = liveChecker != nil && options.lnCheck.lowercased() != "off"
    session.checkerStarted = true
    if let code = checkAssumptions() { return code }
    reporter.report(Code.computingInit)
    do {
      try findInitialStates()
    } catch let stop as Stop {
      if stop.code == Code.configUndefinedOrNoOperator {
        reportSummary()
        return stop.code
      }
      try? specification.resolvePostconditions()
      if !specification.postconditions.isEmpty {
        _ = checkPostconditions()
      }
      return stop.code
    } catch {
      return reportInitialFailure(error)
    }
    let plural = generatedCount == 1 ? "" : "s"
    if generatedCount == entries.count {
      reporter.report(Code.initGenerated1, .none, [String(generatedCount), plural])
    } else {
      reporter.report(
        Code.initGenerated2, .none, [String(generatedCount), plural, String(entries.count)])
    }
    outcome.initialStates = InitialStates(generated: generatedCount, distinct: initialCount)
    if options.workers > 1 {
      checkSession.idleRegisters = checkSession.registers
      checkSession.idleNamedRegisters = checkSession.namedRegisters
    }
    var postconditionResolutionError: ConfigError?
    if liveChecker == nil {
      do {
        try specification.resolvePostconditions()
      } catch let error as ConfigError {
        postconditionResolutionError = error
      } catch {
        return reportLiveError(error)
      }
    }
    guard !specification.actions.isEmpty else {
      guard entries.isEmpty else {
        reporter.error(Code.statesAndNoNextAction)
        recordFailure(
          Code.statesAndNoNextAction, reporter.format(Code.statesAndNoNextAction, []))
        return Code.statesAndNoNextAction
      }
      reportSuccess()
      return 0
    }
    var result = 0
    do {
      if let parallel = createParallelSearch(), liveChecker == nil {
        try forEachPendingLevel { range in
          let plans = try parallel.expandLevel(range, states: range.map { entries[$0].state })
          for (offset, index) in range.enumerated() {
            try mergeSuccessors(index, plans[offset])
            syncSession()
            if checkSession.shouldStop { return }
          }
        }
      } else {
        while position < entries.count && !pendingDeadlock && !CheckSession.current.shouldStop {
          let index = position
          position += 1
          level = max(level, entries[index].level)
          let before = entries.count
          let seenBefore = seen.count
          do {
            try expand(index)
            if liveChecker != nil {
              try stateWriter?.writeStuttering(
                graphState(
                  entries[index].state, fingerprint: entries[index].fingerprint,
                  level: entries[index].level))
            }
            outDegrees[entries.count - before, default: 0] += 1
          } catch {
            outDegrees[seen.count - seenBefore, default: 0] += 1
            throw error
          }
          try periodicWork()
          if let liveChecker {
            let lasso: LiveLasso?
            evaluator.isTracing = true
            do {
              lasso = try withoutCoverage {
                try liveChecker.addState(
                  index, entries[index].state, liveSuccessorLists[index], isExpanded: true)
              }
              evaluator.isTracing = false
            } catch {
              return reportLiveFailure(error, index: index)
            }
            if let lasso = lasso {
              if pendingDeadlock && liveChecker.properties.allSatisfy(isEventualProperty) {
                throw Stop(code: Code.deadlockReached)
              }
              let sequence = lasso.prefix + lasso.cycle
              let sequenceStates = try reconstructLivenessStates(sequence)
              let names = try liveChecker.getViolatedProperties(
                states: sequenceStates, path: Array(sequence.indices), cycleStart: lasso.prefix.count)
              var path: [LiveStep] = []
              for (offset, stateIndex) in sequence.enumerated() {
                if offset == 0 {
                  path.append(LiveStep(stateIndex, nil))
                } else {
                  let previous = sequence[offset - 1]
                  let step = transitions[previous].first(where: { $0.state == stateIndex && $0.action != nil })
                  let rebuilt = offset < sequenceStates.count ? sequenceStates[offset] : entries[stateIndex].state
                  path.append(LiveStep(stateIndex, step?.action, nextState: rebuilt))
                }
              }
              let witness = TemporalWitness(names: names, path: path, loop: lasso.prefix.count)
              if names.isEmpty {
                reportTemporalWitness(witness, safetyLike: false)
                throw Stop(
                  code: pendingDeadlock ? Code.deadlockReached : Code.temporalPropertyViolated)
              }
              reportTemporalWitness(witness, safetyLike: true)
              throw Stop(
                code: pendingDeadlock ? Code.deadlockReached : Code.invariantViolatedBehavior)
            }
          }
          syncSession()
          if checkSession.shouldStop { break }
        }
      }
      if checking {
        result = try checkLiveness()
      }
    } catch is ParallelAbort {
      isAbortedForSequential = true
      return 0
    } catch let stop as Stop {
      result = pendingDeadlock ? Code.deadlockReached : stop.code
    } catch {
      result = reportLiveError(error)
    }
    if pendingDeadlock { result = Code.deadlockReached }
    if result == 0, liveChecker != nil {
      do {
        try specification.resolvePostconditions()
      } catch let error as ConfigError {
        reporter.error(error.code, error.parameters)
        return error.code
      } catch {
        return reportLiveError(error)
      }
    }
    if result == 0, let error = postconditionResolutionError {
      reporter.error(error.code, error.parameters)
      return error.code
    }
    let postconditionCode = checkPostconditions()
    if result == 0, let code = postconditionCode { result = code }
    if result == 0, let code = continuedViolation { result = code }
    let possibleCode = checkPossible()
    if result == 0, let code = possibleCode { result = code }
    if result == 0 {
      reportSuccess()
    } else {
      reportCoverage()
      reportSummary(
        reportsOutdegree: result == Code.invariantEvaluationFailed)
    }
    writeTraceSpecOutput()
    return result
  }


  var verificationSummary: (generated: Int, distinct: Int, depth: Int, fingerprints: Set<UInt64>) {
    (generatedCount, seen.count, generatedCount == 0 ? 0 : level, Set(seen.keys))
  }

  private func periodicWork() throws {
    let now = options.clock()
    guard now >= nextPeriodicAt else { return }
    let branches = liveChecker?.branches ?? 0
    let checkedAt = now
    let periodicStateCount = max(entries.count, 1)
    let grown = Double(periodicStateCount - lastLivenessStates) / Double(max(lastLivenessStates, 1)) > 0.1
    let isPeriodic = liveChecker != nil && options.lnCheck.lowercased() == "default"
    if isPeriodic, branches > 0, livenessRuntimeRatio <= 0.2,
      grown || specification.periodic != nil
    {
      if livenessRuntimeRatio != 0.2, grown {
        let code = try checkLiveness()
        if code != 0 { throw Stop(code: code) }
        lastLivenessStates = periodicStateCount
        let after = options.clock()
        let delta = after - checkedAt
        let total = after - startedAt - 60000 - delta
        let livenessRuntime = max(Double(total) * livenessRuntimeRatio, 0)
        livenessRuntimeRatio = Double(delta) + livenessRuntime > 0
          ? (Double(delta) + livenessRuntime) / Double(total + 60000 + delta)
          : 0
      } else {
        let total = now - startedAt - 60000
        let livenessRuntime = max(Double(total) * livenessRuntimeRatio, 0)
        livenessRuntimeRatio = livenessRuntime / Double(total + 60000)
      }
    } else {
      let total = now - startedAt - 60000
      let livenessRuntime = max(Double(total) * livenessRuntimeRatio, 0)
      livenessRuntimeRatio = livenessRuntime / Double(total + 60000)
    }
    if let periodic = specification.periodic {
      let state = State(count: specification.module.variables.count)
      let value = try evaluator.evaluate(periodic.body, nil, state, nil, [])
      if case .bool(let isTrue) = value, !isTrue {
        throw Stop(code: Code.assumptionFalse)
      }
    }
    let depth = max(level, 1)
    reporter.report(
      Code.progressStats, .none,
      [
        String(depth), String(generatedCount), String(seen.count),
        String(max(entries.count - position, 0)),
      ])
    nextPeriodicAt = options.clock() + 60000
  }

  private func checkPossible() -> Int? {
    guard !specification.possibleChecks.isEmpty else { return nil }
    var counts: [Int] = []
    var failed: [(name: String, location: String)] = []
    for (index, (name, action)) in specification.possibleChecks.enumerated() {
      let count = possibleCounts[index]
      counts.append(count)
      if count == 0 {
        failed.append(
          (action.definition?.name ?? name, action.expression.location.description))
      }
    }
    guard !failed.isEmpty else { return nil }
    let onlyActionLevel =
      specification.possibleChecks.allSatisfy { !specification.isStateLevel($0.1) }
    if onlyActionLevel && generatedCount == 1 && seen.count == 1 {
      reporter.line("<<>>")
    } else {
      let ordered = specification.possibleChecks.indices.sorted {
        specification.isStateLevel(specification.possibleChecks[$0].1)
          && !specification.isStateLevel(specification.possibleChecks[$1].1)
      }
      reporter.line(
        "[" + ordered.map { "\(specification.possibleChecks[$0].name) |-> \(counts[$0])" }.joined(separator: ", ") + "]")
    }
    if let (name, location) = failed.first {
      reporter.error(Code.possibleUnwitnessed, [name, location])
      recordFailure(
        Code.possibleUnwitnessed, reporter.format(Code.possibleUnwitnessed, [name, location]))
    }
    return Code.possibleUnwitnessed
  }

  private func checkAssumptions() -> Int? {
    for assumption in specification.module.assumptions where !assumption.isAxiom {
      let location = assumption.expression.location.description
      do {
        let isTrue = try evaluator.evaluateBoolean(assumption.expression, nil, nil, nil) { _ in
          EvaluationError(
            Code.expectedValue, ["boolean", assumption.expression.booleanErrorMessageDescription])
        }
        guard isTrue else {
          reporter.error(Code.assumptionFalse, [location])
          recordViolation(.assumptionViolation, "assumption")
          return Code.assumptionFalse
        }
      } catch {
        if !(error is EvaluationError) {
          reporter.error(Code.systemStackOverflow, [])
          recordFailure(Code.systemStackOverflow, Self.describe(error))
          return Code.systemStackOverflow
        }
        reporter.error(
          Code.assumptionEvaluationError,
          [assumption.expression.booleanErrorMessageDescription, Self.describe(error)])
        recordEvaluationFailure(error)
        return Code.assumptionEvaluationError
      }
    }
    return nil
  }


  private func stateRecordValue(_ state: State) -> Value {
    let variables = specification.module.variables
    return .record(
      RecordValue(
        names: variables.map { InternedString.get($0.name) },
        values: variables.map { state[$0] ?? .model(ModelValue("null")) },
        isNormalized: false))
  }

  private func counterexampleRecordValue() -> RecordValue {
    func indexed(_ number: Int, _ state: State) -> Value {
      .tuple(TupleValue([.integer(Int32(number)), stateRecordValue(state)]))
    }
    var states: [Value] = []
    var actions: [Value] = []
    for (offset, step) in lastTrace.enumerated() {
      states.append(indexed(offset + 1, step.0))
      guard let action = step.1, offset > 0 else { continue }
      let location = action.expression.location
      let locationRecord = RecordValue(
        names: ["beginLine", "beginColumn", "endLine", "endColumn", "module"].map(InternedString.get),
        values: [
          .integer(Int32(location.beginLine)), .integer(Int32(location.beginColumn)),
          .integer(Int32(location.endLine)), .integer(Int32(location.endColumn)),
          .string(location.module),
        ], isNormalized: false)
      let name = action.definition?.name ?? action.name ?? "UnnamedAction"
      let actionRecord = RecordValue(
        names: ["name", "location"].map(InternedString.get),
        values: [.string(name), .record(locationRecord)], isNormalized: false)
      actions.append(
        .tuple(
          TupleValue([
            indexed(offset, lastTrace[offset - 1].0), .record(actionRecord),
            indexed(offset + 1, step.0),
          ])))
    }
    if let closing = counterexampleClosingAction,
      let target = lastTrace.firstIndex(where: { $0.0 === closing.to })
    {
      let location = closing.action.expression.location
      let locationRecord = RecordValue(
        names: ["beginLine", "beginColumn", "endLine", "endColumn", "module"].map(InternedString.get),
        values: [
          .integer(Int32(location.beginLine)), .integer(Int32(location.beginColumn)),
          .integer(Int32(location.endLine)), .integer(Int32(location.endColumn)),
          .string(location.module),
        ], isNormalized: false)
      let name = closing.action.definition?.name ?? closing.action.name ?? "UnnamedAction"
      let actionRecord = RecordValue(
        names: ["name", "location"].map(InternedString.get),
        values: [.string(name), .record(locationRecord)], isNormalized: false)
      actions.append(
        .tuple(
          TupleValue([
            indexed(lastTrace.count, closing.from), .record(actionRecord),
            indexed(target + 1, closing.to),
          ])))
    }
    return RecordValue(
      names: ["action", "state"].map(InternedString.get),
      values: [
        .set(EnumeratedSet(actions, isNormalized: false)),
        .set(EnumeratedSet(states, isNormalized: false)),
      ], isNormalized: false)
  }

  private func checkPostconditions() -> Int? {
    if postconditionEvaluated { return nil }
    postconditionEvaluated = true
    let savedLevel = evaluator.traceLevel
    let savedSessionLevel = checkSession.level
    evaluator.traceLevel = 0
    checkSession.level = 0
    defer {
      evaluator.traceLevel = savedLevel
      checkSession.level = savedSessionLevel
    }
    checkSession.stats = TLCStats(
      generated: generatedCount, distinct: seen.count,
      initial: entries.filter { $0.predecessor == nil }.count, diameter: level,
      queue: max(0, entries.count - position))
    checkSession.tlcLevel = 0
    if !specification.possibleChecks.isEmpty {
      let names = specification.possibleChecks.map { InternedString.get($0.name) }
      let values = possibleCounts.map { Value.integer(Int32($0)) }
      let possible = Value.record(
        RecordValue(names: names, values: values, isNormalized: false))
      checkSession.namedRegisters["s:_possible"] = possible
      checkSession.idleNamedRegisters?["s:_possible"] = possible
    }
    if let missing = specification.missingPostconditions.first {
      reporter.unexpectedRuntimeError(
        "Could not find operator: \(missing.operator) in module: \(missing.module)")
      return 255
    }
    let session = checkSession
    syncSession()
    if !lastTrace.isEmpty {
      session.counterexampleRecord = counterexampleRecordValue()
      session.counterexampleTraceValue = .tuple(
        TupleValue(lastTrace.map { stateRecordValue($0.0) }))
    }
    session.broadcastsRegisters = true
    defer { session.broadcastsRegisters = false }
    for condition in specification.postconditions {
      let location =
        condition.body.operation == .numeral || condition.body.operation == .string
        ? condition.body.text : condition.body.location.description
      do {
        let isTrue = try evaluator.evaluateBoolean(condition.body, nil, nil, nil) { _ in
          EvaluationError(
            Code.expectedValue, ["boolean", condition.body.booleanErrorMessageDescription])
        }
        guard !isTrue else { continue }
        reporter.error(Code.postconditionFalse, [condition.name, location])
        recordViolation(.postconditionViolation, condition.name)
        return Code.postconditionFalse
      } catch {
        let description = Self.describe(error)
        if error is StackOverflow || description.contains("StackOverflow") {
          reporter.error(Code.systemStackOverflow)
          return Code.systemStackOverflow
        }
        if error is TooManyPossibleStatesError || description.contains("too many elements") {
          reporter.error(Code.systemOutOfMemory)
          return Code.systemOutOfMemory
        }
        reporter.error(
          Code.postconditionEvaluationError, [condition.name, location, description])
        return Code.postconditionEvaluationError
      }
    }
    return nil
  }

  private static let stackOverflowMessage = """
    This was a Java StackOverflowError. It was probably the result
    of an incorrect recursive function definition that caused TLC to enter
    an infinite loop when trying to compute the function or its application
    to an element in its putative domain.
    """

  private static func describe(_ error: Error) -> String {
    (error as? EvaluationError)?.message ?? stackOverflowMessage
  }

  private func holds(
    _ action: Action, _ state: State, _ next: State? = nil
  ) throws -> Bool {
    try evaluator.evaluateBoolean(
      action.expression, action.context, state, next ?? State(count: state.values.count)
    ) { _ in
      EvaluationError(Code.expectedValue, ["boolean", action.expression.booleanErrorMessageDescription])
    }
  }

  private func isInModel(_ state: State, level: Int = 1) throws -> Bool {
    if let trace = specification.loadedTrace,
      try !trace.matches(state, level: level, module: specification.module)
    {
      return false
    }
    return try specification.constraints.allSatisfy { definition in
      if let coverage, let node = coverageNode(.constraint, definition.body) {
        coverage.tree.add(secondary: 1, to: node)
      }
      return try holds(Action(definition.body, nil, definition), state)
    }
  }

  private struct AliasPrintError: Error {
    let message: String
  }

  private func stateFields(_ state: State) -> [(String, Value)] {
    specification.orderedVariables.map { variable in
      (variable.name, state[variable] ?? .model(ModelValue("null")))
    }
  }


  private func swiftAsyncLabel(_ action: Action?) -> String? {
    guard let action, let trace = options.swiftAsyncTrace else { return nil }
    if let name = action.name, let label = trace.actionLabels[name] { return label }
    let head = action.label.split(separator: " ").first.map(String.init)
    if let head, let label = trace.actionLabels[head] { return label }
    return nil
  }

  private func swiftAsyncDescription(_ state: State, trace: SwiftAsyncTrace) -> String {
    var fields: [(String, Value)] = []
    for (name, value) in stateFields(state) {
      if trace.frameVariables.contains(name) || trace.hiddenVariables.contains(name)
        || name.hasPrefix("asyncFrame_")
      {
        continue
      }
      if case .record(let record) = value {
        let labels = record.names
        for (label, item) in zip(labels, record.values) {
          fields.append(("\(name).\(label.text)", item))
        }
      } else {
        fields.append((name, value))
      }
    }
    for frame in trace.frames {
      guard case .record(let record) = stateFields(state).first(where: { $0.0 == frame.variable })?.1
      else { continue }
      var map: [String: Value] = [:]
      for (field, item) in zip(record.names, record.values) {
        map[field.text] = item
      }
      guard case .integer(let phase)? = map["state"], phase != 0 else { continue }
      for (field, name, defaultPrinted) in frame.locals where !name.hasPrefix("__") {
        if let value = map[field], value.printed != defaultPrinted {
          fields.append(("\(frame.displayName) (call \(frame.callNumber)).\(name)", value))
        }
      }
    }
    let prefix = fields.count == 1 ? "" : "/\\ "
    return fields.map { "\(prefix)\($0.0) = \($0.1.printed)\n" }.joined()
  }

  private func describeBase(_ state: State) -> String {
    let fields = stateFields(state)
    if let referenceTrace = options.referenceTrace,
      let formatted = referenceTrace.format(fields)
    {
      return formatted
    }
    let prefix = fields.count == 1 ? "" : "/\\ "
    return fields.map { "\(prefix)\($0.0) = \($0.1.printed)\n" }.joined()
  }

  private func aliasFailure(_ error: Error, _ state: State) -> [(String, Value)] {
    let message: String
    if let configError = error as? ConfigError {
      message = EvaluationError(configError.code, configError.parameters).message
    } else if let evaluationError = error as? EvaluationError {
      message = evaluationError.message
    } else {
      message = "\(error)"
    }
    return stateFields(state) + [("_ALIASEvalError", .string(message))]
  }

  private func aliasOutput(
    _ state: State, _ next: State?
  ) throws -> (fields: [(String, Value)], format: String?)? {
    guard let aliasName = specification.aliasName else { return nil }
    let value: Value
    do {
      guard let definition = try specification.traceAliasDefinition() else { return nil }
      value = try evaluator.evaluate(definition.body, nil, state, next ?? state)
    } catch let error as ConfigError {
      return (aliasFailure(error, state), nil)
    } catch let error as EvaluationError {
      return (aliasFailure(error, state), nil)
    } catch {
      return (aliasFailure(error, state), nil)
    }
    var fields: [(String, Value)] = []
    switch value {
    case .record(let record):
      for (name, item) in zip(record.names, record.values) {
        fields.append((name.text, item))
      }
    case .function(let function):
      guard function.interval == nil else { return nil }
      let keys = function.domainElements
      let values = function.values
      guard keys.count == values.count else { return nil }
      for (key, item) in zip(keys, values) {
        guard case .string(let name) = key else { return nil }
        fields.append((name.text, item))
      }
    default:
      return nil
    }
    if let index = fields.firstIndex(where: { $0.0 == "_format" }) {
      let format = fields.remove(at: index).1
      guard case .string(let text) = format else {
        throw AliasPrintError(
          message:
            "The _format field of the ALIAS \(aliasName) is \(format.description), but it must be a string."
        )
      }
      return (fields, text.text)
    }
    return (fields, nil)
  }

  private func formatAlias(_ format: String, _ arguments: [String]) -> String? {
    var result = ""
    var index = format.startIndex
    var argument = 0
    while index < format.endIndex {
      let character = format[index]
      if character != "%" {
        result.append(character)
        index = format.index(after: index)
        continue
      }
      index = format.index(after: index)
      guard index < format.endIndex else { return nil }
      let code = format[index]
      index = format.index(after: index)
      switch code {
      case "%": result.append("%")
      case "n": result.append("\n")
      case "s", "S":
        guard argument < arguments.count else { return nil }
        let text = arguments[argument]
        result += code == "S" ? text.uppercased() : text
        argument += 1
      default: return nil
      }
    }
    return result
  }

  private func describeChecked(
    _ state: State, _ next: State? = nil, previous: [(String, Value)]? = nil
  ) throws -> (text: String, fields: [(String, Value)]?) {
    guard let output = try aliasOutput(state, next) else {
      if options.useView, let view = specification.view,
        let value = try? evaluator.evaluate(view.body, nil, state, nil, [])
      {
        return (value.printed + "\n", nil)
      }
      return (describeBase(state), nil)
    }
    if let format = output.format {
      var text = ""
      for field in output.fields {
        guard let piece = formatAlias(format, [field.0, field.1.printed]) else {
          throw AliasPrintError(
            message:
              "The _format field of the ALIAS \(specification.aliasName ?? "") is \(Value.string(format)), but it must format two strings, the name and the value of a field."
          )
        }
        text += piece
      }
      return (text, nil)
    }
    let isDiff = options.diffTrace && previous != nil
    let fields: [(String, Value)]
    if isDiff, let previous {
      fields = output.fields.filter { field in
        if field.0 == "_ALIASEvalError" { return true }
        return !previous.contains { old in
          old.0 == field.0 && ((try? old.1.isEqual(to: field.1)) ?? false)
        }
      }
    } else {
      fields = output.fields
    }
    let prefix = output.fields.count > 1 ? "/\\ " : ""
    return (fields.map { "\(prefix)\($0.0) = \($0.1.printed)\n" }.joined(), fields)
  }

  private func describe(_ state: State, _ next: State? = nil) -> String {
    (try? describeChecked(state, next).text) ?? describeBase(state)
  }

  private func describe(
    _ state: State, previous: State?, diff: Bool
  ) -> String {
    if options.referenceTrace != nil { return describeBase(state) }
    guard diff, let previous else { return describe(state) }
    let changed = specification.module.variables.filter { variable in
      state[variable]?.printed != previous[variable]?.printed
    }
    guard !changed.isEmpty else { return describe(state) }
    let prefix = specification.module.variables.count > 1 ? "/\\ " : ""
    return changed.map { variable in
      "\(prefix)\(variable.name) = \(state[variable]?.printed ?? "null")\n"
    }.joined()
  }

  // MARK: Parallel search

  private func createParallelSearch() -> ParallelSearch? {
    ParallelSearch.make(self)
  }

  private func forEachPendingLevel(_ body: (Range<Int>) throws -> Void) rethrows {
    while position < entries.count && !checkSession.shouldStop {
      let start = position
      let startLevel = entries[start].level
      var end = start + 1
      while end < entries.count && entries[end].level == startLevel { end += 1 }
      try body(start..<end)
    }
  }

  /// Merges one state's precomputed successors in the sequential check's order.
  private func mergeSuccessors(_ index: Int, _ plan: [[State]]) throws {
    let current = entries[index]
    position = index + 1
    level = max(level, current.level)
    let before = entries.count
    if liveChecker != nil {
      transitions.append([LiveStep(index, nil)])
      liveSuccessorLists.append(LiveSuccessorList([]))
    }
    let seenBefore = seen.count
    var successor: (State, Action)?
    var hasSuccessor = false
    do {
      for (action, states) in zip(specification.actions, plan) {
        for state in states {
          hasSuccessor = true
          generatedCount += 1
          successor = (state, action)
          guard state.isComplete else {
            reportIncomplete(state, action)
            reportBehavior(to: index, then: (state, action))
            recordFailure(
              Code.stateNotCompletelySpecifiedNext,
              reporter.format(Code.stateNotCompletelySpecifiedNext, []))
            throw Stop(code: Code.stateNotCompletelySpecifiedNext)
          }
          try check(state, action, from: index, current)
        }
        successor = nil
      }
      if !hasSuccessor && options.checksDeadlock {
        reporter.error(Code.deadlockReached)
        recordViolation(.deadlock, "deadlock")
        reportBehavior(to: index, then: nil)
        throw Stop(code: Code.deadlockReached)
      }
      outDegrees[entries.count - before, default: 0] += 1
    } catch let stop as Stop {
      outDegrees[seen.count - seenBefore, default: 0] += 1
      throw stop
    } catch {
      try failToExpand(index, successor, error)
      outDegrees[seen.count - seenBefore, default: 0] += 1
    }
  }

  // MARK: Initial states

  private var failedInitialState: State?
  private var initialCandidates = 0

  private func findInitialStates(forcesChecks: Bool = false) throws {
    let savedSessionLevel = checkSession.level
    checkSession.level = 0
    defer {
      checkSession.level = savedSessionLevel
      initialCandidates = generatedCount
    }
    try evaluator.forEachInitialState(
      specification.initial, variableCount: specification.module.variables.count
    ) { state in
      if self.generatedCount > 1, self.generatedCount.nonzeroBitCount == 1 {
        self.reporter.report(
          Code.computingInitProgress, .none, [String(self.generatedCount)])
      }
      self.generatedCount += 1
      if let coverage = self.coverage, let action = self.specification.initial.first,
        let node = self.coverageNode(.initial, action.expression)
      {
        coverage.tree.add(primary: 1, to: node)
      }
      self.failedInitialState = state
      try self.addInitialState(state, forcesChecks: forcesChecks)
      self.failedInitialState = nil
      return true
    }
  }

  private func addInitialState(_ state: State, forcesChecks: Bool) throws {
    let savedSessionLevel = checkSession.level
    checkSession.level = 1
    defer { checkSession.level = savedSessionLevel }
    checkSession.traceView = TraceView(checker: self, base: nil, pending: state)
    guard state.isComplete else {
      reporter.error(
        Code.initialState, ["current state is not a legal state", describe(state)])
      recordFailure(Code.initialState, "current state is not a legal state")
      throw Stop(code: Code.initialState)
    }
    var isSeen = false
    if try isInModel(state) {
      let fingerprint: UInt64
      do {
        fingerprint = try specification.fingerprint(
          of: state, polynomialIndex: options.fingerprintPolynomial, stateLevel: 1)
      } catch {
        if evaluator.isTracing { throw error }
        throw FingerprintFailure(error: error)
      }
      isSeen = seen[fingerprint] != nil
      if !isSeen {
        for (possibleIndex, (_, action)) in specification.possibleChecks.enumerated()
        where specification.isStateLevel(action) {
          if try evaluator.withOwnTrace({ try holds(action, state) }) {
            possibleCounts[possibleIndex] += 1
          }
        }
        seen[fingerprint] = entries.count
        let index = entries.count
        entries.append(
          Entry(state: state, predecessor: nil, action: nil, level: 1, fingerprint: fingerprint))
        initialCount += 1
        if liveChecker != nil {
          transitions.append([])
          liveSuccessorLists.append(LiveSuccessorList([]))
        }
        if let liveChecker {
          if let position = livePendingPositions.removeValue(forKey: fingerprint) {
            liveChecker.storeState(-2 - position, index)
          }
          do {
            try liveChecker.addInitialState(index, state)
          } catch let evaluation as EvaluationError {
            if evaluation.code == Code.general {
              reporter.error(
                Code.initialState, [evaluation.message, describe(state)])
            } else {
              reporter.error(Code.initialState, ["", describe(state)])
              reporter.report(evaluation.code, .none, evaluation.parameters ?? [])
            }
            level = 1
            recordEvaluationFailure(evaluation)
            let exitCode =
              evaluation.code == Code.configUndefinedOrNoOperator ? evaluation.code : 255
            if exitCode == 255 { reportSummary() }
            throw Stop(code: exitCode)
          }
        }
        try stateWriter?.writeInitialState(graphState(state, fingerprint: fingerprint, level: 1))
      }
    }
    syncSession()
    guard !isSeen || forcesChecks else { return }
    let previousLevel = checkSession.tlcLevel
    checkSession.tlcLevel = 1
    defer { checkSession.tlcLevel = previousLevel }
    for (name, action) in specification.invariants where try !holds(action, state) {
      reporter.error(Code.invariantViolatedInitial, [name, describe(state)])
      recordViolation(.invariantViolation, name)
      writeTraceExports([(state, nil)])
      lastTrace = [(state, nil)]
      syncOutcome()
      writeTraceBinaryOutput()
      if !options.continuesAfterViolation { throw Stop(code: Code.invariantViolatedInitial) }
      continuedViolation = continuedViolation ?? Code.invariantViolatedInitial
    }
    for (name, action) in specification.impliedInitials where try !holds(action, state) {
      reporter.error(Code.propertyViolatedInitial, [name, describe(state)])
      recordViolation(.propertyViolation, name)
      throw Stop(code: Code.propertyViolatedInitial)
    }
  }

  private func reportInitialFailure(_ error: Error) -> Int {
    recordEvaluationFailure(error)
    if lastTrace.isEmpty, let state = failedInitialState {
      lastTrace = [(state, nil)]
      syncOutcome()
    }
    if let traceError = error as? TraceReplayLoadError {
      let attempted: String
      if let detail = traceError.detail {
        attempted = detail
      } else {
        attempted = reporter.format(
          Code.moduleValueJavaMethodOverride,
          [
            "public static tlc2.value.IValue tlc2.module.Json.deserialize(tlc2.value.impl.StringValue) throws java.io.IOException",
            "\(traceError.path) (\(traceError.reason))",
          ])
      }
      reporter.error(
        Code.initialState, ["", failedInitialState.map { describe($0) } ?? ""])
      if traceError.detail != nil {
        reporter.error(Code.general, [attempted])
      } else {
        reporter.report(
          Code.moduleValueJavaMethodOverride, .none,
          [
            "public static tlc2.value.IValue tlc2.module.Json.deserialize(tlc2.value.impl.StringValue) throws java.io.IOException",
            "\(traceError.path) (\(traceError.reason))",
          ])
      }
      let initialLocation = specification.initial.first?.expression.location
      let firstLine =
        initialLocation.map { "0. \($0.stackDescription)\n" } ?? ""
      let nested =
        firstLine
        + "1. Line 41, column 5 to line 66, column 60 in _JsonTrace\n"
        + "2. Line 59, column 8 to line 66, column 60 in _JsonTrace\n"
        + "3. Line 59, column 8 to line 59, column 29 in _JsonTrace\n"
        + "4. Line 59, column 18 to line 59, column 29 in _JsonTrace\n"
        + "5. Line 59, column 25 to line 59, column 29 in _JsonTrace\n"
        + "6. Line 49, column 18 to line 49, column 58 in _JsonTrace\n"
        + "7. Line 49, column 18 to line 49, column 49 in _JsonTrace\n"
        + (traceError.detail == nil
          ? "8. Line 49, column 18 to line 49, column 31 in _JsonTrace\n"
            + "9. Line 26, column 25 to line 26, column 60 in _JsonTrace\n"
          : "")
      reporter.error(Code.nestedExpression, [nested])
      generatedCount = 1
      level = 1
      reportSummary()
      return Code.nestedExpression
    }
    if let evaluation = error as? EvaluationError, evaluation.isFingerprint {
      if let state = failedInitialState, !evaluation.isFromModule {
        reporter.error(Code.initialState, [Self.describe(evaluation), describe(state)])
      } else if evaluation.isFromModule {
        reporter.error(Code.general)
        reporter.report(evaluation.code, .none, evaluation.parameters ?? [])
      } else {
        reporter.error(Code.general, [Self.describe(evaluation)])
      }
      evaluator.isTracing = true
      var reason = Self.describe(evaluation)
      do {
        try findInitialStates(forcesChecks: true)
      } catch let retraced as EvaluationError {
        reason = retraced.message
      } catch {}
      reportFingerprintTrace(reason, sources: evaluation.fingerprintSources)
      evaluator.isTracing = false
      generatedCount = 0
      reportSummary()
      return Code.fingerprintException
    }
    if let fingerprint = error as? FingerprintFailure {
      let underlying = fingerprint.error
      if let evaluation = underlying as? EvaluationError, !evaluation.isFromModule,
        evaluation.fingerprintSources.isEmpty
      {
        reporter.error(
          Code.general,
          [
            """
            TLC threw an unexpected exception.
            This was probably caused by an error in the spec or model.
            See the User Output or TLC Console for clues to what happened.
            The exception was a java.lang.RuntimeException
            : \(evaluation.message)
            """
          ])
        return Code.general
      }
      if let evaluation = underlying as? EvaluationError, evaluation.isStateNormalization {
        reporter.error(
          Code.general,
          [
            """
            TLC threw an unexpected exception.
            This was probably caused by an error in the spec or model.
            See the User Output or TLC Console for clues to what happened.
            The exception was a java.lang.RuntimeException
            : \(evaluation.message)
            """
          ])
        return Code.general
      }
      if let evaluation = underlying as? EvaluationError, evaluation.isFromModule {
        if evaluation.code == Code.moduleDivisionByZero {
          reporter.error(
            Code.general,
            [reporter.formatNested(evaluation.code, .none, evaluation.parameters ?? [])])
        } else {
          reporter.error(
            Code.initialState, ["", failedInitialState.map { describe($0) } ?? ""])
          reporter.report(evaluation.code, .none, evaluation.parameters ?? [])
        }
      } else if let state = failedInitialState {
        reporter.error(Code.initialState, [Self.describe(underlying), describe(state)])
      } else {
        reporter.error(Code.general, [Self.describe(underlying)])
      }
      evaluator.isTracing = true
      var reason = Self.describe(underlying)
      do {
        try findInitialStates(forcesChecks: true)
      } catch let retraced as EvaluationError {
        reason = retraced.message
      } catch {}
      if specification.view == nil {
        reportTrace(firstOnly: true)
      } else {
        var previous: Location?
        var lines: [String] = []
        for location in specification.initial.map(\.expression.location) where location != previous {
          lines.append("\(lines.count). \(location.stackDescription)\n")
          previous = location
        }
        reporter.error(Code.nestedExpression, [lines.joined() + "\n"])
      }
      evaluator.isTracing = false
      generatedCount = 1
      level = 1
      reportSummary()
      return Code.nestedExpression
    }
    if let evaluation = error as? EvaluationError, evaluation.isFromModule {
      reporter.error(
        Code.general,
        [reporter.formatNested(evaluation.code, .none, evaluation.parameters ?? [])])
    } else if let state = failedInitialState {
      reporter.error(Code.initialState, [Self.describe(error), describe(state)])
    } else {
      reporter.error(Code.general, [Self.describe(error)])
    }
    if let warning = reporter.takePendingEvaluationWarning() { reporter.line(warning) }
    generatedCount = 0
    evaluator.isTracing = true
    let stackOverflow = !(error is EvaluationError)
    do { try findInitialStates(forcesChecks: true) } catch {
      let noTrace = (error as? EvaluationError)?.message == SetBound.message
      reportTrace(empty: stackOverflow || noTrace)
    }
    evaluator.isTracing = false
    if stackOverflow, !entries.isEmpty { generatedCount += 1 }
    reportSummary()
    return Code.nestedExpression
  }

  private func reportTrace(empty: Bool = false, firstOnly: Bool = false) {
    var previous: Location?
    var lines: [String] = []
    if !empty {
      for location in evaluator.reportedTrace where location != previous {
        lines.append("\(lines.count). \(location.stackDescription)\n")
        previous = location
        if firstOnly { break }
      }
    }
    reporter.error(
      Code.nestedExpression,
      [lines.isEmpty ? "    The error call stack is empty.\n" : lines.joined() + "\n"])
  }

  // MARK: Parallel hooks

  var parallelSearchFactory: (() throws -> Specification)? { makeWorkerSpecification }
  var parallelSearchWorkers: Int { options.workers }
  var parallelSearchEligible: Bool {
    options.workers > 1 && makeWorkerSpecification != nil && specification.impliedTemporals.isEmpty
      && specification.temporals.isEmpty && specification.postconditions.isEmpty
      && specification.possibleChecks.isEmpty && options.coverage == nil && options.dumpPath == nil
      && !options.isSimulation && options.traceExports.isEmpty
  }

  // MARK: Successors

  private func expand(_ index: Int) throws {
    var successor: (State, Action)?
    do {
      try expand(index, isRepeat: false) { successor = $0 }
      if liveChecker != nil, transitions[index].isEmpty {
        transitions[index].append(LiveStep(index, nil))
      }
    } catch let stop as Stop {
      throw stop
    } catch {
      try failToExpand(index, successor, error)
    }
  }

  private func expand(
    _ index: Int, isRepeat: Bool, _ track: @escaping ((State, Action)?) -> Void
  ) throws {
    let current = entries[index]
    checkSession.level = current.level
    checkSession.traceView = TraceView(checker: self, base: index, pending: nil)
    syncSession()
    var hasSuccessor = false
    for action in specification.actions {
      try evaluator.forEachSuccessor(of: current.state, action) { state in
        hasSuccessor = true
        if !isRepeat { self.generatedCount += 1 }
        if let coverage = self.coverage, let node = self.coverageNode(.next, action.expression) {
          coverage.tree.add(primary: 1, to: node)
        }
        track((state, action))
        guard state.isComplete else {
          self.reportIncomplete(state, action)
          self.reportBehavior(to: index, then: (state, action))
          self.recordFailure(
            Code.stateNotCompletelySpecifiedNext,
            self.reporter.format(Code.stateNotCompletelySpecifiedNext, []))
          throw Stop(code: Code.stateNotCompletelySpecifiedNext)
        }
        do {
          try self.check(state, action, from: index, current)
        } catch let failure as FingerprintFailure {
          if !isRepeat, self.specification.view == nil { self.generatedCount -= 1 }
          throw failure
        }
        return true
      }
      track(nil)
    }
    if !hasSuccessor && options.checksDeadlock {
      reporter.error(Code.deadlockReached)
      reportBehavior(to: index, then: nil)
      if liveChecker == nil { throw Stop(code: Code.deadlockReached) }
      pendingDeadlock = true
    }
  }

  private func check(_ state: State, _ action: Action, from index: Int, _ current: Entry) throws {
    checkSession.level = current.level
    if let liveChecker, liveChecker.isTakingSteps {
      try liveChecker.takeStep(current.state, state, action)
    }
    checkSession.traceView = TraceView(checker: self, base: index, pending: state)
    var isUnseen = true
    var excludedConstraints: [String] = []
    checkSession.level = current.level + 1
    let inModel = try evaluator.withOwnTrace {
      var model = try isInModel(state, level: current.level + 1)
      checkSession.level = current.level
      if !model && options.dumpDotConstrained {
        for definition in specification.constraints
        where try !holds(Action(definition.body, nil, definition), state) {
          excludedConstraints.append(constraintLabel(definition))
        }
      }
      guard model else { return false }
      let previousAction = checkSession.currentAction
      checkSession.currentAction = action
      defer { checkSession.currentAction = previousAction }
      for definition in specification.actionConstraints {
        if let coverage, let node = coverageNode(.constraint, definition.body) {
          coverage.tree.add(secondary: 1, to: node)
        }
        if try !holds(Action(definition.body, nil, definition), current.state, state) {
          model = false
          if options.dumpDotConstrained {
            for constraint in specification.actionConstraints
            where try !holds(Action(constraint.body, nil, constraint), current.state, state) {
              excludedConstraints.append(constraintLabel(constraint))
            }
          }
          break
        }
      }
      return model
    }
    var newIndex: Int?
    var targetIndex: Int?
    var successorFingerprint: UInt64?
    if !inModel && options.dumpDotConstrained, !excludedConstraints.isEmpty, stateWriter != nil {
      let fingerprint = try specification.fingerprint(
        of: state, polynomialIndex: options.fingerprintPolynomial)
      let source = graphState(current.state, fingerprint: current.fingerprint, level: current.level)
      let excluded = graphState(state, fingerprint: fingerprint, level: current.level + 1)
      for constraint in excludedConstraints {
        try stateWriter?.writeConstrained(
          source, excluded, action: GraphAction(action), constraint: constraint)
      }
    }
    if inModel {
      let fingerprint: UInt64
      do {
        fingerprint = try specification.fingerprint(
          of: state, polynomialIndex: options.fingerprintPolynomial,
          stateLevel: current.level + 1)
      } catch {
        if evaluator.isTracing { throw error }
        throw FingerprintFailure(error: error)
      }
      successorFingerprint = fingerprint
      isUnseen = seen[fingerprint] == nil
      if isUnseen {
        newIndex = entries.count
        seen[fingerprint] = newIndex
      }
      targetIndex = seen[fingerprint]
      if !transitions.isEmpty, let target = targetIndex {
        transitions[index].append(LiveStep(target, action, nextState: state))
      }
      if liveChecker != nil, let target = targetIndex {
        liveSuccessorLists[index].items.append(
          LiveSuccessor(index: target, state: state, action: action))
      }
      if let fingerprintValue = successorFingerprint {
        try stateWriter?.writeSuccessor(
          graphState(current.state, fingerprint: current.fingerprint, level: current.level),
          graphState(state, fingerprint: fingerprintValue, level: current.level + 1),
          isSeen: !isUnseen, action: GraphAction(action))
      }
    }
    if inModel {
      for (possibleIndex, (_, possible)) in specification.possibleChecks.enumerated() {
        if specification.isStateLevel(possible) {
          if try evaluator.withOwnTrace({ try holds(possible, state) }) {
            possibleCounts[possibleIndex] += 1
          }
        } else if try evaluator.withOwnTrace({ try holds(possible, current.state, state) }) {
          possibleCounts[possibleIndex] += 1
        }
      }
    }
    if inModel && isUnseen {
      level = max(level, current.level + 1)
      if let coverage = coverage, let node = coverageNode(.next, action.expression) {
        coverage.tree.add(secondary: 1, to: node)
      }
    }
    syncSession()
    if isUnseen {
      let previousLevel = checkSession.tlcLevel
      checkSession.tlcLevel = Int32(current.level + 1)
      defer { checkSession.tlcLevel = previousLevel }
      checkSession.level = current.level + 1
      checkSession.traceView = TraceView(checker: self, base: index, pending: state)
      try check(
        specification.invariants, state, nil, action, from: index,
        violation: Code.invariantViolatedBehavior, failure: Code.invariantEvaluationFailed)
      checkSession.level = current.level
      checkSession.traceView = TraceView(checker: self, base: index, pending: nil)
    }
    try check(
      specification.impliedActions, current.state, state, action, from: index,
      violation: Code.actionPropertyViolatedBehavior, failure: Code.actionPropertyEvaluationFailed)
    if newIndex != nil {
      let added = entries.count
      if let coverage = coverage {
        coverage.variables.record(
          state, parent: current.state, variables: specification.module.variables)
      }
      entries.append(
        Entry(
          state: state, predecessor: index, action: action, level: current.level + 1,
          fingerprint: successorFingerprint ?? 0))
      if liveChecker != nil {
        transitions.append([])
        liveSuccessorLists.append(LiveSuccessorList([]))
        if let targetFingerprint = successorFingerprint,
          let position = livePendingPositions.removeValue(forKey: targetFingerprint)
        {
          liveChecker?.storeState(-2 - position, newIndex ?? (entries.count - 1))
        }
      }
    }
  }

  private func constraintLabel(_ definition: OperatorDefinition) -> String {
    let location = definition.body.location
    return location == .unknown ? definition.name : location.description
  }

  private func graphRecord(for state: State) -> GraphRecord {
    specification.module.variables.map { ($0.name, state[$0]) }
  }

  private func graphAlias(for state: State) -> GraphRecord? {
    guard let alias = specification.alias,
      let value = try? evaluator.evaluate(alias.body, nil, state, nil, []),
      let record = try? value.toRecord()
    else { return nil }
    record.normalize()
    guard !record.names.isEmpty else { return nil }
    return zip(record.names, record.values).map { ($0.text, $1) }
  }

  private func graphState(_ state: State, fingerprint: UInt64, level: Int) -> GraphState {
    GraphState(
      level: level, getFingerprint: { fingerprint },
      getRecord: { self.graphRecord(for: state) },
      getAlias: { self.graphAlias(for: state) })
  }

  private func statusFor(_ code: Int) -> CheckStatus {
    switch code {
    case Code.invariantViolatedBehavior, Code.invariantViolatedInitial: return .invariantViolation
    case Code.temporalPropertyViolated: return .livenessViolation
    case Code.deadlockReached: return .deadlock
    case Code.assumptionFalse: return .assumptionViolation
    case Code.postconditionFalse: return .postconditionViolation
    default: return .propertyViolation
    }
  }

  private func check(
    _ checks: [Specification.Check], _ state: State, _ next: State?, _ action: Action,
    from index: Int, violation: Int, failure: Int
  ) throws {
    for (name, formula) in checks {
      let successor = (next ?? state, action)
      do {
        guard try !evaluator.withOwnTrace({ try holds(formula, state, next) }) else { continue }
      } catch {
        if evaluator.isTracing { throw error }
        if !(error is EvaluationError) {
          reporter.error(Code.systemStackOverflow, [])
          reportBehavior(to: index, then: nil)
          throw Stop(code: Code.systemStackOverflow)
        }
        reporter.error(failure, [name, Self.describe(error)])
        recordFailure(failure, Self.describe(error))
        reportBehavior(to: index, then: successor)
        try retrace(index, fallback: failure)
      }
      reporter.error(violation, [name])
      recordViolation(statusFor(violation), name)
      reportBehavior(to: index, then: successor)
      if options.continuesAfterViolation {
        continuedViolation = continuedViolation ?? violation
        return
      }
      throw Stop(code: violation)
    }
  }

  private func failToExpand(_ index: Int, _ successor: (State, Action)?, _ error: Error) throws {
    let fingerprint =
      error as? FingerprintFailure
      ?? ((error as? EvaluationError)?.isFingerprint == true
        ? FingerprintFailure(error: error) : nil)
    if let fingerprint {
      try reportFingerprintFailure(fingerprint.error, index: index, then: successor)
    }
    guard let error = error as? EvaluationError else {
      reporter.error(Code.systemStackOverflow, [])
      reportBehavior(to: index, then: nil)
      recordFailure(Code.systemStackOverflow, Self.describe(error))
      throw Stop(code: Code.systemStackOverflow)
    }
    if error.isFromModule || error.isCodedEvaluator {
      reporter.error(error.code, error.parameters ?? [])
    } else {
      reporter.error(
        Code.general,
        [
          """
          TLC threw an unexpected exception.
          This was probably caused by an error in the spec or model.
          See the User Output or TLC Console for clues to what happened.
          The exception was a \(error.message == SetBound.message ? "util.WrongInvocationException" : "java.lang.RuntimeException")
          : \(error.message)
          """
        ])
    }
    reportBehavior(to: index, then: successor, replayInitialBefore: false)
    recordEvaluationFailure(error)
    if !specification.postconditions.isEmpty {
      _ = checkPostconditions()
    }
    try retrace(
      index, fallback: error.isFromModule ? error.code : Code.general,
      nextPhase: true)
  }

  private func reportFingerprintFailure(
    _ error: Error, index: Int, then successor: (State, Action)?
  ) throws -> Never {
    recordEvaluationFailure(error)
    let evaluation = error as? EvaluationError
    if let evaluation,
      evaluation.message.hasPrefix("TLC has found a state in which the value of a variable contains")
    {
      let text = """
        TLC threw an unexpected exception.
        This was probably caused by an error in the spec or model.
        See the User Output or TLC Console for clues to what happened.
        The exception was a java.lang.RuntimeException
        : \(evaluation.message)
        """
      reporter.error(Code.general, [text])
      reportBehavior(to: index, then: nil)
      reporter.error(Code.general, [text])
      reporter.error(Code.nestedExpression, ["    The error call stack is empty.\n"])
      generatedCount += 1
      throw Stop(code: Code.fingerprintException)
    }
    if let evaluation, evaluation.isFromModule {
      reporter.error(evaluation.code, evaluation.parameters ?? [])
    } else if let evaluation, evaluation.isFingerprint {
      reporter.error(
        Code.general,
        [
          """
          TLC threw an unexpected exception.
          This was probably caused by an error in the spec or model.
          See the User Output or TLC Console for clues to what happened.
          The exception was a java.lang.RuntimeException
          : \(evaluation.message)
          """
        ])
    } else {
      reporter.error(Code.general, [Self.describe(error)])
    }
    reportBehavior(to: index, then: nil)
    if specification.view != nil, let evaluation, !evaluation.isStateNormalization {
      reporter.error(
        Code.general,
        [
          """
          TLC threw an unexpected exception.
          This was probably caused by an error in the spec or model.
          See the User Output or TLC Console for clues to what happened.
          The exception was a tlc2.tool.EvalException
          :
          """
        ])
      reporter.report(evaluation.code, .none, evaluation.parameters ?? [])
      reporter.error(Code.nestedExpression, ["    The error call stack is empty.\n"])
      throw Stop(code: Code.general)
    }
    evaluator.isTracing = true
    var reason = Self.describe(error)
    do {
      try expand(index, isRepeat: true) { _ in }
    } catch let retraced as EvaluationError {
      reason = retraced.message
    } catch let failure as FingerprintFailure {
      if let retraced = failure.error as? EvaluationError { reason = retraced.message }
    } catch {}
    reportFingerprintTrace(reason, sources: evaluation?.fingerprintSources ?? [])
    evaluator.isTracing = false
    throw Stop(code: Code.fingerprintException)
  }

  private func reportFingerprintTrace(_ reason: String, sources: [Location] = []) {
    if sources.count > 1 {
      var previous: Location?
      var lines: [String] = []
      for location in sources where location != previous {
        lines.append("\(lines.count)) \(location.description)\n")
        previous = location
      }
      reporter.error(Code.fingerprintException, [lines.reversed().joined(), reason])
      return
    }
    var previous: Location?
    var lines: [String] = []
    var locations = evaluator.reportedTrace
    locations.append(contentsOf: sources)
    for location in locations where location != previous {
      lines.append("\(lines.count). \(location.stackDescription)\n")
      previous = location
    }
    reporter.error(
      Code.fingerprintException,
      [lines.isEmpty ? "    The error call stack is empty.\n" : lines.joined() + "\n", reason])
  }

  /// Expands a state again to report the expressions around its error.
  private func retrace(_ index: Int, fallback: Int, nextPhase: Bool = false) throws -> Never {
    evaluator.isTracing = true
    defer { evaluator.isTracing = false }
    do {
      try expand(index, isRepeat: true) { _ in }
    } catch let error as EvaluationError {
      reportTrace(empty: error.message == SetBound.message)
      if nextPhase, error.isFromModule, error.isCodedEvaluator,
        error.code == Code.moduleCompareValue, error.isAnyCompare,
        !error.fromSetNormalization
      {
        throw Stop(code: Code.general)
      }
      throw Stop(
        code: error.isCodedEvaluator
          ? Code.nestedExpression : error.isFromModule ? error.code : Code.nestedExpression)
    }
    throw Stop(code: fallback)
  }

  // MARK: Output


  private func reportLiveFailure(_ error: Error, index: Int) -> Int {
    recordEvaluationFailure(error)
    var previous: Location?
    var locations: [Location] = []
    for location in evaluator.reportedTrace where location != previous {
      locations.append(location)
      previous = location
    }
    var lines: [String] = []
    for location in locations {
      lines.append("\(lines.count). \(location.stackDescription)")
    }
    evaluator.isTracing = false
    if !lines.isEmpty {
      reporter.error(Code.nestedExpression, [lines.joined(separator: "\n")])
    }
    let header =
      "TLC threw an unexpected exception.\n"
      + "This was probably caused by an error in the spec or model.\n"
      + "See the User Output or TLC Console for clues to what happened.\n"
      + "The exception was a java.lang.RuntimeException\n"
    if let evaluation = error as? EvaluationError, evaluation.code != Code.general {
      reporter.error(Code.general, [header + ":"])
      if evaluation.code == Code.configUndefinedOrNoOperator,
        let start = evaluation.message.range(of: "identifier "),
        let end = evaluation.message.range(of: " is either undefined", range: start.upperBound..<evaluation.message.endIndex)
      {
        let variable = String(evaluation.message[start.upperBound..<end.lowerBound])
        func primes(_ expression: Expression, _ name: String) -> Bool {
          if expression.operation == .prime, let inner = expression.arguments.first,
            inner.symbol?.name == name || inner.parts.first?.name == name || inner.text == name
          {
            return true
          }
          return expression.arguments.contains { primes($0, name) }
        }
        let actions = (specification.temporals + specification.impliedTemporals).flatMap {
          $0.action.expression.arguments
        }
        if actions.contains(where: { primes($0, variable) }) {
          reporter.report(evaluation.code, .none, evaluation.parameters ?? [])
        } else {
          reporter.report(Code.stateNotCompletelySpecifiedLive, .none, [variable])
        }
      } else {
        reporter.report(evaluation.code, .none, evaluation.parameters ?? [])
      }
    } else {
      reporter.error(Code.general, [header + ": " + Self.describe(error)])
    }
    reportBehavior(to: index, then: nil)
    reportSummary(reportsOutdegree: true)
    return 255
  }

  private func reportLiveError(_ error: Error) -> Int {
    if let error = error as? EvaluationError,
      error.message == "Maximum liveness expansion depth exceeded"
    {
      reporter.error(Code.systemStackOverflow)
      recordFailure(Code.systemStackOverflow, Self.describe(error))
      return Code.systemStackOverflow
    }
    if let error = error as? ConfigError {
      reporter.error(error.code, error.parameters)
      recordEvaluationFailure(error)
      return error.code
    }
    if let error = error as? EvaluationError, error.code != Code.general {
      reporter.error(error.code, error.parameters ?? [])
      recordEvaluationFailure(error)
      return error.code
    }
    reporter.error(Code.general, [Self.describe(error)])
    recordEvaluationFailure(error)
    return Code.general
  }


  private func makeLiveChecker(
    properties: [LiveTemporalProperty], temporals: [LiveTemporalProperty]
  ) throws -> LiveLivenessChecker {
    try LiveLivenessChecker(
      properties: properties, temporals: temporals, spec: specification,
      createWriter: livenessDump.map { dump in
        { isTableau in try dump.createWriter(isTableau: isTableau) }
      },
      getGraphState: { index, state, level in
        let fingerprint =
          index >= 0 && index < self.entries.count
          ? self.entries[index].fingerprint
          : (try? state.getFingerprint()) ?? 0
        return self.graphState(state, fingerprint: fingerprint, level: level)
      },
      getFingerprint: { successor in
        if successor.index >= 0 && successor.index < self.entries.count {
          return self.entries[successor.index].fingerprint
        }
        return try self.specification.fingerprint(
          of: successor.state, polynomialIndex: self.options.fingerprintPolynomial)
      },
      getLevel: { index in
        index >= 0 && index < self.entries.count ? self.entries[index].level : 1
      },
      forEachActionSuccessors: { source, onSuccessors in
        try self.forEachLiveActionSuccessor(source, onSuccessors)
      },
      actions: specification.actions)
  }

  private func livePendingIndex(_ fingerprint: UInt64) -> Int {
    if let existing = livePendingPositions[fingerprint] { return -2 - existing }
    let position = livePendingFingerprints.count
    livePendingFingerprints.append(fingerprint)
    livePendingPositions[fingerprint] = position
    return -2 - position
  }

  private func forEachLiveActionSuccessor(
    _ source: LiveSource, _ onSuccessors: ([LiveSuccessor]) throws -> Void
  ) throws {
    let state = source.state
    var generated: [LiveSuccessor] = []
    for action in specification.actions {
      try evaluator.forEachSuccessor(of: state, action) { successor in
        guard successor.isComplete else { return true }
        let inConstraints = try self.specification.constraints.allSatisfy { definition in
          try self.holds(Action(definition.body, nil, definition), successor)
        }
        guard inConstraints else { return true }
        let inActionConstraints = try self.specification.actionConstraints.allSatisfy {
          definition in
          try self.holds(Action(definition.body, nil, definition), state, successor)
        }
        guard inActionConstraints else { return true }
        let fingerprint = try self.specification.fingerprint(
          of: successor, polynomialIndex: self.options.fingerprintPolynomial,
          stateLevel: source.level + 1)
        let target = self.seen[fingerprint] ?? self.livePendingIndex(fingerprint)
        generated.append(LiveSuccessor(index: target, state: successor))
        return true
      }
    }
    for successor in generated { try onSuccessors([successor]) }
  }

  private func reconstructLivenessStates(_ sequence: [Int]) throws -> [State] {
    guard let first = sequence.first else { return [] }
    var result = [entries[first].state]
    guard sequence.count > 1 else { return result }
    for offset in 1..<sequence.count {
      let target = sequence[offset]
      if sequence[offset - 1] == target {
        result.append(result[offset - 1])
        continue
      }
      let targetFingerprint = entries[target].fingerprint
      var found: State?
      for action in specification.actions {
        try evaluator.forEachSuccessor(of: result[offset - 1], action) { next in
          let fp = try? self.specification.fingerprint(
            of: next, polynomialIndex: self.options.fingerprintPolynomial)
          if fp == targetFingerprint {
            found = next
            return false
          }
          return true
        }
        if found != nil { break }
      }
      result.append(found ?? entries[target].state)
    }
    return result
  }

  private func isEventualProperty(_ property: LiveTemporalProperty) -> Bool {
    func containsEventually(_ expression: Expression, _ context: Context?, _ depth: Int) -> Bool {
      switch expression.operation {
      case .eventually, .leadsTo, .guarantees, .weakFairness, .strongFairness:
        return true
      case .apply:
        if depth < 32, let symbol = expression.symbol, symbol.kind != .parameter,
          case .symbol(let found) = specification.evaluator.lookup(symbol, context),
          let definition = found.definition, definition.builtin == nil, !definition.isRecursive
        {
          let bound = specification.evaluator.bindParameters(
            definition, expression.arguments, context)
          if containsEventually(definition.body, bound, depth + 1) { return true }
        }
      default:
        break
      }
      return expression.arguments.contains { containsEventually($0, context, depth + 1) }
    }
    return containsEventually(property.expression, property.context, 0)
  }

  private func checkLiveness() throws -> Int {
    guard let liveChecker else { return 0 }
    if pendingDeadlock, liveChecker.properties.allSatisfy(isEventualProperty) { return 0 }
    let branches = liveChecker.branches
    let safetyLike = pendingDeadlock
    let prefix = branches > 1 ? "\(branches) branches of " : ""
    let start = Date()
    if !safetyLike {
      reporter.report(
        Code.progressStats, .none,
        [
          String(max(level, 1)), String(generatedCount), String(seen.count),
          String(max(entries.count - position, 0)),
        ])
      reporter.report(Code.checkingTemporalProperties, .none, ["complete", String(entries.count * branches), prefix])
    }
    defer {
      if !safetyLike {
        reporter.report(Code.checkingTemporalPropertiesEnd, .none, ["\(Int(-start.timeIntervalSinceNow * 1000))ms"])
      }
    }
    guard let lasso = try withoutCoverage({
      try liveChecker.findViolation()
    }) else { return 0 }
    let sequence = lasso.prefix + lasso.cycle
    let sequenceStates = try reconstructLivenessStates(sequence)
    let names = try liveChecker.getViolatedProperties(
      states: sequenceStates, path: Array(sequence.indices), cycleStart: lasso.prefix.count)
    var path: [LiveStep] = []
    var full = sequence
    if !safetyLike, let first = lasso.cycle.first { full.append(first) }
    for (offset, stateIndex) in full.enumerated() {
      if offset == 0 {
        path.append(LiveStep(stateIndex, nil))
      } else {
        let previous = full[offset - 1]
        let step = offset == full.count - 1 && previous == stateIndex
          ? nil
          : transitions[previous].first(where: { $0.state == stateIndex && $0.action != nil })
        let rebuilt = offset < sequenceStates.count ? sequenceStates[offset]
          : (sequenceStates.last ?? entries[stateIndex].state)
        path.append(LiveStep(stateIndex, step?.action, nextState: rebuilt))
      }
    }
    let witness = TemporalWitness(names: names, path: path, loop: lasso.prefix.count)
    if safetyLike {
      reportTemporalWitness(witness, safetyLike: true)
      return Code.invariantViolatedBehavior
    }
    recordViolation(.livenessViolation, witness.names.first, loopStart: witness.loop)
    reporter.error(Code.temporalPropertyViolated, witness.names)
    reporter.error(Code.counterExample)
    var previousFields: [(String, Value)]?
    for (index, step) in witness.path.dropLast().enumerated() {
      let customLabel = swiftAsyncLabel(step.action)
      let label = customLabel.map { "<\($0)>" } ?? step.action.map { "<\($0.label)>" } ?? "<Initial predicate>"
      let previous = index > 0 ? (witness.path[index - 1].nextState ?? entries[witness.path[index - 1].state].state) : nil
      let state = step.nextState ?? entries[step.state].state
      let text: String
      if let trace = options.swiftAsyncTrace {
        text = swiftAsyncDescription(state, trace: trace)
      } else if specification.aliasName == nil {
        text = describe(state, previous: previous, diff: options.diffTrace)
      } else {
        do {
          let described = try describeChecked(
            state, previous: options.diffTrace ? previousFields : nil)
          previousFields = described.fields
          text = described.text
        } catch {
          reporter.error(Code.general, [Self.describe(error)])
          return Code.general
        }
      }
      reporter.report(Code.statePrint2, .state, [String(index + 1), label, text])
    }
    if let action = witness.path.last?.action {
      reporter.report(Code.backToState, reporter.isToolMode ? .state : .none, [String(witness.loop + 1), "<\(action.label)>"])
    } else if lasso.cycle.count > 1 {
      reporter.report(Code.backToState, reporter.isToolMode ? .state : .none, [String(witness.loop + 1)])
    } else {
      reporter.report(Code.statePrint3, .state, [String(witness.path.count)])
      if lasso.isCycleConstrained {
        if let specName {
          if specification.temporals.isEmpty,
            let definition = specification.module.definitions.first(where: { $0.name == specName })?.definition
          {
            reporter.warn(Code.configNoFairnessButLiveProperty, [specName, definition.location.description])
          }
        } else {
          reporter.warn(Code.configNoSpecButProperty, [])
        }
      }
    }
    if witness.path.count > 1 {
      lastTrace = Array(witness.path.dropLast()).map {
        (entries[$0.state].state, $0.action)
      }
      if let action = witness.path.last?.action, let last = lastTrace.last {
        counterexampleClosingAction = (
          from: last.0, to: entries[witness.path.last!.state].state, action: action
        )
      }
    }
    try? specification.resolvePostconditions()
    _ = checkPostconditions()
    return Code.temporalPropertyViolated
  }


  private func reportTemporalWitness(
    _ witness: TemporalWitness, safetyLike: Bool
  ) {
    reporter.error(Code.temporalPropertyViolated, witness.names)
    reporter.error(Code.counterExample)
    let steps = safetyLike ? witness.path : Array(witness.path.dropLast())
    lastTrace = steps.map { (entries[$0.state].state, $0.action) }
    recordViolation(
      safetyLike ? .invariantViolation : .livenessViolation, witness.names.first,
      loopStart: witness.loop)
    syncOutcome()
    writeTraceBinaryOutput()
    var previousFields: [(String, Value)]?
    for (index, step) in steps.enumerated() {
      let customLabel = swiftAsyncLabel(step.action)
      let label = customLabel.map { "<\($0)>" } ?? step.action.map { "<\($0.label)>" } ?? "<Initial predicate>"
      let previous = index > 0 ? entries[witness.path[index - 1].state].state : nil
      let state = entries[step.state].state
      let text: String
      if let trace = options.swiftAsyncTrace {
        text = swiftAsyncDescription(state, trace: trace)
      } else if specification.aliasName == nil {
        text = describe(state, previous: previous, diff: options.diffTrace)
      } else {
        do {
          let described = try describeChecked(
            state, previous: options.diffTrace ? previousFields : nil)
          previousFields = described.fields
          text = described.text
        } catch {
          reporter.error(Code.general, [Self.describe(error)])
          return
        }
      }
      reporter.report(Code.statePrint2, .state, [String(index + 1), label, text])
    }
  }

  private func reportIncomplete(_ state: State, _ action: Action) {
    let missing = specification.module.variables.filter { state[$0] == nil }.map(\.name)
    let verb = missing.count > 1 ? "s are" : " is"
    var parameters = [verb, missing.joined(separator: ", ")]
    if specification.actions.count > 1 {
      parameters.insert(action.name ?? action.definition?.name ?? "Action", at: 0)
    }
    reporter.error(Code.stateNotCompletelySpecifiedNext, parameters)
  }

  private func replayCoverage(_ steps: [(State, Action?)]) {
    guard let coverage, !steps.isEmpty else { return }
    if let initial = specification.initial.first {
      coverage.count(initial.expression)
      if let node = coverageNode(.initial, initial.expression) {
        coverage.tree.add(primary: 1, to: node)
      }
    }
    for index in steps.indices.dropFirst() {
      guard let action = steps[index].1 else { continue }
      let previous = steps[index - 1].0
      let state = steps[index].0
      _ = try? evaluator.evaluate(action.expression, action.context, previous, state, [])
      if let rhs = primedRightHandSide(action.expression) {
        _ = try? evaluator.evaluate(rhs, action.context, previous, nil, [])
      }
      if let node = coverageNode(.next, action.expression) {
        coverage.tree.add(primary: 2, to: node)
      }
    }
  }

  private func primedRightHandSide(_ expression: Expression) -> Expression? {
    switch expression.operation {
    case .label:
      return expression.arguments.first.flatMap(primedRightHandSide)
    case .equal:
      if expression.arguments.count == 2, expression.arguments[0].operation == .prime {
        return expression.arguments[1]
      }
    default:
      break
    }
    for argument in expression.arguments {
      if let rhs = primedRightHandSide(argument) { return rhs }
    }
    return expression.other.flatMap(primedRightHandSide)
  }

  private func reportBehavior(
    to index: Int, then successor: (State, Action)?, replayInitialBefore: Bool = true
  ) {
    var path: [Int] = []
    var current: Int? = index
    while let step = current {
      path.append(step)
      current = entries[step].predecessor
    }
    var steps = path.reversed().map { (entries[$0].state, entries[$0].action) }
    if let successor { steps.append((successor.0, successor.1)) }
    replayCoverage(steps)
    lastTrace = steps
    syncOutcome()
    if replayInitialBefore, initialCandidates <= 1 { replayInitial() }
    reporter.error(Code.behaviorUpToThisPoint)
    var previousFields: [(String, Value)]?
    var previousState: State?
    for (number, step) in steps.enumerated() {
      if number > 0, let action = step.1 {
        replayAction(action, from: steps[number - 1].0, to: step.0)
      }
      let customLabel = swiftAsyncLabel(step.1)
      let label = customLabel.map { "<\($0)>" } ?? step.1.map { "<\($0.label)>" } ?? "<Initial predicate>"
      let next = number + 1 < steps.count ? steps[number + 1].0 : step.0
      let savedLevel = evaluator.traceLevel
      let savedSessionLevel = checkSession.level
      let savedPrefix = evaluator.tracePrefix
      let savedVariables = evaluator.traceVariables
      evaluator.traceLevel = number + 1
      checkSession.level = number + 1
      evaluator.tracePrefix = steps.prefix(number + 1).map(\.0)
      evaluator.traceVariables = specification.module.variables
      defer {
        evaluator.traceLevel = savedLevel
        checkSession.level = savedSessionLevel
        evaluator.tracePrefix = savedPrefix
        evaluator.traceVariables = savedVariables
      }
      do {
        let text: String
        let isFinal = number + 1 == steps.count
        if let trace = options.swiftAsyncTrace {
          text = swiftAsyncDescription(step.0, trace: trace)
        } else if specification.aliasName == nil {
          text = describe(
            step.0, previous: previousState, diff: options.diffTrace && !isFinal)
        } else if steps.count == 1 {
          text = describeBase(step.0)
        } else {
          let described = try describeChecked(
            step.0, next, previous: isFinal ? nil : previousFields)
          previousFields = described.fields
          text = described.text
        }
        previousState = step.0
        reporter.report(
          Code.statePrint2, .state, [String(number + 1), label, text])
      } catch let error as AliasPrintError {
        reporter.error(Code.general, [error.message])
        return
      } catch {
        reporter.error(Code.general, [Self.describe(error)])
        return
      }
    }
    if steps.last?.0.isComplete != false {
      replayInitial()
      for number in steps.indices.dropFirst() {
        if let action = steps[number].1 {
          replayAction(action, from: steps[number - 1].0, to: steps[number].0)
        }
      }
    }
    writeTraceExports(steps)
    writeTraceBinaryOutput()
  }

  private func replayInitial() {
    guard let initial = specification.initial.first else { return }
    let saved = evaluator.isTracing
    let coverage = evaluator.coverage
    evaluator.isTracing = false
    evaluator.coverage = nil
    defer {
      evaluator.isTracing = saved
      evaluator.coverage = coverage
    }
    _ = try? evaluator.forEachInitialState(
      [initial], variableCount: specification.module.variables.count) { _ in true }
  }

  private func replayAction(_ action: Action, from previous: State, to state: State) {
    let saved = evaluator.isTracing
    let coverage = evaluator.coverage
    evaluator.isTracing = false
    evaluator.coverage = nil
    defer {
      evaluator.isTracing = saved
      evaluator.coverage = coverage
    }
    _ = try? evaluator.evaluate(action.expression, action.context, previous, state, [])
  }

  private func writeTraceExports(_ steps: [(State, Action?)]) {
    guard !options.traceExports.isEmpty else { return }
    let traceSteps = steps.map { TraceExportStep(state: $0.0, action: $0.1) }
    for request in options.traceExports {
      let format = request.format.lowercased()
      guard ["json", "dot", "tlc", "tla", "tlcplain", "tlctespec", "tlcaction", "cbor"].contains(
        format)
      else { continue }
      do {
        let export = TraceExport(
          module: specification.module, steps: traceSteps,
          fingerprintPolynomial: options.fingerprintPolynomial)
        let url = URL(fileURLWithPath: request.path)
        let parent = url.deletingLastPathComponent()
        if !parent.path.isEmpty {
          try FileManager.default.createDirectory(
            at: parent, withIntermediateDirectories: true)
        }
        if format == "tlc" {
          let value = try export.tlcValue()
          let raw = try ValueStream.serialize(
            value, variableNames: specification.module.variables.map(\.name),
            createPickleError: {
              EvaluationError(
                "TLC has found a state in which the value of a variable contains \($0.printed)")
            })
          let data = Data(try ValueStream.gzip(raw))
          try data.write(to: url, options: .atomic)
        } else if format == "cbor" {
          let data = Data(try CBORValueEncoder.encode(try export.tlcValue()))
          try data.write(to: url, options: .atomic)
        } else {
          let text: String
          switch format {
          case "json": text = try export.json()
          case "dot": text = try export.dot()
          case "tla": text = try export.tlaText(path: request.path)
          case "tlcplain": text = try export.tlcPlainText(path: request.path)
          case "tlctespec": text = try export.tlcTESpecText(path: request.path)
          default: text = try export.tlcActionText(path: request.path)
          }
          try text.write(to: url, atomically: true, encoding: .utf8)
        }
        reporter.line("\"CounterExample written: \(request.path)\"")
      } catch {
        reporter.error(Code.general, [Self.describe(error)])
      }
    }
  }

  private func javaFileReason(_ error: Error) -> String {
    var current = error as NSError
    if let underlying = current.userInfo[NSUnderlyingErrorKey] as? NSError {
      current = underlying
    }
    switch current.code {
    case 2:
      return "No such file or directory"
    case 13:
      return "Permission denied"
    case 20:
      return "Not a directory"
    case 21:
      return "Is a directory"
    default:
      return current.localizedDescription
    }
  }

  private func writeTraceBinaryOutput() {
    guard let traceFile = options.traceSpecFile, !lastTrace.isEmpty,
      let moduleName = options.traceSpecModule
    else { return }
    do {
      let data = try writeTraceBinary(
        steps: lastTrace, module: specification.module, moduleName: moduleName)
      try data.write(to: URL(fileURLWithPath: traceFile))
    } catch {
      let target = URL(fileURLWithPath: traceFile)
      let parent = target.deletingLastPathComponent()
      let reason: String
      let parentExists = FileManager.default.fileExists(atPath: parent.path)
      let isDirectory =
        (try? parent.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
      if parentExists && !isDirectory {
        reason = "Not a directory"
      } else if !parentExists {
        reason = "No such file or directory"
      } else {
        reason = javaFileReason(error)
      }
      reporter.error(
        Code.postconditionEvaluationError,
        [
          "_TLCTraceSilent",
          "line 28, col 5 to line 28, col 21 of module _TLCTrace",
          "\n",
        ])
      reporter.report(
        Code.moduleValueJavaMethodOverride,
        .none,
        [
          "public static final tlc2.value.IValue tlc2.module._TLCTrace.ioSerialize(tlc2.value.IValue,tlc2.value.impl.StringValue) throws java.io.IOException",
          "\(traceFile) (\(reason))",
        ])
    }
  }

  private func writeTraceSpecOutput() {
    guard let moduleName = options.traceSpecModule, let directory = options.traceSpecDirectory,
      let path = options.traceSpecPath
    else { return }
    let states: [[(String, String)]] = lastTrace.map { step in
      formatTraceSpecState(
        graphRecord(for: step.0).map { ($0.name, $0.value ?? .string("null")) })
    }
    guard
      let text = writeTraceSpec(
        TraceSpecInput(
          module: moduleName, specName: specification.module.name, states: states))
    else { return }
    let target = URL(fileURLWithPath: path)
    try? FileManager.default.createDirectory(
      at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
    do {
      try text.write(to: target, atomically: true, encoding: .utf8)
      reporter.deferReport(
        Code.teSpecGenerationComplete, .none,
        [options.traceSpecDisplayPath ?? path])
    } catch {
      let reason: String
      let parent = target.deletingLastPathComponent()
      let parentExists = FileManager.default.fileExists(atPath: parent.path)
      let isDirectory =
        (try? parent.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
      if parentExists && !isDirectory {
        reason = "Not a directory"
      } else if !parentExists {
        reason = "No such file or directory"
      } else {
        reason = javaFileReason(error)
      }
      reporter.deferReport(Code.teSpecGenerationError, .none, ["\(path) (\(reason))"])
    }
  }

  private func reportSuccess() {
    if outcome.violationName == nil && outcome.failure == nil {
      outcome.status = .success
    }
    reporter.report(
      Code.success, .none,
      Reporter.successParameters(
        distinct: entries.count, generated: generatedCount, fingerprints: Array(seen.keys)))
    reportCoverage()
    reportSummary()
    reportOutdegree()
  }

  private func reportOutdegree() {
    let degrees = outDegrees.keys.sorted()
    guard let minimum = degrees.first, let maximum = degrees.last else { return }
    let count = outDegrees.values.reduce(0, +)
    let total = outDegrees.reduce(0) { $0 + $1.key * $1.value }
    var cumulative = 0
    let percentile = degrees.first { degree in
      cumulative += outDegrees[degree, default: 0]
      return cumulative > count * 95 / 100
    } ?? maximum
    reporter.report(Code.stateGraphOutdegree, .none, [
      String(minimum), String((total + count / 2) / count), String(percentile), String(maximum),
    ])
  }

  private func reportCoverage() {
    guard let coverage else { return }
    let report = coverage.report(variableOrder: Array(specification.module.variables.indices))
    outcome.coverage = report
    CoverageOutputFormatter(timestamp: Reporter.timestamp).write(report, to: reporter)
  }

  private func reportSummary(reportsOutdegree: Bool = false) {
    reporter.report(
      Code.stats, .none,
      [String(generatedCount), String(seen.count), String(entries.count - position)])
    reporter.report(
      Code.searchDepth, .none, [String(generatedCount == 0 ? 0 : level)])
    syncOutcome()
    if reportsOutdegree { reportOutdegree() }
  }
}

public enum ModelChecker {
  private struct RuntimeInvariantError: Error {
    let detail: String
  }

  public static func reportConfigReadError(_ path: String, _ reporter: Reporter) -> Int32 {
    reporter.error(Code.cfgErrorReadingFile, [path, "File not found."])
    return ExitStatus.get(for: Code.cfgErrorReadingFile)
  }

  /// Checks a module and returns TLC's exit code.
  public static func run(
    module name: String, config: String, options: CheckOptions, reporter: Reporter,
    readModule: @escaping (String) -> String?
  ) -> Int32 {
    let savedSetBound = SetBound.value
    if let bound = options.maxSetSize { SetBound.value = Int(bound) }
    defer { SetBound.value = savedSetBound }
    let session = CheckSession(
      reporter: reporter, seed: options.seed, expandValues: !options.terse)
    session.userFile = options.userFile
    session.configWorker = Int32(max(1, options.workers))
    session.communityModulesOverrides = options.communityModulesOverrides
    session.tlcVersion = options.tlcVersion
    session.properties = options.systemProperties
    let start = Date()
    let status = runWithLargeStack(session: session) {
      check(name, config, options, reporter, readModule)
    }
    if options.sourcePath != nil {
      let elapsed = max(1, Int(Date().timeIntervalSince(start) * 1000))
      reporter.report(
        Code.finished, .none,
        [reporter.isToolMode ? "\(elapsed)ms" : Reporter.formatDuration(elapsed)])
    }
    reporter.flushDeferredReports()
    return status
  }

  private static func reportSanyParseError(
    _ message: String, _ name: String, _ reporter: Reporter, file: String? = nil,
    starting: Bool = false
  ) -> Int32 {
    let rootFile = file ?? name
    reporter.line(message)
    reporter.line("Fatal errors while parsing TLA+ spec in file \(rootFile)")
    reporter.line("In module \(name)")
    reporter.line("Could not parse module \(name) from file \(name).tla")
    reporter.line("*** Errors: 1")
    reporter.line("In module \(name)")
    reporter.line("Could not parse module \(name) from file \(name).tla")
    if starting { reporter.report(Code.starting) }
    reporter.error(Code.parsingFailed)
    return 150
  }

  private static func runtimeInvariantDefinitions(
    _ module: Module, _ expressions: [String], _ readModule: @escaping (String) -> String?
  ) throws -> [(name: String, definition: OperatorDefinition)] {
    guard !expressions.isEmpty else { return [] }
    var sources: [String: String] = [:]
    let runtimeLoader = ModuleLoader(
      readModule: { sources[$0] ?? readModule($0) ?? getSanyStandardModuleText($0) },
      diagnostics: nil)
    runtimeLoader.register(module)
    let stamp = Int64(Date().timeIntervalSince1970 * 1000)
    var definitions: [(name: String, definition: OperatorDefinition)] = []
    for (index, expression) in expressions.enumerated() {
      if let symbol = module.definitions.first(where: {
        $0.name == expression && $0.definition?.builtin == nil
      }), let definition = symbol.definition {
        definitions.append((expression, definition))
        continue
      }
      let id = stamp + Int64(index)
      let moduleName = "__DebuggerModule__\(id)"
      let name = "__DebuggerExpr__\(id)"
      let source = """
        ---- MODULE \(moduleName) ----
        EXTENDS \(module.name)

        \(name) == \(expression)
        ====
        """
      sources[moduleName] = source
      do {
        let synthetic = try runtimeLoader.load(moduleName)
        guard let symbol = synthetic.definitions.first(where: { $0.name == name }),
          let definition = symbol.definition
        else {
          throw RuntimeInvariantError(
            detail:
              "Unknown location\n\nSemantic error while parsing breakpoint expression \"\(expression)\"")
        }
        if definition.body.level == .temporal {
          throw RuntimeInvariantError(
            detail:
              "Unknown location\n\nDebug expressions must be action-level or below; actual level: \(Level.temporal.rawValue) (Temporal) while parsing breakpoint expression \"\(expression)\"")
        }
        definitions.append((name, definition))
      } catch let error as RuntimeInvariantError {
        throw error
      } catch is SyntaxError {
        throw RuntimeInvariantError(
          detail:
            "Syntax error while parsing breakpoint expression \"\(expression)\"")
      } catch is SanyParseFailure {
        throw RuntimeInvariantError(
          detail:
            "Syntax error while parsing breakpoint expression \"\(expression)\"")
      } catch let error as SemanticError {
        let reason = error.message.contains("Level error") ? "Level-checking error" : "Semantic error"
        throw RuntimeInvariantError(
          detail:
            "Unknown location\n\n\(reason) while parsing breakpoint expression \"\(expression)\"")
      } catch {
        throw RuntimeInvariantError(
          detail:
            "Unknown location\n\nSemantic error while parsing breakpoint expression \"\(expression)\"")
      }
    }
    return definitions
  }

  private static func check(
    _ name: String, _ config: String, _ options: CheckOptions, _ reporter: Reporter,
    _ readModule: @escaping (String) -> String?
  ) -> Int32 {
    var options = options
    let configText = config
    let reportsCommandLine = options.sourcePath != nil
    var didReportStarting = false
    func reportStartingIfNeeded() {
      guard reportsCommandLine, !didReportStarting else { return }
      didReportStarting = true
      reporter.report(Code.starting)
    }
    if reportsCommandLine {
      reporter.printWelcome()
      reporter.printStartupBanner(options)
    }
    do {
      var config = try Config.parse(config, allowAlias: options.tlcVersion != "1.7.4")
      if let checksDeadlock = config.checksDeadlock {
        options.checksDeadlock = options.checksDeadlock && checksDeadlock
      }
      var sources: [String: String] = [:]
      func loadSource(_ module: String) -> String? {
        if let cached = sources[module] { return cached }
        guard let text = readModule(module) else { return nil }
        sources[module] = text
        return text
      }
      let bundledRead: (String) -> String? =
        options.sourcePath == nil ? { StandardModules.read($0) } : { _ in nil }
      var lintMessages: [SanyMessage] = []
      let rootSource = loadSource(name)
      if let source = rootSource {
        do {
          _ = try parseModules(source)
        } catch is SyntaxParseError {
          if let parseError = getSanyParseError(source) {
            return reportSanyParseError(
              parseError, name, reporter, starting: reportsCommandLine)
          }
        } catch is SyntaxLexerError {
          if let parseError = getSanyParseError(source) {
            return reportSanyParseError(
              parseError, name, reporter, starting: reportsCommandLine)
          }
        }
      }
      var sanyWarningKeys: Set<String> = []
      func warningKey(_ location: String, _ message: String) -> String {
        "\(location)\n\(message.trimmingCharacters(in: .whitespacesAndNewlines))"
      }
      if let source = rootSource {
        do {
          let parsed = try PhaseTiming.measure("sany.parse") {
            try parseSanySpecification(source, loadModule: { module in
              loadSource(module) ?? getSanyStandardModuleText(module) ?? bundledRead(module)
                ?? Parser.extractModule(source: source, name: module)
            })
          }
          let generated = PhaseTiming.measure("sany.generate") {
            generateSanySpecification(parsed)
          }
          let unlintedModules: Set<String> = [
            "FiniteSets", "Sequences", "Bags", "Naturals", "Integers", "Reals", "RealTime",
            "Randomization", "TLC",
          ]
          lintMessages = generated.modules.filter { !unlintedModules.contains($0.name) }
            .flatMap(lintSanyModule)
          for warning in generated.messages where warning.isWarning {
            sanyWarningKeys.insert(
              warningKey(formatSanyLocation(warning.location), warning.text))
          }
          var repeatsImportedModuleErrors = !generated.messages.isEmpty
          for message in generated.messages where !message.isWarning {
            let module: String?
            switch message.location {
            case .location(let location): module = location.file
            case .module(let name): module = name
            case .unknown: module = nil
            }
            if module == nil || module == name || module == "" || module == "--TLA+ BUILTINS--"
              || message.text.lowercased().contains("conflict")
            {
              repeatsImportedModuleErrors = false
            }
          }
          let reported = reportSanyMessages(
            generated.messages, reporter, errorBlockRepeats: repeatsImportedModuleErrors ? 2 : 1)
          if reported { return 150 }
        } catch let error as SanyFatalError {
          reporter.line("Fatal errors while parsing TLA+ spec in file \(name)")
          if let location = error.location { reporter.line(location) }
          reporter.line(error.message)
          reporter.line("*** Errors: 1")
          if let location = error.location { reporter.line(location) }
          reporter.line(error.message)
          if reportsCommandLine { reportStartingIfNeeded() }
          reporter.error(Code.parsingFailed)
          return 150
        } catch {
        }
      }
      let loaderRead: (String) -> String? = { module in
        loadSource(module) ?? getSanyStandardModuleText(module) ?? bundledRead(module)
          ?? rootSource.flatMap { Parser.extractModule(source: $0, name: module) }
      }
      let diagnostics = Diagnostics()
      let loader = ModuleLoader(readModule: loaderRead, diagnostics: diagnostics)
      loader.addLintWarnings(lintMessages)
      let pluscal = PcalModuleValidator(reporter: reporter, rootName: name)
      var parsedModules: [String] = []
      var semanticModules: [String] = []
      loader.onSource = { pluscal.validate(moduleName: $0, source: $1) }
      loader.onParse = { parsedModules.append($0) }
      loader.onSemantic = { semanticModules.append($0) }
      let order = loaderRead(name).map { createTlcOrder(source: $0, loadModule: loaderRead) }
      order?.collectStringOrder(config: config) { _ = InternedString.get($0) }
      if reportsCommandLine && reporter.isToolMode { reporter.report(Code.sanyStart) }
      let module = try PhaseTiming.measure("loader.total") { try loader.load(name) }
      let circularPostcondition = options.postConditions.compactMap { target -> String? in
        let parts = target.split(separator: "!", maxSplits: 1).map(String.init)
        return parts.count == 2 ? parts[0] : nil
      }.first { $0 == name }
      let sourceDirectory = options.sourcePath.map {
        URL(fileURLWithPath: $0).deletingLastPathComponent()
      }
      func displayPath(_ moduleName: String) -> String {
        if moduleName == name, let sourcePath = options.sourcePath { return sourcePath }
        if let directory = sourceDirectory {
          let candidate = directory.appendingPathComponent(moduleName + ".tla").path
          if FileManager.default.fileExists(atPath: candidate) { return candidate }
        }
        return moduleName + ".tla"
      }
      if reportsCommandLine {
        for parsedModule in parsedModules {
          reporter.line("Parsing file \(displayPath(parsedModule))")
        }
      }
      if let circular = circularPostcondition {
        let dependency = "Circular dependency among .tla files; dependency cycle is:\n\n  \(circular).tla --> \(circular).tla"
        if reportsCommandLine {
          reporter.line("")
          reporter.line("Fatal errors while parsing TLA+ spec in file \(name)")
          reporter.line("")
          reporter.line("Unknown location")
          reporter.line("")
          reporter.line(dependency)
          reporter.line("*** Errors: 1")
          reporter.line("")
          reporter.line("Unknown location")
          reporter.line("")
          reporter.line(dependency)
          reporter.line("")
          reporter.line("")
          reportStartingIfNeeded()
        }
        reporter.error(Code.parsingFailed)
        return 150
      }
      if reportsCommandLine {
        for semanticModule in semanticModules {
          reporter.line("Semantic processing of module \(semanticModule)")
        }
        let unlintedModules: Set<String> = [
          "FiniteSets", "Sequences", "Bags", "Naturals", "Integers", "Reals", "RealTime",
          "Randomization", "TLC",
        ]
        for semanticModule in semanticModules where !unlintedModules.contains(semanticModule) {
          reporter.line("Linting of module \(semanticModule)")
        }
        if reporter.isToolMode { reporter.report(Code.sanyEnd) }
      }
      let lintWarnings = loader.lintWarnings.filter {
        !sanyWarningKeys.contains(warningKey($0.location.description, $0.message))
      }
      if !lintWarnings.isEmpty {
        if reporter.errorCodes.contains(4802) {
          if !reporter.suppressedCodes.contains(4802) {
            for warning in lintWarnings {
              reporter.line(
                "Warning treated as error: \(warning.location.description)\n\(warning.message)")
            }
          }
          reportStartingIfNeeded()
          reporter.error(Code.parsingFailed)
          return 150
        }
        if !reporter.suppressedCodes.contains(4802) {
          for warning in lintWarnings {
            reporter.line("\(warning.location.description)\n\(warning.message)")
          }
        }
      }
      for target in options.postConditions {
        let parts = target.split(separator: "!", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { continue }
        let extended = try loader.load(parts[0], importedIn: name)
        let existing = Set(module.symbols.map(\.name))
        for symbol in extended.symbols
        where symbol.kind == .definition && !existing.contains(symbol.name) {
          module.definitions.append(symbol)
        }
        module.dependencies[extended.name] = extended
      }
      pluscal.report()
      let runtimeWarnings = loader.warnings.filter {
        !sanyWarningKeys.contains(warningKey($0.location.description, $0.message))
      }
      let diagnosticWarnings = diagnostics.items.filter {
        $0.isWarning
          && !sanyWarningKeys.contains(warningKey($0.location.description, $0.message))
      }
      if !runtimeWarnings.isEmpty || !diagnosticWarnings.isEmpty {
        reporter.line("*** Warnings: \(runtimeWarnings.count + diagnosticWarnings.count)")
        for warning in runtimeWarnings {
          reporter.line(warning.location.description)
          reporter.line(warning.message)
        }
        for warning in diagnosticWarnings {
          reporter.line(warning.location.description)
          reporter.line(warning.message)
        }
      }
      if diagnostics.hasErrors {
        let errors = diagnostics.items.filter { !$0.isWarning }
        let repeatsForImportedModule = errors.contains {
          !$0.location.module.isEmpty && $0.location.module != name
            && !$0.location.module.hasPrefix("--")
        }
        let writeErrors = { (items: [Diagnostic]) in
          reporter.line("Semantic errors:")
          reporter.line("*** Errors: \(items.count)")
          for error in items {
            reporter.line(error.location.description)
            reporter.line(error.message)
          }
        }
        let firstModule = errors.first?.location.module ?? name
        let initialErrors = errors.filter {
          $0.location.module == firstModule || $0.location.module.hasPrefix("--")
        }
        writeErrors(initialErrors)
        if repeatsForImportedModule {
          writeErrors(errors)
          if initialErrors.count != errors.count { writeErrors(errors) }
        }
        reportStartingIfNeeded()
        reporter.error(Code.parsingFailed)
        return 150
      }
      reportStartingIfNeeded()
      let runtimeInvariants = try runtimeInvariantDefinitions(
        module, options.runtimeInvariants, readModule)
      let postconditionOperators = options.postConditions.compactMap { target -> (String, String)? in
        let parts = target.split(separator: "!", maxSplits: 1).map(String.init)
        return parts.count == 2 ? (parts[0], parts[1]) : nil
      }
      if options.isSimulation {
        reporter.suppressedCodes.insert(Code.featureUnsupportedLivenessSymmetry)
      }
      let specification = try PhaseTiming.measure("specification.init") {
        try Specification(
          module: module, config: config, runtimeInvariants: runtimeInvariants,
          postconditionOperators: postconditionOperators)
      }
      specification.tlcOrder = order
      if !options.isSimulation {
        var typedOutput = ""
        let typedBuffer = Reporter { typedOutput += $0 }
        typedBuffer.isToolMode = reporter.isToolMode
        typedBuffer.showsWarnings = reporter.showsWarnings
        typedBuffer.suppressedCodes = reporter.suppressedCodes
        if let typedCode = TypedTier.run(specification, options, typedBuffer) {
          reporter.append(typedOutput)
          return ExitStatus.get(for: typedCode)
        }
      }
      if options.isSimulation {
        var simulation = SimulationOptions(
          seed: options.seed, traceDepth: options.simulationDepth,
          traceLimit: Int(clamping: options.simulationTraceCount),
          aril: Int(clamping: options.simulationAril), checksDeadlock: options.checksDeadlock,
          continuesAfterViolation: options.continuesAfterViolation,
          behaviorFile: options.simulationFile,
          diffTrace: options.diffTrace, scheduler: options.simulationScheduler,
          actionStatistics: options.simulationActionStatistics, mode: options.simulationMode,
          coverage: options.coverage)
        for name in config.names["POSTCONDITION"] ?? [] {
          if let symbol = specification.module.symbols.first(where: { $0.name == name }),
            case .value = symbol.replacement
          {
            simulation.constantPostconditions.append(name)
          }
        }
        let simulator = Simulator(specification, simulation, reporter)
        let result = simulator.run()
        if result.errorCode != 0 {
          writeTraceSpecFile(
            states: result.trace.map(\.state), specification: specification, options: options,
            reporter: reporter)
        }
        let code = result.errorCode == 0 ? (simulator.periodicFailureCode ?? 0) : result.errorCode
        return ExitStatus.get(for: code)
      }
      if let tracePath = options.loadTracePath, let traceFormat = options.loadTraceFormat?.lowercased() {
        if traceFormat == "tlc" {
          specification.loadedTrace = try TraceReplay.load(path: tracePath)
        } else if traceFormat == "json" {
          specification.loadedTrace = try TraceReplay.loadJSON(path: tracePath)
        }
      }
      if let depth = options.depthFirstDepth {
        let temporalProperties = (specification.temporals + specification.impliedTemporals).filter {
          let operation = $0.action.expression.operation
          return operation != .strongFairness && operation != .weakFairness
        }
        let branches = temporalProperties.count
        if branches > 0 {
          let tautology = temporalProperties.contains { property in
            let expression = property.action.expression
            guard expression.operation == .implies, expression.arguments.count == 2 else {
              return false
            }
            let consequent = expression.arguments[1]
            return consequent.operation == .name
              && (consequent.text == "TRUE" || consequent.parts.first?.name == "TRUE")
          }
          if !tautology {
            reporter.report(Code.liveImplied, .none, [String(branches)])
          }
          reporter.error(
            Code.general,
            [
              "Depth-First Iterative Deepening mode does not support checking liveness properties (https://github.com/tlaplus/tlaplus/issues/548).  Please check liveness properties in Breadth-First-Search mode."
            ])
          return 255
        }
        return ExitStatus.get(
          for: DepthFirstChecker(specification, options, reporter, maxDepth: depth).run())
      }
      let makeWorkerSpecification: () throws -> Specification = {
        let diagnostics = Diagnostics()
        let loader = ModuleLoader(
          readModule: { readModule($0) ?? getSanyStandardModuleText($0) ?? bundledRead($0) },
          diagnostics: diagnostics)
        let workerModule = try loader.load(name)
        let workerConfig = try Config.parse(configText, allowAlias: options.tlcVersion != "1.7.4")
        return try Specification(module: workerModule, config: workerConfig)
      }
      if options.workers > 1 {
        var buffered = ""
        let buffering = Reporter { buffered += $0 }
        buffering.isToolMode = reporter.isToolMode
        buffering.showsWarnings = reporter.showsWarnings
        buffering.suppressedCodes = reporter.suppressedCodes
        let session = CheckSession.current
        let bufferSession = CheckSession(
          reporter: buffering, seed: options.seed, strings: session.strings)
        bufferSession.configWorker = Int32(options.workers)
        let checker = Checker(
          specification, options, buffering, specName: config["SPECIFICATION"],
          makeWorkerSpecification: makeWorkerSpecification)
        let code = CheckSession.$current.withValue(bufferSession) { checker.run() }
        if checker.isAbortedForSequential {
          return ExitStatus.get(
            for: Checker(
              specification, options, reporter, specName: config["SPECIFICATION"]
            ).run())
        }
        reporter.append(buffered)
        return ExitStatus.get(for: code)
      }
      return ExitStatus.get(
        for: try PhaseTiming.measure("search.run") {
          try Checker(
            specification, options, reporter, specName: config["SPECIFICATION"]
          ).run()
        })
    } catch let error as RuntimeInvariantError {
      reporter.runtimeInvariantParseFailure(error.detail)
      return 150
    } catch let error as EvaluationError {
      reportStartingIfNeeded()
      if error.code == Code.general {
        reporter.error(Code.general, [error.message])
        return 255
      }
      reporter.error(error.code, error.parameters ?? [])
      return ExitStatus.get(for: error.code)
    } catch let error as ConfigError {
      if options.tlcVersion == "1.7.4" {
        reporter.unexpectedException(
          "tlc2.tool.ConfigFileException",
          reporter.formatNested(error.code, .none, error.parameters))
        return 255
      }
      reportStartingIfNeeded()
      reporter.error(error.code, error.parameters)
      return ExitStatus.get(for: error.code)
    } catch let error as SanyParseFailure {
      reportStartingIfNeeded()
      return reportSanyParseError(
        error.message, error.moduleName, reporter, file: name, starting: false)
    } catch let error as SanyFatalError {
      reporter.line("Fatal errors while parsing TLA+ spec in file \(name)")
      if let location = error.location { reporter.line(location) }
      reporter.line(error.message)
      reporter.line("*** Errors: 1")
      if let location = error.location { reporter.line(location) }
      reporter.line(error.message)
      if reportsCommandLine { reportStartingIfNeeded() }
      reporter.error(Code.parsingFailed)
      return 150
    } catch let error as SyntaxError {
      if let source = readModule(name), let parseError = getSanyParseError(source) {
        return reportSanyParseError(parseError, name, reporter, starting: reportsCommandLine)
      }
      if error.message.hasPrefix("Lexical") {
        reporter.line(error.message)
      } else {
        reporter.line("***Parse Error***\n\(error.message)")
      }
      if !error.stackTrace.isEmpty {
        reporter.line("Residual stack trace follows:")
        for frame in error.stackTrace { reporter.line(frame) }
      }
      reporter.line("Fatal errors while parsing TLA+ spec in file \(name)")
      reporter.line("In module \(name)")
      reporter.line("Could not parse module \(name) from file \(name).tla")
      reporter.line("*** Errors: 1")
      reporter.line("In module \(name)")
      reporter.line("Could not parse module \(name) from file \(name).tla")
      reporter.error(Code.parsingFailed)
      return 150
    } catch let error as SemanticError {
      reporter.line("Semantic errors:")
      reporter.line("*** Errors: 1")
      reporter.line(error.location.description)
      reporter.line(error.message)
      reporter.error(Code.parsingFailed)
      return 150
    } catch {
      reporter.error(Code.general, [String(describing: error)])
      return 255
    }
  }
}
