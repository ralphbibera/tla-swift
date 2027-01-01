/// tla-ts src/search.ts

func toAliasRecord(_ value: Value) throws -> StateRecord? {
  guard isFunctionValue(value) else { return nil }
  let finite = try toFiniteFunction(value)
  let pairs =
    finite.functionClass == .record
    ? getWrittenPairs(finite) : zip(finite.domain, finite.range).map { ($0, $1) }
  let entries = OrderedMap<TlaString, Value>()
  for (key, value) in pairs {
    guard case .string(let name) = key else { return nil }
    entries.set(name, value)
  }
  return StateRecord(names: entries.entries.map(\.key), values: entries.entries.map(\.value))
}

func getTraceState(_ state: State) throws -> ValueArray {
  ValueArray(
    try (0..<state.length).map { index in
      try state.getAssigned(index) ?? .object(createModelValue("null"))
    })
}

func getIncompleteSuccessorMessage(
  _ missing: [String], _ action: String?, _ actionCount: Int, _ version: TlcVersion?
) -> String {
  let subject =
    actionCount == 1
    ? "the next-state action" : "action \(action ?? "undefined") of the next-state relation"
  let verb = version == .v174 ? "assigned" : "defined"
  return
    "Successor state is not completely specified by \(subject). The following variable\(missing.count > 1 ? "s are" : " is") not \(verb): \(missing.joined(separator: ", ")).\n"
}

func getContext(_ environment: Environment, _ state: State?, _ next: State?, _ scope: Scope? = nil)
  -> Context
{
  Context(environment: environment, scope: scope, state: state, next: next)
}

func holds(_ expression: Expression, _ context: Context, _ description: String) throws -> Bool {
  try expectBoolean(evaluate(expression, context), description)
}

func getExpectedValue(_ kind: String, _ expression: Expression, _ environment: Environment)
  -> String
{
  let definition =
    expression.kind == .identifier && expression.location.range == nil
    ? expression.name.flatMap { getDefinition($0, environment) } : nil
  let body = definition.map(getOpDefBody) ?? expression
  let range =
    definition?.kind == .operatorDef
    ? definition.flatMap { getOperatorBodyRange($0) } : nil
  let location: String
  if let range, body.kind != .number {
    location = formatRange(range)
  } else {
    location = describeNode(getActionPredicate(body))
  }
  return "TLC expected a \(kind) value, but did not find one. \(location)"
}

func holdsLikeTlc(_ expression: Expression, _ context: Context, _ predicate: Expression? = nil)
  throws -> Bool
{
  let value = try evaluate(expression, context)
  if case .boolean(let held) = value { return held }
  if let predicate, predicate !== expression { _ = try holdsLikeTlc(predicate, context) }
  throw TlaEvaluationError(getExpectedValue("boolean", expression, context.environment))
}

func trackPossible(_ items: [NamedExpression], _ runtime: CheckerRuntime, _ context: Context) throws
{
  for item in items {
    let count = runtime.possibleCounts.get(item.name) ?? 0
    let isWitnessed = try evaluate(item.expression, context)
    // TLC's _Track tests each _POSSIBLE as the condition of an IF in the _Possible module.
    guard case .boolean(let witnessed) = isWitnessed else {
      throw TlaEvaluationError(
        "A non-boolean expression (\(getKindString(isWitnessed))) was used as the condition of an IF.\nline 12, col 9 to line 17, col 31 of module _Possible"
      )
    }
    runtime.possibleCounts.set(item.name, witnessed ? count &+ 1 : count)
  }
}

struct ConstantFailure {
  let message: String?
}

func getConstantFailure(_ check: (Context) throws -> Bool, _ environment: Environment) throws
  -> ConstantFailure?
{
  do {
    return try check(getContext(environment, nil, nil)) ? nil : ConstantFailure(message: nil)
  } catch let error as TlaEvaluationError {
    return ConstantFailure(message: try error.message)
  }
}

func findAssumptionViolation(
  _ assumptions: [Assumption], _ environment: Environment,
  _ isHeld: (Expression) throws -> Bool = { _ in false }
) throws -> Violation? {
  for assumption in assumptions where !assumption.isAxiom {
    if try isHeld(assumption.expression) { continue }
    let failure = try getConstantFailure(
      { context in
        try expectBooleanBody(evaluate(assumption.expression, context), assumption.expression)
      }, environment)
    if let failure {
      return Violation(
        name: describeNode(assumption.expression), trace: [], message: failure.message)
    }
  }
  return nil
}

struct CreatedCheckEnvironment {
  let order: TlcOrder
  let specification: Specification
}

func createCheckEnvironment(
  _ config: ModelConfig, _ options: EnvironmentSettings, _ print: @escaping (String) -> Void,
  shouldResetStringOrder: Bool = true
) throws -> CreatedCheckEnvironment {
  let order = try createTlcOrder(options.source, options.loadModule)
  func getOperatorModules(_ kind: ModuleOperatorKind) -> [String] {
    (options.moduleOperators ?? []).compactMap { $0.kind == kind ? $0.module : nil }
  }
  let runtimeModules = (options.settings.runtimeInvariants ?? []).compactMap(\.module)
  // TLC extends the root with the modules of postconditions, the trace spec's last, before those of constraints and the view.
  let rootExtendees =
    getOperatorModules(.postcondition)
    + (options.traceSpec?.traceFile == nil ? [] : ["_TLCTrace"])
    + getOperatorModules(.constraint) + getOperatorModules(.view)
  if shouldResetStringOrder {
    try order.collectStringOrder(config, runtimeModules, rootExtendees, resetStringOrder())
    setValueOptions(
      ValueOptions(
        version: options.version, maxSetSize: options.maxSetSize,
        isLazyValueExpanded: options.isLazyValueExpanded, isViewPrinted: options.isViewPrinted,
        allowsWideIntegers: options.allowsWideIntegers, textMode: try getSwiftTextMode(options)))
    setFingerprintPolynomial(options.fingerprintPolynomial ?? 0)
  } else {
    try order.collectStringOrder(config, runtimeModules, rootExtendees) { _ in }
  }
  let specification = try createEnvironment(
    config,
    EnvironmentOptions(
      source: options.source, loadModule: options.loadModule, order: order,
      loadClass: options.loadClass, overriddenModules: options.settings.overriddenModules,
      print: print, files: options.files,
      seed: options.seed.map { Int(truncatingIfNeeded: $0) },
      workers: options.workers, isTool: options.isTool, hasUserFile: options.settings.hasUserFile,
      traceFile: options.traceSpec?.traceFile, isSanyReported: options.isSanyReported,
      isSanyAccepted: options.settings.isSanyAccepted, onFrontEnd: options.settings.onFrontEnd,
      isWarningEnabled: options.isWarningEnabled,
      version: options.version, moduleOperators: options.moduleOperators,
      readLine: options.settings.readLine, printPrompt: options.settings.printPrompt,
      maxHeapObjects: options.maxHeapObjects, systemProperties: options.settings.systemProperties,
      environmentVariables: options.settings.environmentVariables,
      runtimeInvariants: options.settings.runtimeInvariants))
  return CreatedCheckEnvironment(order: order, specification: specification)
}

final class OutputCapture {
  private final class Lines {
    var items: [OutputLine] = []
  }

  private let onPrint: (String) -> Void
  private var capturedLines: Lines?

  init(_ onPrint: @escaping (String) -> Void) {
    self.onPrint = onPrint
  }

  func print(_ text: String) {
    if let capturedLines { capturedLines.items.append(.text(text)) } else { onPrint(text) }
  }

  func captureMessages(_ runtime: CheckerRuntime, _ errorCodes: [Int] = []) {
    let warn = runtime.warn
    let printPrompt = runtime.printPrompt
    runtime.warn = { [weak runtime] code, text in
      runtime?.hasWarned = true
      // TLC's MP#printWarning fails on a warning -messagesAsErrors lists, even one whose output tla-swift holds back.
      if errorCodes.contains(code) { throw TlaWarningAsError(code, text) }
      if let lines = self.capturedLines {
        lines.items.append(.warning(EvaluationWarning(code: code, text: text)))
      } else {
        try warn(code, text)
      }
    }
    runtime.printPrompt = { [weak runtime] text, code in
      if let lines = self.capturedLines {
        lines.items.append(.text(formatPrompt(runtime?.isTool == true, text, code)))
      } else {
        printPrompt(text, code)
      }
    }
  }

  func captureOutput<Result>(_ innerEvaluate: () throws -> Result) rethrows
    -> (result: Result, lines: [OutputLine])
  {
    let outer = capturedLines
    let lines = Lines()
    capturedLines = lines
    defer { capturedLines = outer }
    return (result: try innerEvaluate(), lines: lines.items)
  }

  func getCapturedLines() -> [OutputLine]? { capturedLines?.items }

  /// `getCapturedLines()?.push(line)`
  func appendCapturedLine(_ line: OutputLine) { capturedLines?.items.append(line) }
}

func createOutputCapture(_ onPrint: @escaping (String) -> Void) -> OutputCapture {
  OutputCapture(onPrint)
}

func createTraceSpecWriter(
  _ traceSpec: TraceSpecOptions?, _ specName: String, _ config: ModelConfig,
  _ environment: Environment
) -> (([OrderedMap<String, String>], Int?) throws -> String?)? {
  guard let traceSpec else { return nil }
  return { states, loopStart in
    try writeTraceSpec(
      TraceSpecInput(
        module: traceSpec.module, specName: specName, rawConstants: config.rawConstants,
        states: states, loopStart: loopStart, modelValues: getModelValues(),
        isDefined: { environment.rootKeys.has($0) }))
  }
}

/// The library that a Swift program extends says how its text is read.
private func getSwiftTextMode(_ options: CheckOptions) throws -> SwiftTextMode {
  guard options.allowsWideIntegers, let library = try options.loadModule?(silLibraryModuleName)
  else { return .units }
  return [.units, .characters, .charactersAndBytes].first { library == getSilLibrary($0) } ?? .units
}

func getModelConfig(_ options: CheckOptions) throws -> ModelConfig {
  switch options.config {
  case .text(let text):
    var config = try parseConfig(text, options.version ?? .master)
    config.programView = options.programView
    return config
  case .model(let config): return config
  }
}

final class PreparedSearch {
  let config: ModelConfig
  let specification: Specification
  let environment: Environment
  let search: Search
  private let description: SearchDescription
  private let coverage: Coverage?
  let getTraceSpec: (([OrderedMap<String, String>], Int?) throws -> String?)?

  fileprivate init(
    _ config: ModelConfig, _ specification: Specification, _ environment: Environment,
    _ search: Search, _ description: SearchDescription, _ coverage: Coverage?,
    _ traceSpec: TraceSpecOptions?
  ) {
    self.config = config
    self.specification = specification
    self.environment = environment
    self.search = search
    self.description = description
    self.coverage = coverage
    getTraceSpec = createTraceSpecWriter(traceSpec, specification.rootName, config, environment)
  }

  func getDescription() throws -> SpecDescription { try description.getDescription() }

  func getCoverage() throws -> CoverageReport? {
    guard let coverage else { return nil }
    return try getCoverageReport(coverage, environment, search.getTlcOrder())
  }
}

private final class SearchDescription {
  let config: ModelConfig
  let environment: Environment
  let instanceActions: OrderedMap<String, InstanceAction>
  let configStrings: [String]
  private var description: SpecDescription?

  init(
    _ config: ModelConfig, _ environment: Environment,
    _ instanceActions: OrderedMap<String, InstanceAction>,
    _ configStrings: [String]
  ) {
    self.config = config
    self.environment = environment
    self.instanceActions = instanceActions
    self.configStrings = configStrings
  }

  func getDescription() throws -> SpecDescription {
    if let description { return description }
    let result = try getSpecDescription(config, environment, instanceActions, configStrings)
    description = result
    return result
  }
}

func prepareSearch(_ options: CheckOptions, _ configStrings: [String]) throws -> PreparedSearch {
  let config = try getModelConfig(options)
  let created = try createCheckEnvironment(config, options, options.onPrint ?? logStdout)
  let specification = created.specification
  try reportStartup(specification, config, options.onProgress)
  let environment = getCoverageEnvironment(
    specification.environment, options.coverage.map { _ in 0 })
  let coverage = environment.coverage
  let description = SearchDescription(
    config, environment, specification.instanceActions, configStrings)
  environment.runtime.getSpecification = {
    try getSpecificationValue(description.getDescription(), config, environment)
  }
  let search = try createSearch(
    config, environment, created, options.onProgress,
    specification.moduleOperators, specification.linkTraceOperator)
  return PreparedSearch(
    config, specification, environment, search, description, coverage, options.traceSpec)
}

final class CoveredAction {
  let action: SpecAction
  let node: Int

  init(action: SpecAction, node: Int) {
    self.action = action
    self.node = node
  }
}

final class StopWalkError: Error {}

let stopWalk = StopWalkError()

func addActionCoverage(
  _ coverage: Coverage, _ environment: Environment, _ description: SpecDescription
)
  throws -> (inits: [CoveredAction], actions: [CoveredAction])
{
  func addRelations(_ kind: CoverageKind, _ actions: [SpecAction]) -> [CoveredAction] {
    actions.map { action in
      let node = addCoverageRelation(
        coverage, kind,
        getCoverageLabel(action.name, action.expression, environment, action.head, action.body),
        action.expression, action.scope)
      return CoveredAction(action: action, node: node)
    }
  }
  let inits = addRelations(CoverageKind.`init`, description.inits)
  let actions = addRelations(.next, description.actions)
  // TLC's Spec#getPrimedLocs walks the next-state relation, not its split actions, so it skips the body of a RECURSIVE operator that an action applies.
  let relations = description.nextRelations.map {
    ReplayAction(expression: $0.expression, scope: $0.scope)
  }
  try buildCoverage(coverage, environment, getPrimedRanges(relations, environment))
  return (inits, actions)
}

func collectInitialStates(
  _ spec: SearchSpecification, _ environment: Environment, _ replayInits: [SpecAction]?,
  coveredInits: [CoveredAction]? = nil
)
  throws -> [State]
{
  var generated: [State] = []
  func addGenerated(_ state: State) throws -> Bool {
    if generated.count == getSetBound() { throw TlaTooManyStatesError() }
    generated.append(state)
    return false
  }
  let actions: [ReplayAction]? =
    coveredInits.map {
      $0.map {
        ReplayAction(expression: $0.action.expression, scope: $0.action.scope, node: $0.node)
      }
    }
    ?? replayInits.map {
      $0.map { ReplayAction(expression: $0.expression, scope: $0.scope) }
    }
  if let actions {
    try replayInitialStates(
      actions, environment, { _ = try addGenerated($0) }, { try addGenerated($0.slice()) })
  } else if let initial = spec.`init` {
    try forEachInitialState(
      initial, environment, addGenerated, spec.scope, spec.initPredicates, addGenerated)
  }
  return generated
}

func walkCoveredSuccessors(
  _ coverage: Coverage, _ action: CoveredAction, _ state: ValueArray, _ environment: Environment,
  _ onState: @escaping (ValueArray) throws -> Void,
  _ onIncomplete: ((State, String?) throws -> Void)? = nil,
  _ generator: SuccessorGenerator? = nil
) throws {
  try walkSuccessors(
    ReplayAction(
      expression: action.action.expression, scope: action.action.scope, node: action.node),
    action.node, state, environment,
    { successor in
      coverage.primary[action.node] += 1
      try onState(successor)
    },
    { partial in
      coverage.primary[action.node] += 1
      if let onIncomplete {
        try onIncomplete(partial, action.action.name)
      } else {
        throw createIncompleteSuccessorError(partial, action.action.name, environment)
      }
      return true
    }, generator)
}

func reportAssumptionViolation(
  _ assumptions: [Assumption], _ environment: Environment,
  _ message: (Int, String, String) throws -> Void
) throws -> Int? {
  guard let assumption = try findAssumptionViolation(assumptions, environment) else { return nil }
  guard let failure = assumption.message else {
    let text = "Assumption \(assumption.name) is false."
    try message(MessageCode.assumptionFalse, text, text)
    return ExitStatus.assumptionViolation
  }
  let text = "Evaluating assumption \(assumption.name) failed.\n\(failure)"
  try message(
    MessageCode.assumptionEvaluationError, text,
    formatInnerMessage(MessageCode.assumptionEvaluationError, text, true))
  return ExitStatus.assumptionViolation
}

func reportPostconditionViolation(
  _ search: Search, _ print: (String) throws -> Void,
  _ message: (Int, String, String) throws -> Void
) throws -> Postcondition? {
  guard let postcondition = try search.findPostconditionViolation() else { return nil }
  if let counts = postcondition.counts { try print(counts) }
  try message(
    postcondition.code, postcondition.message,
    formatInnerMessage(postcondition.code, postcondition.message, true))
  return postcondition
}

func createMissingOperatorError(_ operator: ResolvedModuleOperator) -> TlaEvaluationError {
  setExitCode(
    TlaEvaluationError(
      "\(unexpectedException)Could not find operator: \(`operator`.operator) in module: \(`operator`.module)"
    ),
    ExitStatus.error)
}

@discardableResult
func withNextStateExitCode<Thrown>(_ error: Thrown) -> Thrown {
  if let moduleError = error as? TlaModuleError {
    return setExitCode(error, moduleError.exitCode)
  }
  return error
}
