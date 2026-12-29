/// tla-ts src/liveness.ts, lines 147-147, 269-463

private let temporalOperators: Set<String> = ["~>", "-+->"]

func getLevel(
  _ expression: Expression,
  _ scope: Scope?,
  _ environment: Environment,
  _ shadowed: Set<String> = [],
  _ bindingLevels: BindingLevels = BindingLevels(),
  _ isLevelBound: Bool = false,
  _ calledDefinitions: CalledDefinitions? = nil
) throws -> Int {
  func getBodyLevel(
    _ binding: AnyObject, _ bindingScope: Scope?, _ body: Expression, _ bodyScope: Scope?
  ) throws -> Int {
    if let known = bindingLevels.get(binding, bindingScope) {
      return isLevelBound ? constantLevel : known
    }
    bindingLevels.set(binding, bindingScope, constantLevel)
    let level = try getLevel(
      body,
      bodyScope,
      environment,
      [],
      bindingLevels,
      isLevelBound,
      calledDefinitions
    )
    bindingLevels.set(binding, bindingScope, level)
    return level
  }
  func getBindingLevel(_ name: String, _ isArgument: Bool) throws -> Int? {
    guard let binding = lookupScope(scope, name) else { return nil }
    switch binding {
    case .value:
      return constantLevel
    case .thunk(let thunk):
      return thunk.isReleased
        ? constantLevel
        : try getBodyLevel(thunk, nil, thunk.expression, thunk.scope)
    case .operator(let operatorValue):
      if case .closure(let closure) = operatorValue,
        !(isArgument && closure.params.count > 0)
      {
        return try getBodyLevel(closure.body, closure.scope, closure.body, closure.scope)
      }
      return constantLevel
    }
  }
  func getGlobalLevel(_ name: String, _ isArgument: Bool) throws -> Int? {
    if environment.variableIndex.has(name) { return variableLevel }
    if environment.constants.has(name) { return constantLevel }
    let definition = getDefinition(name, environment)
    // TLC's getLevelBound counts a theorem's arguments but not its body, and it looks a definition up as the value startup stored for it.
    if let definition, isLevelBound {
      if try environment.theorems.has(name)
        || (try hasStartupValue(definition, environment))
        || (isArgument && getArity(definition) > 0)
      {
        return constantLevel
      }
    }
    if let definition, isLevelBound {
      return try getDefinitionBound(definition, environment, calledDefinitions)
    }
    if let definition { return getDefinitionLevel(definition, environment) }
    let builtin = environment.builtins.get(environment.substitutions.get(name) ?? name)
    if builtin == nil { return nil }
    if isArgument && builtin!.arity > 0 { return constantLevel }
    if builtin!.isActionLevel { return actionLevel }
    return builtin!.isStateLevel && !builtin!.isLevelConstant ? variableLevel : constantLevel
  }
  func getNameLevel(_ name: String, _ node: Expression) throws -> Int {
    // TLC's getLevelBound takes any name a root variable shares for that variable.
    if isLevelBound && environment.variableIndex.has(name) { return variableLevel }
    if shadowed.contains(name) { return constantLevel }
    // TLC's getLevelBound takes an operator argument for a constant.
    let isArgument = isLevelBound && node.kind == .identifier
    if isLocallyResolved(node) {
      return try getBindingLevel(name, isArgument) ?? getGlobalLevel(name, isArgument)
        ?? constantLevel
    }
    return try getGlobalLevel(name, isArgument) ?? getBindingLevel(name, isArgument)
      ?? constantLevel
  }
  func getChildrenLevel(_ node: Expression) throws -> Int {
    var level = constantLevel
    _ = try mapChildren(node) { child, bound in
      level = max(
        level,
        try getLevel(
          child,
          scope,
          environment,
          bound.isEmpty ? shadowed : shadowed.union(bound),
          bindingLevels,
          isLevelBound,
          calledDefinitions
        )
      )
      return child
    }
    return level
  }
  // TLC's getLevelBoundAppl returns 1 for a substituted declaration named like a root variable.
  if isLevelBound && hasSubstitutedName(expression, environment.variableIndex) {
    return variableLevel
  }
  switch expression.kind {
  case .prime, .unchanged, .boxAction, .angleAction:
    return actionLevel
  case .enabled, .enabledVariable:
    return variableLevel
  case .always, .eventually, .weakFairness, .strongFairness:
    return temporalLevel
  case .unboundedQuantifier:
    return try expression.isTemporal == true ? temporalLevel : getChildrenLevel(expression)
  // TLC's level bound counts a LET's definitions, though SANY levels a LET by its body.
  case .letIn:
    if !isLevelBound {
      return try getLevel(
        expression.body!,
        try bindLetDefinitions(expression, scope, environment),
        environment,
        shadowed,
        bindingLevels,
        isLevelBound
      )
    }
    let aliases = expression.definitions.filter { $0.standardDefinition != nil }
    if aliases.isEmpty { return try getChildrenLevel(expression) }
    // TLC's getLevelBound reads a standard operator's TLA+ definition, not the builtin a LET instance's alias forwards to.
    let copy = expression.copy()
    copy.definitions = expression.definitions.filter { $0.standardDefinition == nil }
    var level = try getLevel(
      copy,
      scope,
      environment,
      shadowed.union(Set(aliases.map { $0.name })),
      bindingLevels,
      isLevelBound,
      calledDefinitions
    )
    for alias in aliases {
      for item in getDefinitionExpressions(alias.standardDefinition!) {
        level = max(level, try getBodyLevel(item, nil, item, nil))
      }
    }
    return level
  case .identifier:
    return try getNameLevel(expression.name!, expression)
  case .operatorReference:
    if isLevelBound { return constantLevel }
    return try getNameLevel(expression.operatorName!, expression)
  case .lambda:
    if isLevelBound { return constantLevel }
    return try getChildrenLevel(expression)
  case .apply:
    if temporalOperators.contains(expression.operatorName!) { return temporalLevel }
    if expression.operatorName! == "\\cdot" { return actionLevel }
    let operatorLevel = try getNameLevel(expression.operatorName!, expression)
    let argumentLevels = try expression.args.map { argument in
      try getLevel(
        argument,
        scope,
        environment,
        shadowed,
        bindingLevels,
        isLevelBound,
        calledDefinitions
      )
    }
    var level = operatorLevel
    for argumentLevel in argumentLevels { level = max(level, argumentLevel) }
    let operatorLevels: OperatorLevels?
    if isLevelBound || isLocallyResolved(expression) {
      operatorLevels = nil
    } else {
      operatorLevels = try environment.getOperatorLevels(expression.operatorName!)
    }
    guard let operatorLevels, operatorLevels.formals.count == expression.args.count else {
      return level
    }
    var callLevel = operatorLevels.level
    for index in 0..<argumentLevels.count {
      if getItem(operatorLevels.weights, index) == 1 {
        callLevel = max(callLevel, argumentLevels[index])
      }
    }
    return callLevel
  default:
    return try getChildrenLevel(expression)
  }
}

func getLevelBound(
  _ expression: Expression,
  _ scope: Scope?,
  _ environment: Environment
) throws -> Int {
  try getLevel(expression, scope, environment, [], BindingLevels(), true)
}
