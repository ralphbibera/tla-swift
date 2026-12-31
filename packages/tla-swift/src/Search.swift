/// tla-ts src/search.ts
import Foundation

func createSearch(
  _ config: ModelConfig, _ environment: Environment, _ created: CreatedCheckEnvironment,
  _ onProgress: ((CheckProgress) throws -> Void)?, _ moduleOperators: [ResolvedModuleOperator],
  _ linkTraceOperator: (() throws -> ResolvedModuleOperator)? = nil
) throws -> Search {
  try Search(config, environment, created, onProgress, moduleOperators, linkTraceOperator)
}

final class Search {
  let config: ModelConfig
  let environment: Environment
  let created: CreatedCheckEnvironment
  let moduleOperators: [ResolvedModuleOperator]
  let linkTraceOperator: (() throws -> ResolvedModuleOperator)?
  let coverage: Coverage?
  let runtime: CheckerRuntime
  private(set) var spec: SearchSpecification
  private(set) var properties = Properties()
  private(set) var invariants: [StateCheck] = []
  private(set) var constraints: [StateCheck] = []
  private(set) var actionConstraints: [NamedExpression] = []
  private(set) var coveredInvariants: [CoveredCheck] = []
  private(set) var coveredActionConstraints: [CoveredCheck] = []
  private(set) var coveredConstraints: [CoveredCheck] = []
  private(set) var coveredInitialPredicates: [CoveredCheck] = []
  private(set) var coveredActionProperties: [CoveredCheck] = []
  private(set) var reward: Expression?
  private(set) var periodic: Expression?
  private(set) var possible: [NamedExpression] = []
  private(set) var view: NamedExpression?
  private(set) var symmetryGroup: [Images]?
  private(set) var statePossible: [NamedExpression] = []
  private(set) var actionPossible: [NamedExpression] = []
  private var coveredStatePossible: [CoveredCheck] = []
  private var coveredActionPossible: [CoveredCheck] = []
  private(set) var isViewRepeated = false
  private(set) var isFingerprintedLikeTlc = false
  private var viewNames: [String] = []
  private var isStateView = false
  private(set) var scopeExpressions: [Expression]?
  private(set) var isStartupValueReplayed = false
  private(set) var isFingerprintedFirst = false
  private(set) var isNextReplayed = false
  private(set) var isTraceRebuildShown = false
  private(set) var isTraceEffectFree = false
  private(set) var isViewTraced = false
  private var tlcOrder: [Int]?

  var isSymmetric: Bool { symmetryGroup != nil }
  var isViewed: Bool { view != nil }
  var isConstrained: Bool { !constraints.isEmpty || !actionConstraints.isEmpty }
  var isLookupPure: Bool {
    constraints.isEmpty && actionConstraints.isEmpty && possible.isEmpty
      && properties.actionProperties.isEmpty && view == nil && symmetryGroup == nil
      && !isFingerprintedLikeTlc
  }

  fileprivate init(
    _ config: ModelConfig, _ environment: Environment, _ created: CreatedCheckEnvironment,
    _ onProgress: ((CheckProgress) throws -> Void)?, _ moduleOperators: [ResolvedModuleOperator],
    _ linkTraceOperator: (() throws -> ResolvedModuleOperator)?
  ) throws {
    self.config = config
    self.environment = environment
    self.created = created
    self.moduleOperators = moduleOperators
    self.linkTraceOperator = linkTraceOperator
    coverage = environment.coverage
    runtime = environment.runtime
    let runtimeInvariants = created.specification.runtimeInvariants
    let configInvariants = try getNamedExpressions("invariant", config.invariants, environment)
    spec = try getSpecification(
      config, environment,
      {
        environment.variables.count <= 1
          ? environment.variables : try created.order.getDeclarationOrder(.variable)
      }, onProgress)
    properties = try getProperties(config, environment, onProgress)
    let live = config.properties.first
    let liveRange = live.flatMap {
      $0.isEmpty ? nil : getDefinition(getRootKey($0, environment), environment)?.location.range
    }
    let specName = config.specification
    let specRange = specName.flatMap {
      $0.isEmpty ? nil : getDefinition(getRootKey($0, environment), environment)?.location.range
    }
    if spec.isPropertyFairness, let live, let liveRange, let specName, let specRange {
      try onProgress?(
        .warning(
          EvaluationWarning(
            code: MessageCode.fairnessTautology,
            text:
              "Implied-temporal checking is a tautology.\nThe temporal formula \(live) at \(formatRange(liveRange)) equals\nthe fairness constraints of the behavior specification \(specName) at \(formatRange(specRange)).\nTherefore, checking whether \(specName) => \(live) using TLC will never result in a violation of \(live)."
          )))
    }
    let checkedInvariants = try getStateChecks(
      configInvariants + properties.invariants, environment)
    let isCheckingBehaviors =
      !checkedInvariants.isEmpty || !properties.actionProperties.isEmpty
      || !properties.liveness.isEmpty
    if spec.`init` == nil,
      isCheckingBehaviors || !properties.initialPredicates.isEmpty || !environment.variables.isEmpty
    {
      throw TlaConfigError(
        runtime.version == .v174
          ? missingInit174 : "The configuration file did not specify the initial state predicate.")
    }
    if spec.next == nil, isCheckingBehaviors {
      throw TlaConfigError("The configuration file did not specify the next state predicate.")
    }
    let runtimeChecks = try getStateChecks(
      runtimeInvariants.map { invariant in
        if let failure = invariant.failure { throw failure }
        let key = getRootKey(invariant.name, environment)
        let definition = getDefinition(key, environment)
        let expression =
          definition.flatMap { $0.kind == .operatorDef ? $0.body : nil }
          ?? createIdentifier(key)
        return NamedExpression(name: invariant.name, expression: expression, scope: nil)
      }, environment)
    invariants = checkedInvariants + runtimeChecks
    // Deviation from TLC: SpecProcessor#processConstraints and #processActionConstraints make a constraint's body hold its OpDefNode, so a literal body, one a [Mod] value gives or one a substituted name reaches, throws a ClassCastException.
    let namedConstraints = try getNamedExpressions(
      "constraint", config.constraints + getModuleOperators(.constraint).map(\.name), environment)
    constraints = try getStateChecks(namedConstraints, environment)
    actionConstraints = try getNamedExpressions(
      "action constraint", config.actionConstraints, environment)
    coveredInvariants =
      getCoveredChecks(.invariant, configInvariants)
      + getCoveredChecks(.invariant, properties.invariants, false)
    coveredInitialPredicates = getCoveredChecks(.implied, properties.initialPredicates, false)
    coveredActionProperties = getCoveredChecks(
      .implied,
      properties.actionProperties.map {
        NamedExpression(name: $0.name, expression: $0.expression, scope: $0.scope)
      }, false)
    if let name = config.rlReward {
      _ = try getConfigOperator("rlreward", name, environment)
    }
    reward = config.rlReward.map { createIdentifier(getRootKey($0, environment)) }
    periodic = try config.periodic.map {
      try getOperatorDefinition(getConfigOperator("periodic", $0, environment)).body
    }
    possible = try getPossiblePredicates(config.possible, environment)
    let viewDefinition = try config.view.map {
      try getConfigDefinition("view function", $0, environment)
    }
    let viewName = try config.view ?? getModuleOperators(.view).first?.name
    view = viewName.map { createNamedIdentifier($0, environment) }
    symmetryGroup = try config.symmetry.flatMap {
      try getSymmetryGroup($0, environment, config.substitutions)
    }
    statePossible = try possible.filter { try !isActionPossible($0) }
    actionPossible = try possible.filter(isActionPossible)
    let trackers = try getPossibleTrackers()
    // Deviation from TLC: CostModelCreator replaces the tool object of a constraint's definition with an Action, so under -coverage TLC reports any other use of the operator as undefined, and crashes on the cast when one operator is both kinds of constraint.
    coveredActionConstraints = getCoveredChecks(.constraint, actionConstraints)
    coveredActionPossible = getCoveredTrackers(actionPossible, trackers)
    coveredConstraints = getCoveredChecks(.constraint, namedConstraints)
    coveredStatePossible = getCoveredTrackers(statePossible, trackers)
    isViewRepeated =
      view.map {
        coverage != nil || isExpressionImpure([$0.expression], environment, .any)
      } ?? false
    isFingerprintedLikeTlc = hasWideString(config, environment)
    runtime.getFingerprint = getTlcStateFingerprint
    // Deviation from TLC: a tuple VIEW prints as a state only when its elements are distinct variables, since TLC mislabels <<y, x>> and <<x + 1>>.
    let viewElements =
      viewDefinition?.body.kind == .tuple ? viewDefinition?.body.elements ?? [] : []
    viewNames = viewElements.compactMap { element in
      guard element.kind == .identifier, let name = element.name,
        environment.variables.contains(name)
      else { return nil }
      return name
    }
    isStateView =
      viewDefinition?.body.kind == .tuple && viewNames.count == viewElements.count
      && Set(viewNames).count == viewNames.count
    runtime.toRecord = toRecord
    scopeExpressions = getScopeExpressions(spec.scope)
    isStartupValueReplayed = try hasReplayedStartupValue(environment)
    // TLC's TLCStateMut#fingerPrint permutes a state before it sorts it, and typed model values make the order show in which comparison throws.
    isFingerprintedFirst = symmetryGroup != nil && hasTypedModelValues()
    if let next = spec.next {
      isNextReplayed =
        scopeExpressions == nil || isStartupValueReplayed
        || isExpressionImpure([next] + (scopeExpressions ?? []), environment, .replayed)
    }
    let traceExpressions =
      [spec.`init`, spec.next, view?.expression].compactMap { $0 }
      + (scopeExpressions ?? [])
    isTraceRebuildShown =
      scopeExpressions == nil
      || isExpressionImpure(traceExpressions, environment, .replayed)
    isTraceEffectFree =
      scopeExpressions != nil
      && !isExpressionImpure(traceExpressions, environment, .nonPrintEffect)
    isViewTraced = view.map { isExpressionImpure([$0.expression], environment, .traced) } ?? false
  }

  func getVariableOrder() throws -> [String] {
    environment.variables.count <= 1
      ? environment.variables : try created.order.getDeclarationOrder(.variable)
  }

  func getOperatorKey(_ operator: ResolvedModuleOperator) throws -> (name: String, key: String) {
    guard let key = `operator`.key else {
      throw createMissingOperatorError(`operator`)
    }
    return (`operator`.operator, key)
  }

  func getModuleOperators(_ kind: ModuleOperatorKind) throws -> [(name: String, key: String)] {
    try moduleOperators.filter { $0.kind == kind }.map(getOperatorKey)
  }

  func getCoveredChecks(_ kind: CoverageKind, _ items: [NamedExpression], _ isDefined: Bool = true)
    -> [CoveredCheck]
  {
    guard let coverage else { return [] }
    return items.map { item in
      let expression = isDefined ? getPredicate(item.expression, environment) : item.expression
      let rootKey = isDefined ? getRootKey(item.name, environment) : nil
      // Action#getDeclaration locates a name an unnamed INSTANCE brings in at the INSTANCE, where SANY builds the root module's OpDefNode.
      let instanceAction = rootKey.flatMap {
        created.specification.instanceActions.get(environment.substitutions.get($0) ?? $0)
      }
      let label: String
      if let instanceAction {
        label = getCoverageLabel(
          instanceAction.name, expression, environment, instanceAction.head, instanceAction.body)
      } else {
        label = getCoverageLabel(isDefined ? item.name : nil, expression, environment)
      }
      let node = addCoverageRelation(coverage, kind, label, expression, item.scope)
      return CoveredCheck(expression: expression, scope: item.scope, node: node)
    }
  }

  // TLC's SpecProcessor#processConfigPossible wraps each _POSSIBLE predicate in a constraint of a generated module, which -coverage reports.
  private func getPossibleTrackers() throws -> OrderedMap<String, Definition> {
    let trackers = OrderedMap<String, Definition>()
    guard coverage != nil, let link = created.specification.linkPossibleTracker else {
      return trackers
    }
    let trackKey = try link()
    let stamp = Int(Date().timeIntervalSince1970 * 1000)
    let definitions = possible.map {
      "_PossibleAC_\($0.name)_\(stamp) == _Track(\($0.name), \"\($0.name)\")\n\n"
    }.joined()
    let module = try parseModule(
      "---- MODULE _PossibleModule_\(stamp) ----\nEXTENDS \(created.specification.rootName), _Possible\n\n\(definitions)===="
    )
    for (item, definition) in zip(possible, module.definitions) {
      let predicate = createIdentifier(getRootKey(item.name, environment))
      predicate.location = definition.body.args[0].location
      definition.body.operatorName = trackKey
      definition.body.args[0] = predicate
      trackers.set(item.name, definition)
    }
    return trackers
  }

  private func getCoveredTrackers(
    _ items: [NamedExpression], _ trackers: OrderedMap<String, Definition>
  ) -> [CoveredCheck] {
    guard let coverage else { return [] }
    return items.compactMap { trackers.get($0.name) }.map { tracker in
      let label = getCoverageLabel(
        tracker.name, tracker.body, environment, tracker.head, tracker.body.location.range)
      return CoveredCheck(
        expression: tracker.body, scope: nil,
        node: addCoverageRelation(coverage, .constraint, label, tracker.body))
    }
  }

  func evaluateCovered(_ covered: Coverage, _ check: CoveredCheck, _ state: State, _ next: State?)
    throws -> Value
  {
    try runAtCoverageNode(covered, check.node) {
      try evaluate(check.expression, getContext(environment, state, next, check.scope))
    }
  }

  func holdsCheck(_ covered: CoveredCheck?, _ expression: Expression, _ context: Context) throws
    -> Bool
  {
    guard let coverage, let covered else { return try holdsLikeTlc(expression, context) }
    return try runAtCoverageNode(coverage, covered.node) {
      try holdsLikeTlc(covered.expression, context)
    }
  }

  func holdsConstraint(_ covered: CoveredCheck?, _ expression: Expression, _ context: Context)
    throws -> Bool
  {
    let isHeld = try holdsCheck(covered, expression, context)
    if let coverage, let covered {
      if isHeld {
        coverage.secondary[covered.node] += 1
      } else {
        coverage.primary[covered.node] += 1
      }
    }
    return isHeld
  }

  func isInReplayedModel(_ state: ValueArray, _ next: State, _ tracing: Environment) throws -> Bool
  {
    let isStateInModel = try constraints.enumerated().allSatisfy { index, constraint in
      try holdsConstraint(
        getItem(coveredConstraints, index), constraint.expression,
        getContext(tracing, next, nil, constraint.scope))
    }
    if !isStateInModel { return false }
    try countPossible(statePossible, coveredStatePossible, getContext(tracing, next, nil))
    let isInModel = try actionConstraints.enumerated().allSatisfy { index, constraint in
      try holdsConstraint(
        getItem(coveredActionConstraints, index), constraint.expression,
        getContext(tracing, state, next, constraint.scope))
    }
    if isInModel {
      try countPossible(actionPossible, coveredActionPossible, getContext(tracing, state, next))
    }
    return isInModel
  }

  func satisfiesCovered(_ checks: [CoveredCheck], _ state: State, _ next: State? = nil) throws
    -> Bool?
  {
    guard coverage != nil else { return nil }
    for check in checks {
      if try !holdsConstraint(
        check, check.expression, getContext(environment, state, next, check.scope))
      {
        return false
      }
    }
    return true
  }

  func isActionPossible(_ item: NamedExpression) throws -> Bool {
    try getSanyLevel(item.expression, nil, environment) >= actionLevel
  }

  func getTlcOrder() throws -> [Int] {
    if let tlcOrder { return tlcOrder }
    let positions = OrderedMap<String, Int>()
    for (position, name) in try getVariableOrder().enumerated() { positions.set(name, position) }
    func getTlcPosition(_ index: Int) -> Int {
      positions.get(environment.variables[index]) ?? environment.variables.count
    }
    let order = try ArraySort.sort(Array(environment.variables.indices)) {
      getTlcPosition($0) - getTlcPosition($1)
    }
    tlcOrder = order
    return order
  }

  func getViewValue(_ expression: Expression, _ state: State, _ viewEnvironment: Environment? = nil)
    throws -> Value
  {
    try evaluate(expression, getContext(viewEnvironment ?? environment, state, nil))
  }

  func getRepresentativeState(_ state: ValueArray) throws -> ValueArray {
    let representative =
      try symmetryGroup.map { try getRepresentative(state, $0, getTlcOrder()) } ?? state
    // TLC's TLCStateMut#fingerPrint deep-normalizes a state after it permutes it and before it evaluates the view.
    if view != nil {
      for value in state { try normalizeDeeply(value) }
    }
    return representative
  }

  func getViewValueAtLevel(
    _ expression: Expression, _ state: State, _ level: Int, _ viewEnvironment: Environment? = nil
  ) throws -> Value {
    let searchLevel = runtime.getLevel
    runtime.getLevel = { _ in level }
    defer { runtime.getLevel = searchLevel }
    return try getViewValue(expression, state, viewEnvironment)
  }

  func getViewState(_ state: ValueArray, _ viewEnvironment: Environment? = nil) throws -> ValueArray
  {
    let representative = try getRepresentativeState(state)
    guard let view else { return representative }
    if representative === state {
      return [try getViewValue(view.expression, state, viewEnvironment)]
    }
    // Deviation from TLC: TLCStateMut#fingerPrint evaluates the view on a new state at level 1, so TLCGet("level") tells a permuted state from the state it equals, and TLC counts both or reports a false liveness violation.
    let level = try runtime.getLevel(state)
    return [try getViewValueAtLevel(view.expression, representative, level, viewEnvironment)]
  }

  func getViewFingerprint(_ viewState: ValueArray) throws -> UInt64 {
    let ordered: ValueArray
    if view == nil {
      let items = ValueArray()
      for index in try getTlcOrder() where index < viewState.length {
        items.push(viewState[index])
      }
      ordered = items
    } else {
      ordered = viewState
    }
    return try getTlcFingerprint(ordered)
  }

  func getTlcStateFingerprint(_ state: ValueArray) throws -> UInt64 {
    try getViewFingerprint(getViewState(state))
  }

  func getGraphFingerprint(_ state: ValueArray, _ level: Int, _ fingerprint: UInt64?)
    throws -> () throws -> UInt64
  {
    if isViewRepeated, let view {
      return {
        let representative = try self.getRepresentativeState(state)
        let viewLevel = self.runtime.version == .v174 ? try self.runtime.getLevel(state) : level
        let viewValue = try self.getViewValueAtLevel(view.expression, representative, viewLevel)
        return try self.getViewFingerprint([viewValue])
      }
    }
    let known = try fingerprint ?? getTlcStateFingerprint(state)
    return { known }
  }

  func findFailedInitialPredicate(_ state: ValueArray, _ isCounted: Bool = true) throws
    -> NamedExpression?
  {
    try properties.initialPredicates.enumerated().first { index, predicate in
      try !holdsCheck(
        isCounted ? getItem(coveredInitialPredicates, index) : nil, predicate.expression,
        getContext(environment, state, nil, predicate.scope))
    }?.element
  }

  func isViolated(_ index: Int, _ state: ValueArray, _ parent: InvariantParent?) throws -> Bool {
    let invariant = invariants[index]
    let checkedParent: ValueArray?
    if case .state(let checked) = parent { checkedParent = checked } else { checkedParent = nil }
    do {
      if let coverage, let check = getItem(coveredInvariants, index) {
        let value = try evaluateCovered(coverage, check, state, nil)
        if case .boolean(let held) = value { return !held }
        if invariant.conjuncts.count == 1,
          invariant.conjuncts[0].expression === invariant.expression
        {
          throw TlaEvaluationError(getExpectedValue("boolean", invariant.expression, environment))
        }
      }
      for conjunct in invariant.conjuncts {
        if !runtime.hasWarned, isUnchangedFor(conjunct, state, checkedParent) { continue }
        let context = getContext(environment, state, nil, invariant.scope)
        let isHeld: Bool
        if let checkedParent, let membership = conjunct.membership,
          let element = state.getAssigned(membership.variable),
          let member = checkedParent.getAssigned(membership.variable)
        {
          isHeld = try isUpdatedElementOf(element, member, evaluate(membership.set, context))
        } else {
          isHeld = try holdsLikeTlc(conjunct.expression, context, invariant.expression)
        }
        if !isHeld { return true }
      }
      return false
    } catch {
      if parent == nil { throw error }
      throw try withHeadline(
        setExitCode(error, ExitStatus.safetyEvaluationFailure),
        MessageCode.invariantEvaluationFailed, "Evaluating invariant \(invariant.name) failed.")
    }
  }

  func findViolatedInvariant(_ state: ValueArray, _ parent: InvariantParent? = nil) throws
    -> StateCheck?
  {
    for index in invariants.indices where try isViolated(index, state, parent) {
      return invariants[index]
    }
    return nil
  }

  func satisfiesConstraints(_ state: State, _ parent: ValueArray? = nil) throws -> Bool {
    if let covered = try satisfiesCovered(coveredConstraints, state) { return covered }
    for constraint in constraints {
      for conjunct in constraint.conjuncts {
        if !runtime.hasWarned, isUnchangedFor(conjunct, state, parent) { continue }
        if try !holdsLikeTlc(
          conjunct.expression, getContext(environment, state, nil), constraint.expression)
        {
          return false
        }
      }
    }
    return true
  }

  func toFingerprintState(_ viewState: ValueArray) throws -> ValueArray {
    isFingerprintedLikeTlc
      ? [.string(TlaString.get(String(try getViewFingerprint(viewState))))] : viewState
  }

  func findUnwitnessedPossible() throws -> Postcondition? {
    let totals = getPossibleTotals(runtime)
    guard let unwitnessed = possible.first(where: { (totals.get($0.name) ?? 0) == 0 }) else {
      return nil
    }
    let key = getRootKey(unwitnessed.name, environment)
    let range = getBodyRange(key, environment)
    let location = range.map { " at \(formatRange($0))" } ?? ""
    // TLC names the definition a <- substitutes for the predicate, not the configured name.
    let name = getDefinition(key, environment)?.name ?? unwitnessed.name
    return Postcondition(
      name: unwitnessed.name, code: MessageCode.possibleUnwitnessed,
      message:
        "The _POSSIBLE predicate \(name)\(location) was never witnessed.\nOthers may be unwitnessed too; only witnessed predicates appear with a\nnon-zero count in the record printed above.\nSee https://explain.tlapl.us/possible-conditions for additional details.",
      counts: try prettyPrintT(
        formatValue(.object(getPossibleCounts(runtime)), true), runtime.hasUserFile))
  }

  func getPrintedViewValue(_ expression: Expression, _ state: State, _ level: Int?) throws -> Value
  {
    if let level { return try getViewValueAtLevel(expression, state, level) }
    return try getViewValue(expression, state)
  }

  func getViewText(_ expression: Expression, _ state: State, _ level: Int?) throws -> String {
    let indexes = try getTlcOrder().filter { viewNames.contains(environment.variables[$0]) }
    let values = indexes.map { state.getAssigned($0) }
    if isStateView, values.allSatisfy({ $0 != nil }) {
      return try zip(indexes, values.compactMap { $0 }).map { index, value in
        "/\\ \(environment.variables[index]) = \(prettyPrint(try formatValue(value)))\n"
      }.joined()
    }
    return try prettyPrint(formatValue(getPrintedViewValue(expression, state, level)))
  }

  func toRecord(_ state: State) throws -> StateRecord {
    let indexes = try getTlcOrder()
    let names = indexes.map { TlaString.get(environment.variables[$0]) }
    let values = try indexes.map { index in
      try state.getAssigned(index) ?? .object(createModelValue("null"))
    }
    let record = StateRecord(names: names, values: values)
    if let programView = config.programView { record.programView = programView }
    guard let view else { return record }
    return setViewText(record) { level in try self.getViewText(view.expression, state, level) }
  }

  func getAliasRecord(
    _ alias: String, _ state: State, _ next: State?, _ aliasEnvironment: Environment? = nil
  ) throws -> StateRecord? {
    do {
      _ = try getConfigDefinition("alias", alias, environment)
      let value = try evaluate(
        createIdentifier(getRootKey(alias, environment)),
        getContext(aliasEnvironment ?? environment, state, next))
      let record = try toAliasRecord(value)
      return record.map { setAliasName($0, alias) }
    } catch let error as TlaError where error is TlaConfigError || error is TlaEvaluationError {
      let source = try toRecord(state)
      let entries = OrderedMap<TlaString, Value>()
      for (name, value) in zip(source.names, source.values) { entries.set(name, value) }
      entries.set(
        TlaString.get(aliasEvalError),
        .string(TlaString.get(try formatNestedMessage(error.message, runtime.isTool))))
      return StateRecord(names: entries.entries.map(\.key), values: entries.entries.map(\.value))
    }
  }

  func evaluateAlias(
    _ alias: String, _ state: State, _ next: State?, _ aliasEnvironment: Environment? = nil
  ) throws -> StateRecord {
    let record = try getAliasRecord(alias, state, next, aliasEnvironment)
    if let record { return setAliasedState(record) { try self.toRecord(state) } }
    return try toRecord(state)
  }

  func getGraphState(_ state: ValueArray, _ level: Int, _ fingerprint: UInt64? = nil)
    throws -> GraphState
  {
    GraphState(
      getFingerprint: try getGraphFingerprint(state, level, fingerprint),
      level: level,
      getRecord: { try self.toRecord(state) },
      getAlias: {
        guard let alias = self.config.alias else { return nil }
        return try self.getAliasRecord(alias, state, nil)
      },
      getView: {
        guard let view = self.view else { return nil }
        return try self.getViewValue(view.expression, state)
      })
  }

  func isImpure() throws -> Bool {
    let scopes: [Scope?] =
      invariants.map(\.scope)
      + constraints.map(\.scope)
      + actionConstraints.map(\.scope)
      + properties.initialPredicates.map(\.scope)
      + properties.actionProperties.map(\.scope)
    let checkScopes = scopes.map(getScopeExpressions)
    if scopeExpressions == nil || checkScopes.contains(where: { $0 == nil }) {
      return tlaIsImpure(environment)
    }
    for definition in environment.facts.definitions {
      if try hasStartupValue(definition, environment),
        isImpureDefinition(definition, environment)
      {
        return true
      }
    }
    var expressions: [Expression] = []
    if let initial = spec.`init` { expressions.append(initial) }
    if let next = spec.next { expressions.append(next) }
    expressions.append(contentsOf: invariants.map(\.expression))
    expressions.append(contentsOf: constraints.map(\.expression))
    expressions.append(contentsOf: actionConstraints.map(\.expression))
    expressions.append(contentsOf: properties.initialPredicates.map(\.expression))
    for property in properties.actionProperties {
      expressions.append(property.action)
      expressions.append(property.subscript)
    }
    expressions.append(contentsOf: scopeExpressions ?? [])
    for scopeList in checkScopes {
      if let scopeList { expressions.append(contentsOf: scopeList) }
    }
    return isExpressionImpure(expressions, environment, .any)
  }

  func getFingerprintOrder() throws -> [Int] {
    view != nil || isFingerprintedLikeTlc ? [0] : try getTlcOrder()
  }

  func getStoredFingerprints(_ states: [ValueArray], _ fingerprintStates: [ValueArray])
    throws -> [UInt64]
  {
    if view != nil || isFingerprintedLikeTlc {
      return try states.map { try getTlcStateFingerprint($0) }
    }
    return try getTlcFingerprints(fingerprintStates, getTlcOrder())
  }

  func getFingerprintState(_ state: ValueArray) throws -> ValueArray {
    try toFingerprintState(getViewState(state))
  }

  func fingerprintView(_ state: ValueArray) throws {
    for item in try getViewState(state) { try markFingerprinted(item) }
  }

  func toTlcFingerprint(_ fingerprintState: ValueArray) throws -> UInt64 {
    if isFingerprintedLikeTlc {
      guard fingerprintState.length > 0, case .string(let text) = fingerprintState[0],
        let value = UInt64(text.text)
      else {
        throw TlaEvaluationError("Invalid fingerprint string")
      }
      return value
    }
    return try getViewFingerprint(fingerprintState)
  }

  func forEachViolatedInvariant(
    _ state: ValueArray, _ onViolated: (StateCheck) throws -> Void
  ) throws {
    for index in invariants.indices {
      if try isViolated(index, state, nil) { try onViolated(invariants[index]) }
    }
  }

  func checkReplayedInitialState(
    _ state: ValueArray, _ tracing: Environment, _ addFingerprint: () throws -> Void,
    _ onViolated: ((status: CheckStatus, name: String)) throws -> Void
  ) throws {
    func holdsIn(_ covered: CoveredCheck?, _ expression: Expression, _ scope: Scope?)
      throws -> Bool
    {
      try holdsCheck(covered, expression, getContext(tracing, state, nil, scope))
    }
    let isInModel = try constraints.enumerated().allSatisfy { index, constraint in
      try holdsConstraint(
        getItem(coveredConstraints, index), constraint.expression,
        getContext(tracing, state, nil, constraint.scope))
    }
    if isInModel {
      try countPossible(statePossible, coveredStatePossible, getContext(tracing, state, nil))
      try addFingerprint()
    }
    for (index, invariant) in invariants.enumerated() {
      if try holdsIn(getItem(coveredInvariants, index), invariant.expression, invariant.scope) {
        continue
      }
      try onViolated((status: .invariantViolation, name: invariant.name))
    }
    if let predicate = try properties.initialPredicates.enumerated().first(where: { index, check in
      try !holdsIn(getItem(coveredInitialPredicates, index), check.expression, check.scope)
    })?.element {
      try onViolated((status: .livenessViolation, name: predicate.name))
    }
  }

  func checkReplayedSuccessor(
    _ state: ValueArray, _ next: ValueArray, _ tracing: Environment,
    _ addFingerprint: () throws -> Bool,
    _ isGoingOnAfter: ((status: CheckStatus, name: String)) throws -> Bool
  ) throws -> Bool {
    let isInModel = try isInReplayedModel(state, next, tracing)
    // TLC checks the invariants of a successor it has not seen, even outside the model.
    let isUnseen = isInModel ? try addFingerprint() : true
    let invariant: StateCheck?
    if isUnseen {
      invariant = try invariants.enumerated().first(where: { index, predicate in
        try !holdsCheck(
          getItem(coveredInvariants, index), predicate.expression,
          getContext(tracing, next, nil, predicate.scope))
      })?.element
    } else {
      invariant = nil
    }
    if let invariant, try !isGoingOnAfter((status: .invariantViolation, name: invariant.name)) {
      return false
    }
    let property = try properties.actionProperties.enumerated().first(where: { index, candidate in
      try !holdsCheck(
        getItem(coveredActionProperties, index), candidate.expression,
        getContext(tracing, state, next, candidate.scope))
    })?.element
    guard let property else { return true }
    return try isGoingOnAfter((status: .livenessViolation, name: property.name))
  }

  func findViolatedActionProperty(_ state: ValueArray, _ next: ValueArray)
    throws -> ActionProperty?
  {
    for (index, property) in properties.actionProperties.enumerated() {
      do {
        if let coverage, let check = getItem(coveredActionProperties, index) {
          let covered = try evaluateCovered(coverage, check, state, next)
          if case .boolean(let held) = covered {
            if !held { return property }
            continue
          }
        }
        let value = try evaluate(
          property.action, getContext(environment, state, next, property.scope))
        guard case .boolean(let held) = value else {
          throw TlaEvaluationError(
            "Attempted to evaluate an expression of form [A]_e, but A was not a boolean.\n\(describeRange(property.box))"
          )
        }
        if !held,
          try !holds(
            property.unchanged, getContext(environment, state, next, property.scope), "a subscript")
        {
          return property
        }
      } catch {
        throw try withHeadline(
          setExitCode(error, ExitStatus.livenessViolation),
          MessageCode.actionPropertyEvaluationFailed,
          "Evaluating action property \(property.name) failed.")
      }
    }
    return nil
  }

  func satisfiesActionConstraints(_ state: ValueArray, _ next: State) throws -> Bool {
    if let covered = try satisfiesCovered(coveredActionConstraints, state, next) { return covered }
    for constraint in actionConstraints {
      if try !holdsLikeTlc(constraint.expression, getContext(environment, state, next)) {
        return false
      }
    }
    return true
  }

  func getExcludingConstraints(_ state: ValueArray, _ next: ValueArray) throws -> [String] {
    var excluded: [String] = []
    for (index, constraint) in constraints.enumerated() {
      if try !holdsConstraint(
        getItem(coveredConstraints, index), constraint.expression,
        getContext(environment, next, nil))
      {
        excluded.append(constraint.name)
      }
    }
    for (index, constraint) in actionConstraints.enumerated() {
      if try !holdsConstraint(
        getItem(coveredActionConstraints, index), constraint.expression,
        getContext(environment, state, next))
      {
        excluded.append(constraint.name)
      }
    }
    return excluded.map { name in
      let range = getBodyRange(getRootKey(name, environment), environment)
      return range.map { formatRange($0) } ?? name
    }
  }

  private func countPossible(
    _ items: [NamedExpression], _ covered: [CoveredCheck], _ context: Context
  ) throws {
    if coverage == nil { return try trackPossible(items, runtime, context) }
    for (item, check) in zip(items, covered) {
      _ = try holdsConstraint(check, check.expression, context)
      try recordPossibleCount(item.name, runtime)
    }
  }

  func trackStatePossible(_ state: ValueArray) throws {
    if statePossible.isEmpty { return }
    try countPossible(statePossible, coveredStatePossible, getContext(environment, state, nil))
  }

  func trackActionPossible(_ state: ValueArray, _ next: ValueArray) throws {
    if actionPossible.isEmpty { return }
    try countPossible(actionPossible, coveredActionPossible, getContext(environment, state, next))
  }

  func getReward(_ state: ValueArray?, _ next: ValueArray, _ fallback: Int) throws -> Int {
    guard let reward else { return fallback }
    let value = try evaluate(reward, getContext(environment, state, next))
    guard case .number(let number) = value else {
      throw TlaEvaluationError(getExpectedValue("integer", reward, environment))
    }
    return number
  }

  func findFalsePeriodic() throws -> Expression? {
    guard let periodic else { return nil }
    return try isEqualLikeTlc(
      .boolean(false), evaluate(periodic, getContext(environment, periodicState, nil)))
      ? periodic : nil
  }

  func findPostconditionViolation(_ isAfterViolation: Bool = false) throws -> Postcondition? {
    let modulePostconditions = try getModuleOperators(.postcondition)
    let rejections: [String?] = try config.postconditions.map { name in
      let key = environment.rootKeys.get(name)
      let definition = key.flatMap { getConfigNameDefinition($0, environment) }
      if let key, environment.constants.has(key) || getBuiltin(key, environment) != nil {
        return "The post condition \(name) cannot be a constant."
      }
      guard let definition else {
        return
          "The post condition \(name) specified in the configuration file\nis not defined in the specification."
      }
      if definition.kind == .operatorDef, !definition.params.isEmpty {
        return "TLC requires post condition not to take any argument, but one was given: \(name)"
      }
      let isConstant =
        try !hasBodyValue(definition, environment)
        && hasStartupValue(definition, environment)
      return isConstant ? "The post condition \(name) cannot be a constant." : nil
    }
    let rejection = rejections.compactMap { $0 }.first
    // Deviation from TLC: Tool#checkPostConditionWithContext looks the postconditions up outside its try, so TLC reports a rejected one as an unexpected exception with exit 255 after the run and exit 1 after a liveness violation.
    if let rejection {
      if isAfterViolation { return nil }
      throw setExitCode(TlaEvaluationError(rejection), ExitStatus.configParseError)
    }
    func findViolation(_ name: String, _ key: String) throws -> Postcondition? {
      let definition = getDefinition(key, environment)
      let body = definition.map { getOperatorDefinition($0).body }
      let failure = try getConstantFailure(
        { context in
          try holdsLikeTlc(body ?? createIdentifier(key), context)
        }, environment)
      guard let failure else { return nil }
      let range = getBodyRange(key, environment)
      let location: String
      if let range {
        if let body, body.kind == .number {
          location = " at \(describeNode(body))"
        } else {
          location = " at \(formatRange(range))"
        }
      } else {
        location = ""
      }
      guard let message = failure.message else {
        return Postcondition(
          name: name, code: MessageCode.postconditionFalse,
          message: "Postcondition \(name)\(location) is false.")
      }
      return Postcondition(
        name: name, code: MessageCode.postconditionFailed,
        message: "Evaluating postcondition \(name)\(location) failed.\n\(message)")
    }
    let tracePostconditions: [(name: String, key: String)]
    if let linkTraceOperator, runtime.counterExample != nil {
      tracePostconditions = [try getOperatorKey(linkTraceOperator())]
    } else {
      tracePostconditions = []
    }
    for `operator` in modulePostconditions + tracePostconditions {
      if let violation = try findViolation(`operator`.name, `operator`.key) { return violation }
    }
    if let unwitnessed = try findUnwitnessedPossible() { return unwitnessed }
    for name in config.postconditions {
      if let violation = try findViolation(name, getRootKey(name, environment)) { return violation }
    }
    return nil
  }
}

private func tlaIsImpure(_ environment: Environment) -> Bool {
  isImpure(environment)
}
