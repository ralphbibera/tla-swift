/// tla-ts src/search.ts

typealias EnvironmentSettings = CheckOptions

struct NamedExpression {
  let name: String
  let expression: Expression
  let scope: Scope?
}

struct CoveredCheck {
  let expression: Expression
  let scope: Scope?
  let node: Int
}

enum InvariantParent {
  case state(ValueArray)
  case unchecked
}

struct StateCheck {
  let name: String
  let expression: Expression
  let scope: Scope?
  let conjuncts: [StateConjunct]
}

struct StateConjunct {
  let expression: Expression
  let variables: [Int]?
  let membership: Membership?
}

struct Membership {
  let variable: Int
  let set: Expression
}

struct ActionProperty {
  let name: String
  let expression: Expression
  let scope: Scope?
  let box: Expression
  let action: Expression
  let `subscript`: Expression
  let unchanged: Expression
}

struct SearchSpecification {
  let `init`: Expression?
  let initPredicates: OrderedMap<ObjectIdentifier, Expression>
  let next: Expression?
  let scope: Scope?
  let temporals: [ScopedExpression]
  let isPropertyFairness: Bool
}

struct Properties {
  var initialPredicates: [NamedExpression] = []
  var invariants: [NamedExpression] = []
  var actionProperties: [ActionProperty] = []
  var liveness: [TemporalProperty] = []
}

let searchStart = Point(line: 0, column: 0)

func createIdentifier(_ name: String) -> Expression {
  let expression = Expression(kind: .identifier, location: searchStart)
  expression.name = name
  return expression
}

func createNamedIdentifier(_ name: String, _ environment: Environment) -> NamedExpression {
  NamedExpression(
    name: name, expression: createIdentifier(getRootKey(name, environment)), scope: nil)
}

private let unnamedArgumentKinds: Set<String> = ["name", "property"]

private func createUndefinedNameError(_ kind: String, _ name: String) -> TlaConfigError {
  TlaConfigError(
    "The \(kind) \(name) specified in the configuration file\nis not defined in the specification.")
}

func getConfigOperator(_ kind: String, _ name: String, _ environment: Environment) throws
  -> Definition
{
  let key = environment.rootKeys.get(name)
  guard let definition = key.flatMap({ getConfigNameDefinition($0, environment) }) else {
    throw createUndefinedNameError(kind, name)
  }
  if definition.kind == .operatorDef, !definition.params.isEmpty {
    throw TlaConfigError(
      unnamedArgumentKinds.contains(kind)
        ? "TLC requires \(name) not to take any argument."
        : "TLC requires \(kind) not to take any argument, but one was given: \(name)")
  }
  return definition
}

func hasBodyValue(_ definition: Definition, _ environment: Environment) -> Bool {
  definition.body.kind == .number || definition.body.kind == .string
    || environment.bodyValues.has(definition.body)
}

// TLC's defns holds the definition a configuration file substitutes for a name, not the value processConstantDefns stored for it.
private func getConstantValue(_ key: String, _ definition: Definition, _ environment: Environment)
  throws -> Value?
{
  if environment.constants.has(key) { return environment.constants.get(key) }
  if environment.substitutions.has(key) { return nil }
  if environment.evaluatedOverrides.has(definition) {
    return try getLookupValue(definition, environment)
  }
  return hasBodyValue(definition, environment) || environment.evaluatedSubstitutes.has(definition)
    ? nil : try getStartupValue(definition, environment)
}

private func getValueBuiltin(_ key: String, _ environment: Environment) -> Builtin? {
  environment.constants.has(key) ? nil : getBuiltin(key, environment)
}

private func formatBuiltin(_ builtin: Builtin) throws -> String {
  if let signature = builtin.signature { return "<Java Method: \(signature)>" }
  return try formatValue(builtin.evaluate([], nil))
}

// TLC prints the value with Value#toString, which sorts a set and can't compare elements such as 1 and "s".
private func formatConfigValue(_ value: Value) throws -> String {
  do {
    return try formatValue(value)
  } catch let error as TlaEvaluationError {
    throw createUnexpectedError(try error.message)
  }
}

func getConfigDefinition(_ kind: String, _ name: String, _ environment: Environment) throws
  -> Definition
{
  guard let key = environment.rootKeys.get(name) else { throw createUndefinedNameError(kind, name) }
  if environment.constants.has(key) || getBuiltin(key, environment) != nil {
    throw TlaConfigError("The \(kind) \(name) cannot be a constant.")
  }
  let definition = try getConfigOperator(kind, name, environment)
  if try getConstantValue(key, definition, environment) != nil {
    throw TlaConfigError("The \(kind) \(name) cannot be a constant.")
  }
  return definition
}

private func getConfigPredicate(_ kind: String, _ name: String, _ environment: Environment) throws
  -> Definition?
{
  guard let key = environment.rootKeys.get(name) else { throw createUndefinedNameError(kind, name) }
  if let builtin = getValueBuiltin(key, environment) {
    if builtin.signature == nil, try builtin.evaluate([], nil) === .boolean(true) { return nil }
    throw TlaConfigError("The \(kind) of \(name) is equal to \(try formatBuiltin(builtin))")
  }
  let definition =
    environment.constants.has(key) ? nil : try getConfigOperator(kind, name, environment)
  let value: Value?
  if let definition {
    value = try getConstantValue(key, definition, environment)
  } else {
    value = environment.constants.get(key)
  }
  if let value, value !== .boolean(true) {
    throw TlaConfigError("The \(kind) of \(name) is equal to \(try formatConfigValue(value))")
  }
  return value == nil ? definition : nil
}

func reportInitialStatesProgress(
  _ count: Int, _ onProgress: ((InitialStatesProgress) throws -> Void)?
) throws {
  if count > 1, count & (count - 1) == 0 {
    try onProgress?(InitialStatesProgress(count: count))
  }
}

func reportStartup(
  _ specification: Specification, _ config: ModelConfig,
  _ onProgress: ((CheckProgress) throws -> Void)?
) throws {
  let environment = specification.environment
  environment.runtime.warn = { code, text in
    try onProgress?(.warning(EvaluationWarning(code: code, text: text)))
  }
  try onProgress?(.parsed)
  for override in specification.javaOverrides { try onProgress?(.javaOverride(override)) }
  environment.runtime.usedStartupRandom = false
  try evaluateStartupDefinitions(specification.startupModules, environment)
  for name in config.invariants {
    guard let definition = try getConfigPredicate("invariant", name, environment) else {
      try onProgress?(.constantLevelInvariant(name: name))
      continue
    }
    let levels = try environment.sanyLevels.analyzeDefinition(definition, LevelScope())
    if levels.level >= actionLevel {
      let note =
        levels.params.size == 0
        ? ""
        : "\nNote that a bug can cause TLC to incorrectly report this error.\nIf you believe your TLA+ or PlusCal specification to be correct,\nplease check if this bug described in LevelNode.java starting at line 590ff affects you."
      // TLC names the definition a <- substitutes for the invariant, not the configured name.
      throw setExitCode(
        TlaConfigError(
          "The invariant \(definition.name) is not a state predicate (one with no primes or temporal operators).\(note)"
        ),
        ExitStatus.safetyEvaluationFailure)
    }
  }
}

private func getConjuncts(_ expression: Expression, _ environment: Environment) throws
  -> [Expression]
{
  if expression.kind == .and {
    return try expression.operands.flatMap { try getConjuncts($0, environment) }
  }
  if expression.kind == .identifier, let name = expression.name,
    let definition = getZeroArityBody(name, environment),
    try !hasStartupValue(definition, environment)
  {
    return try getConjuncts(definition.body, environment)
  }
  return [expression]
}

private func createTheoremError(_ theorem: TheoremReference, _ usage: String) -> TlaConfigError {
  TlaConfigError(
    "The operator \(theorem.name), which equals \(formatRange(theorem.range)),\ncannot be used as a \(usage)"
  )
}

private func isTrueValue(
  _ value: Value?, _ reference: Expression, _ key: String, _ environment: Environment,
  _ usage: String
) throws -> Bool {
  let builtin = getValueBuiltin(key, environment)
  // TLC's SpecProcessor binds every Java override in defns, so a state-level one such as Trace has a value there too.
  let description: String?
  if let builtin, builtin.signature != nil {
    description = try formatBuiltin(builtin)
  } else {
    description = try value.map(formatConfigValue)
  }
  guard let description else { return false }
  let name =
    getReferenceName(reference, key, environment) ?? getKeyName(reference.writtenKey ?? key)
  if let value, value === .boolean(false) {
    throw TlaConfigError("The spec is trivially false because \(name) is false.")
  }
  guard let value, value === .boolean(true) else {
    throw TlaConfigError(
      "The operator \(name), which equals \(description),\ncannot be used as a \(usage)")
  }
  return true
}

private func isConstantTrue(_ item: ExpandedExpression, _ environment: Environment, _ usage: String)
  throws -> Bool
{
  let conjunct = item.expression
  if let definition = item.argumentFreeDefinition, conjunct.kind == .apply,
    let key = conjunct.operatorName
  {
    return try isTrueValue(
      getLookupValue(definition, environment), conjunct, key, environment, usage)
  }
  guard conjunct.kind == .identifier, let name = conjunct.name, getSubstitutedName(conjunct) == nil
  else { return false }
  let definition =
    isLocallyResolved(conjunct) || environment.constants.has(name)
    ? nil : getDefinition(name, environment)
  let value: Value?
  if let definition {
    value = try getLookupValue(definition, environment)
  } else {
    value =
      try getLevel(conjunct, item.scope, environment) > constantLevel
      ? nil : evaluate(conjunct, getContext(environment, nil, nil, item.scope))
  }
  return try isTrueValue(value, conjunct, name, environment, usage)
}

func getSpecification(
  _ config: ModelConfig, _ environment: Environment, _ getVariableOrder: () throws -> [String],
  _ onProgress: ((CheckProgress) throws -> Void)?
) throws -> SearchSpecification {
  guard let specification = config.specification else {
    func getOperator(_ name: String?, _ description: String) throws -> Expression? {
      guard let name else { return nil }
      _ = try getConfigDefinition(description, name, environment)
      return createIdentifier(getRootKey(name, environment))
    }
    return try SearchSpecification(
      init: getOperator(config.`init`, "initial predicate"), initPredicates: OrderedMap(),
      next: getOperator(config.next, "next state action"), scope: nil,
      temporals: [], isPropertyFairness: false)
  }
  if config.`init` != nil || config.next != nil {
    throw TlaConfigError(
      "The configuration file cannot specify both INIT/NEXT and SPECIFICATION fields.")
  }
  var initConjuncts: [ExpandedExpression] = []
  var nextActions: [(expression: Expression, scope: Scope?)] = []
  var temporals: [ScopedExpression] = []
  guard let specificationKey = environment.rootKeys.get(specification) else {
    throw createUndefinedNameError("name", specification)
  }
  if let builtin = getValueBuiltin(specificationKey, environment) {
    throw TlaConfigError("The value of \(specification) is equal to \(try formatBuiltin(builtin))")
  }
  let value =
    environment.constants.has(specificationKey)
    ? environment.constants.get(specificationKey)
    : try getConstantValue(
      specificationKey, getConfigOperator("name", specification, environment), environment)
  if let value {
    throw TlaConfigError(
      "The value of \(specification) is equal to \(try formatConfigValue(value))")
  }
  let definition = try getConfigOperator("name", specification, environment)
  let property = config.properties.count == 1 ? config.properties[0] : nil
  var isUntaggedFound = false
  for item in try expandTemporal(getOpDefBody(definition), nil, environment, false) {
    let conjunct = item.expression
    if let theorem = item.theorem { throw createTheoremError(theorem, "spec") }
    // TLC's SpecProcessor#processConfigSpec rejects <<>> and {} as $Tuple and $SetEnumerate, whose arity isn't 0.
    if conjunct.kind == .tuple || conjunct.kind == .setEnumeration, conjunct.elements.isEmpty {
      throw TlaConfigError(
        "The operator \(conjunct.kind == .tuple ? "$Tuple" : "$SetEnumerate") cannot take any argument."
      )
    }
    if try isConstantTrue(item, environment, "spec") { continue }
    // Deviation from TLC: SpecProcessor#processConfigSpec looks an instance's parameter up without its substitute and rejects it as "cannot be used as a spec", where tla-swift takes the substitute.
    let variableIndex =
      conjunct.kind == .identifier && !isLocallyResolved(conjunct)
      ? conjunct.name.flatMap { environment.variableIndex.get($0) } : nil
    if let name = conjunct.name, let variableIndex {
      let range =
        environment.variableLocations.indices.contains(variableIndex)
        ? environment.variableLocations[variableIndex].range : nil
      throw TlaConfigError(
        "The operator \(name), which equals \(range.map { formatRange($0) } ?? name),\ncannot be used as a spec"
      )
    }
    if conjunct.kind == .unboundedQuantifier, conjunct.isTemporal == true {
      throw setExitCode(
        TlaConfigError(
          "TLC does not support temporal existential, nor universal, quantification over state variables."
        ),
        ExitStatus.error)
    }
    if conjunct.kind == .always, let box = conjunct.expression, box.kind == .boxAction,
      let subscriptExpression = box.subscript, let action = box.action
    {
      // Deviation from TLC: SpecProcessor's SubscriptCollector binds each enclosing instance's substitutes in the context outside them all, so it misses a variable two instances down and warns the subscript lacks it.
      let variables = try getSubscriptVariables(subscriptExpression, item.scope, environment)
      if variables == nil {
        try onProgress?(
          .warning(
            EvaluationWarning(
              code: MessageCode.subscriptUndetermined,
              text:
                "TLC could not determine if the subscript of the next-state relation contains\nall state variables. Proceed with fingers crossed."
            )))
      }
      for name in try getVariableOrder() where variables?.contains(name) == false {
        try onProgress?(
          .warning(
            EvaluationWarning(
              code: MessageCode.subscriptMissingVariable,
              text:
                "The subscript of the next-state relation specified by the specification\ndoes not seem to contain the state variable \(name)"
            )))
      }
      if !nextActions.isEmpty {
        throw TlaConfigError(
          "The specification contains more than one conjunct of the form [][Next]_v,\nbut TLC can handle only specifications with one next-state relation."
        )
      }
      nextActions.append((action, item.scope))
      continue
    }
    if conjunct.kind == .always, let inner = conjunct.expression,
      inner.kind != .letIn, inner.kind != .label,
      try getSanyLevel(inner, item.scope, environment) < actionLevel
    {
      throw setExitCode(
        TlaEvaluationError("TLC cannot handle the temporal formula \(describeRange(inner))"),
        ExitStatus.error)
    }
    let level = try getLevelBound(conjunct, item.scope, environment)
    if level == temporalLevel {
      if property.map({ item.path.contains($0) }) != true { isUntaggedFound = true }
      temporals.append(ScopedExpression(expression: conjunct, scope: item.scope))
      continue
    }
    if level == actionLevel {
      throw TlaConfigError(
        "TLC cannot handle this conjunct of the spec:\n\(describeRange(conjunct))")
    }
    initConjuncts.append(item)
  }
  let items = initConjuncts.map { (expression: $0.expression, scope: $0.scope) } + nextActions
  func getName(_ index: Int) -> String { "$specification\(index)" }
  var scope: Scope?
  for (index, item) in items.enumerated() {
    if let itemScope = item.scope {
      scope = Scope(
        name: getName(index),
        binding: .thunk(
          Thunk(
            expression: item.expression, site: nil, scope: itemScope, state: nil, next: nil,
            control: .clear)), parent: scope)
    }
  }
  func getReference(_ expression: Expression, _ scope: Scope?, _ index: Int) -> Expression {
    guard scope != nil else { return expression }
    let identifier = Expression(kind: .identifier, location: expression.location)
    identifier.name = getName(index)
    identifier.resolution = LocalResolution()
    return identifier
  }
  let operands = initConjuncts.enumerated().map {
    getReference($0.element.expression, $0.element.scope, $0.offset)
  }
  let initial: Expression?
  if operands.isEmpty {
    initial = nil
  } else {
    let conjunction = Expression(kind: .and, location: searchStart)
    conjunction.operands = operands
    initial = conjunction
  }
  let initPredicates = OrderedMap<ObjectIdentifier, Expression>()
  for (operand, item) in zip(operands, initConjuncts) {
    initPredicates.set(ObjectIdentifier(operand), item.predicate)
  }
  let next = nextActions.first.map { getReference($0.expression, $0.scope, initConjuncts.count) }
  return SearchSpecification(
    init: initial, initPredicates: initPredicates, next: next, scope: scope,
    temporals: temporals, isPropertyFairness: !temporals.isEmpty && !isUntaggedFound)
}

func getProperties(
  _ config: ModelConfig, _ environment: Environment, _ onProgress: ((CheckProgress) throws -> Void)?
)
  throws -> Properties
{
  var properties = Properties()
  for name in config.properties {
    guard let definition = try getConfigPredicate("property", name, environment) else { continue }
    let body = getOpDefBody(definition)
    if try getSanyLevel(body, nil, environment) == variableLevel {
      try onProgress?(.stateLevelProperty(name: name))
    }
    let bodyFrames = substitutionFrames.get(body) ?? []
    for item in try expandTemporal(body, nil, environment, true) {
      let conjunct = item.expression
      if let theorem = item.theorem { throw createTheoremError(theorem, "property") }
      if try isConstantTrue(item, environment, "property") { continue }
      // Deviation from TLC: SpecProcessor#processConfigProps looks an instance's constant up without its substitute and rejects it as "cannot be used as a property", where tla-swift checks the substitute.
      let partName = item.name ?? name
      let frames =
        bodyFrames
        + item.frames.filter { frame in
          !bodyFrames.contains { $0 === frame }
        }
      func withFrames(_ check: Expression) -> Expression {
        let attached = substitutionFrames.get(check)
        return withExpandedSubstitutions(
          item.substitutions, check,
          frames.filter { frame in
            attached?.contains { $0 === frame } != true
          }, environment)
      }
      if conjunct.kind == .always, let box = conjunct.expression, box.kind == .boxAction,
        let action = box.action, let subscriptExpression = box.subscript
      {
        let expression = withFrames(box)
        let expandedAction = withExpandedSubstitutions(item.substitutions, action, [], environment)
        let unchanged = Expression(kind: .unchanged, location: searchStart)
        unchanged.expression = subscriptExpression
        properties.actionProperties.append(
          ActionProperty(
            name: partName, expression: expression, scope: item.scope, box: box,
            action: expandedAction, subscript: subscriptExpression,
            unchanged: withExpandedSubstitutions(item.substitutions, unchanged, [], environment)))
        continue
      }
      if conjunct.kind == .always, let innerBody = conjunct.expression,
        try getLevelBound(innerBody, item.scope, environment) <= variableLevel
      {
        let substituted = getSubstitutedName(innerBody)
        let invariantName: String
        if let substituted {
          invariantName = getKeyName(substituted)
        } else if innerBody.kind == .identifier, let innerName = innerBody.name {
          invariantName =
            getReferenceName(innerBody, innerName, environment)
            ?? (isLocallyResolved(innerBody) ? nil : environment.definitions.get(innerName)?.name)
            ?? innerName
        } else {
          invariantName = partName
        }
        properties.invariants.append(
          NamedExpression(
            name: invariantName, expression: withFrames(innerBody), scope: item.scope))
        continue
      }
      let level = try getLevelBound(conjunct, item.scope, environment)
      if level < actionLevel {
        properties.initialPredicates.append(
          NamedExpression(
            name: partName, expression: withFrames(conjunct), scope: item.scope))
        continue
      }
      if level == actionLevel {
        let location = describeRange(conjunct)
        let book = "Specifying Systems at https://lamport.azurewebsites.net/tla/book.html"
        let advice: String
        switch conjunct.kind {
        case .boxAction:
          advice =
            "To check that action \(partName) holds in *every* step of the behavior, define a temporal property by applying the \"always\" temporal operator ([]) to the formula at \(location) (compare page 90 of \(book))."
        case .angleAction:
          advice =
            "To check that infinitely many \(partName) steps occur, define a temporal property by applying the \"always eventually\" temporal operator combination ([]<>) to the formula at \(location) (compare page 91 of \(book))."
        default:
          advice =
            "To check that action \(partName) holds in *every* step of the behavior, define a temporal property: Let A be the formula at \(location); rewrite A as [][A]_v, where v is a state function (typically the tuple of variables) (compare page 90 of \(book))."
        }
        throw TlaConfigError(
          "The formula \(partName) at \(location) is an action-level formula (i.e., it contains no temporal operators). Only temporal-level (or state-level) formulas are allowed under PROPERTY or PROPERTIES. \(advice)"
        )
      }
      properties.liveness.append(
        TemporalProperty(expression: conjunct, scope: item.scope, name: name))
    }
  }
  return properties
}

func getScopeExpressions(_ scope: Scope?) -> [Expression]? {
  var expressions: [Expression] = []
  let visited = OrderedSet<ObjectIdentifier>()
  func visit(_ current: Scope?) -> Bool {
    guard let current else { return true }
    let identifier = ObjectIdentifier(current)
    if visited.has(identifier) { return true }
    visited.add(identifier)
    switch current.binding {
    case .thunk(let thunk):
      expressions.append(thunk.expression)
      return visit(thunk.scope) && visit(current.parent)
    case .operator(let value):
      guard case .closure(let closure) = value else { return false }
      expressions.append(closure.body)
      return visit(closure.scope) && visit(current.parent)
    case .value:
      return visit(current.parent)
    }
  }
  return visit(scope) ? expressions : nil
}

func getNamedExpressions(_ kind: String, _ names: [String], _ environment: Environment) throws
  -> [NamedExpression]
{
  try names.compactMap { name in
    try getConfigPredicate(kind, name, environment) == nil
      ? nil : createNamedIdentifier(name, environment)
  }
}

// SANY locates a parenthesized body at the expression inside the parentheses.
func getOperatorBodyRange(_ definition: Definition) -> SourceRange? {
  definition.body.parenthesizedRange != nil
    ? definition.body.location.range ?? definition.bodyRange : definition.bodyRange
}

func getBodyRange(_ name: String, _ environment: Environment) -> SourceRange? {
  guard let definition = getDefinition(name, environment) else { return nil }
  return definition.kind == .operatorDef
    ? getOperatorBodyRange(definition) : definition.location.range
}

func getPossiblePredicates(_ names: [String], _ environment: Environment) throws
  -> [NamedExpression]
{
  let predicates = try names.map { name in
    _ = try getConfigDefinition("possible", name, environment)
    let possible = createNamedIdentifier(name, environment)
    if try getSanyLevel(possible.expression, nil, environment) == temporalLevel {
      throw TlaConfigError(
        "The possible of \(name) is equal to a temporal formula; only state- and action-level predicates are supported"
      )
    }
    return possible
  }
  // TLC's generated _POSSIBLE module defines one operator per listed name, so SANY rejects a name listed twice.
  if Set(names).count != names.count {
    throw setExitCode(
      TlaConfigError(
        "Parsing or semantic analysis failed._POSSIBLE: semantic analysis of generated module failed"
      ),
      ExitStatus.specParseError)
  }
  return predicates
}

private func getMembership(
  _ expression: Expression, _ variables: [Int]?, _ environment: Environment
)
  -> Membership?
{
  guard expression.kind == .apply, expression.operatorName == "\\in", let variables,
    variables.count == 1, let element = expression.args.first,
    element.kind == .identifier, !isLocallyResolved(element),
    let name = element.name, expression.args.count > 1
  else { return nil }
  let set = expression.args[1]
  if environment.variableIndex.get(name) != variables[0] { return nil }
  return getReadVariables(set, environment)?.isEmpty == true
    ? Membership(variable: variables[0], set: set) : nil
}

func getPredicate(_ expression: Expression, _ environment: Environment) -> Expression {
  if expression.kind == .identifier, expression.location.range == nil, let name = expression.name {
    return getZeroArityBody(name, environment)?.body ?? expression
  }
  return expression
}

func getStateChecks(_ named: [NamedExpression], _ environment: Environment) throws -> [StateCheck] {
  try named.map { item in
    let predicate = getPredicate(item.expression, environment)
    let reads = item.scope == nil ? getReadVariables(predicate, environment) : nil
    let isInnerImpure = item.scope == nil && reads == nil
    // TLC evaluates an invariant whole, so one that prints isn't split into conjuncts.
    let expressions = isInnerImpure ? [predicate] : try getConjuncts(item.expression, environment)
    let conjuncts = expressions.map { expression in
      let variables =
        item.scope != nil || expression === predicate
        ? reads : getReadVariables(expression, environment)
      return StateConjunct(
        expression: expression, variables: variables,
        membership: getMembership(expression, variables, environment))
    }
    return StateCheck(
      name: item.name, expression: predicate, scope: item.scope, conjuncts: conjuncts)
  }
}

func isUnchangedFor(_ stateCheck: StateConjunct, _ state: State, _ parent: ValueArray?) -> Bool {
  guard let parent, let variables = stateCheck.variables else { return false }
  for variable in variables {
    switch (state.getAssigned(variable), parent.getAssigned(variable)) {
    case (nil, nil): continue
    case (let item?, let previous?) where item === previous: continue
    default: return false
    }
  }
  return true
}

private func isWideConfigValue(_ value: ConfigValue) -> Bool {
  switch value {
  case .string(let text): return isWideString(text)
  case .set(let elements): return elements.contains(where: isWideConfigValue)
  default: return false
  }
}

// TLC fingerprints a string by the low byte of each character, so it merges states whose strings differ only above U+00FF.
func hasWideString(_ config: ModelConfig, _ environment: Environment) -> Bool {
  let checked = WeakSet<Expression>()
  var resolveName: ((String) -> String)?
  for (_, builtin) in environment.builtins.entries {
    if isDeserializer(builtin.name) {
      resolveName = { getBuiltinName($0, environment) }
      break
    }
  }
  for constant in config.constants {
    if isWideConfigValue(constant.value)
      || constant.args?.contains(where: isWideConfigValue) == true
    {
      return true
    }
  }
  for (_, definition) in environment.definitions.entries {
    if isWideDefinition(definition, checked, resolveName) { return true }
  }
  return false
}
