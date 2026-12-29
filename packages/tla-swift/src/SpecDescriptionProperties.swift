/// tla-ts src/spec-description.ts, lines 721-1049

func findCallActions(
  _ expression: Expression, _ scope: Scope?, _ actions: [SpecAction], _ environment: Environment
) throws -> [SpecAction] {
  try checkEngineStack()
  if expression.kind == .or {
    let operands = try expression.operands.map { operand in
      try findCallActions(operand, scope, actions, environment)
    }
    return operands.contains { $0.isEmpty } ? [] : operands.flatMap { $0 }
  }
  if expression.kind == .exists {
    return try tryCollect(
      {
        let sets = try getSplitElements(expression.bounds, environment, scope)
          .map { BoundElements($0) }
        var found: [SpecAction] = []
        let isMissing = try forEachBoundElement(expression.bounds, sets, scope) { boundScope in
          let called = try findCallActions(expression.body!, boundScope, actions, environment)
          found.append(contentsOf: called)
          return called.isEmpty
        }
        return isMissing ? [] : found
      },
      { [] }
    )
  }
  let called: Closure? =
    isLocallyResolved(expression)
    ? nil
    : try resolveClosure(expression, scope, environment)
  let args = getArguments(expression)
  guard let called,
    called.params.count == args.count,
    try hasConstantArguments(args, scope, environment)
  else {
    return []
  }
  return try tryCollect(
    {
      let values = try args.map { argument in
        try evaluate(argument, getSplitContext(environment, scope))
      }
      let isCalled: (SpecAction) throws -> Bool = { action in
        var bound = action.scope
        var index = values.count - 1
        while index >= 0 {
          guard let current = bound, current.name == called.params[index].name else {
            return false
          }
          let binding = current.binding
          guard case .value(let valueBinding) = binding else { return false }
          guard try isSameValue(valueBinding.value, values[index]) else { return false }
          bound = current.parent
          index -= 1
        }
        return bound === called.scope
      }
      return try actions.filter { action in
        try action.expression === called.body && isCalled(action)
      }
    },
    { [] }
  )
}

// TLC bounds the level of a definition without the substitutions of its instances, so an instance's declaration counts as a variable only by the name of a root variable.
private func isVariableBound(
  _ expression: Expression, _ environment: Environment, _ visited: WeakSet<Definition>
) throws -> Bool {
  let substituted = getSubstitutedName(expression)
  if let substituted { return environment.variableIndex.has(substituted) }
  if expression.kind == .enabled { return true }
  let name = isLocallyResolved(expression) ? nil : getOperatorName(expression)
  if let name, environment.variableIndex.has(name) { return true }
  let definition = name == nil ? nil : getDefinition(name!, environment)
  if let definition, definition.kind == .operatorDef, !visited.has(definition) {
    visited.add(definition)
    if try isVariableBound(definition.body, environment, visited) { return true }
  }
  let children: [Expression]
  if expression.kind == .letIn {
    children =
      expression.definitions
      .filter { item in !isSubstitutionDefinition(item) }
      .flatMap(getDefinitionExpressions)
      + [expression.body!]
  } else {
    children = getChildren(expression)
  }
  return try children.contains { child in try isVariableBound(child, environment, visited) }
}

func describeSpecification(
  _ expression: Expression, _ scope: Scope?, _ environment: Environment,
  _ instanceActions: OrderedMap<String, InstanceAction>, _ description: SpecDescription,
  _ next: inout [NextItem], _ frames: [Expression] = []
) throws {
  func recurse(
    _ inner: Expression, _ innerScope: Scope?, _ innerFrames: [Expression]
  ) throws {
    try checkEngineStack()
    try describeSpecification(
      inner,
      innerScope,
      environment,
      instanceActions,
      description,
      &next,
      innerFrames
    )
  }
  let substitutionFrame = frames.first { frame in frameSubstitutions.has(frame) }
  let createConjunct: (String, Expression, Scope?) -> SpecAction = {
    name, conjunct, conjunctScope in
    let action = createAction(name, withSubstitutionFrames(conjunct, frames), conjunctScope)
    action.location = substitutionFrame?.location ?? conjunct.location
    return action
  }
  let letDefinition = getLocalDefinition(expression, scope)
  let thunk: Thunk? = letDefinition?.kind == .operatorDef ? specGetThunk(expression, scope) : nil
  let isTlc174 = environment.runtime.version == .v174
  let unwrapped: (expression: Expression, scope: Scope?)? =
    thunk != nil || (isTlc174 && expression.kind == .letIn)
    ? nil
    : try unwrapBinding(expression, scope, environment)
  if let unwrapped {
    try recurse(unwrapped.expression, unwrapped.scope, frames)
    return
  }
  let called: Closure?
  if let letDefinition, let thunk {
    let site: CodeSite?
    if let thunkSite = thunk.site, case .code(let codeSite) = thunkSite {
      site = codeSite
    } else {
      site = nil
    }
    called = Closure(
      name: letDefinition.name,
      params: [],
      body: thunk.expression,
      scope: thunk.scope,
      site: site
    )
  } else {
    called = try resolveClosure(expression, scope, environment)
  }
  if let called, getArguments(expression).isEmpty,
    try isConstantDefinition(called, expression, scope, environment)
  {
    return
  }
  let calledFrames: [Expression]
  if let called {
    calledFrames = frames + (substitutionFrames.get(called.body) ?? [])
  } else {
    calledFrames = frames
  }
  let isArgumentFree: Bool
  if let called {
    isArgumentFree =
      called.params.isEmpty
      || (substitutionFrame != nil
        && called.params.allSatisfy { param in environment.instanceParams.has(param.name) })
  } else {
    isArgumentFree = false
  }
  if let called, isArgumentFree {
    let calledScope = try getCallScope(called, expression, scope, environment)
    if !untracedExpressions.has(called.body),
      try getLevelBound(called.body, calledScope, environment) == variableLevel,
      try substitutionFrame == nil
        || isVariableBound(called.body, environment, WeakSet<Definition>())
    {
      let name = isLocallyResolved(expression) ? nil : getOperatorName(expression)
      let written: InstanceAction? =
        expression.kind == .identifier || expression.kind == .apply
        ? instanceActions.get(expression.writtenKey ?? "")
        : nil
      let predicate = getActionPredicate(called.body)
      let action = createConjunct(getKeyName(called.name), called.body, calledScope)
      if let name {
        if substitutionFrame != nil {
          if let written {
            action.name = written.name
            action.head = written.head
            action.body = written.body
          } else if let ranges = getDefinitionRanges(getDefinition(name, environment)) {
            action.head = ranges.head
            action.body = ranges.body
          }
        } else if let instanceAction = instanceActions.get(name) {
          action.name = instanceAction.name
          action.location = instanceAction.location
          action.head = instanceAction.head
          action.body = instanceAction.body
        }
      } else {
        if substitutionFrame != nil || predicate === called.body {
          if let ranges = getDefinitionRanges(letDefinition) {
            action.head = ranges.head
            action.body = ranges.body
          }
        } else {
          if let ranges = getDefinitionRanges(letDefinition) {
            action.head = ranges.head
            action.body = ranges.body
          }
          action.location = predicate.location
          action.body = predicate.location.range
        }
      }
      description.inits.append(action)
      return
    }
    try recurse(called.body, calledScope, calledFrames)
    return
  }
  if let called, !isTlc174, substitutionFrame == nil, expression.kind == .apply,
    called.params.count == expression.args.count,
    getBodyLiteral(called.body, environment) == nil
  {
    try recurse(
      called.body,
      try bindUncachedArguments(called, expression.args, getConstantContext(environment, scope)),
      calledFrames
    )
    return
  }
  let functionBody: Expression? =
    called != nil || isLocallyResolved(expression)
    ? nil
    : try getEnteredFunctionBody(
      environment.definitions.get(getOperatorName(expression) ?? ""),
      environment
    )
  if let functionBody {
    try recurse(functionBody, nil, frames)
    return
  }
  if expression.kind == .and {
    for operand in expression.operands { try recurse(operand, scope, frames) }
    return
  }
  if expression.kind == .always {
    if expression.expression!.kind == .boxAction {
      next.append(
        NextItem(expression: expression.expression!.action!, scope: scope, frames: frames))
      return
    }
    description.temporals.append(createConjunct(unnamedAction, expression, scope))
    return
  }
  let level = try getLevelBound(expression, scope, environment)
  // TLC drops a name whose value is TRUE, though it keeps a formula such as 1 = 1.
  if expression.kind == .identifier,
    level == constantLevel,
    case .boolean(true) = try evaluate(expression, getConstantContext(environment, scope))
  {
    return
  }
  if level <= variableLevel {
    description.inits.append(createConjunct(unnamedAction, expression, scope))
  } else if level == temporalLevel {
    description.temporals.append(createConjunct(unnamedAction, expression, scope))
  }
}

func describeProperty(
  _ configName: String, _ expression: Expression, _ scope: Scope?, _ environment: Environment,
  _ description: PropertyDescription, _ instanceFrame: Expression?
) throws {
  func recurse(
    _ inner: Expression, _ innerScope: Scope?, _ innerFrame: Expression?
  ) throws {
    try checkEngineStack()
    try describeProperty(configName, inner, innerScope, environment, description, innerFrame)
  }
  let createImplied: (Expression) -> SpecAction = { implied in
    let action = createAction(configName, implied)
    action.location = (instanceFrame ?? implied).location
    return action
  }
  let unwrapped = try unwrapBinding(expression, scope, environment)
  if let unwrapped {
    try recurse(unwrapped.expression, unwrapped.scope, instanceFrame)
    return
  }
  let called = try resolveClosure(expression, scope, environment)
  if let called, getArguments(expression).isEmpty,
    try isConstantDefinition(called, expression, scope, environment)
  {
    return
  }
  if let called, called.params.count == getArguments(expression).count,
    getBodyLiteral(called.body, environment) == nil
  {
    try recurse(
      called.body,
      try getCallScope(called, expression, scope, environment),
      instanceFrame ?? getInstanceFrame(called.body)
    )
    return
  }
  if expression.kind == .forall {
    let isEnumerated: Bool = try tryCollect(
      {
        _ = try forEachBinding(expression.bounds, getConstantContext(environment, scope)) {
          boundScope in
          try recurse(expression.body!, boundScope, instanceFrame)
          return false
        }
        return true
      },
      { false }
    )
    if isEnumerated { return }
  }
  if expression.kind == .and {
    for operand in expression.operands { try recurse(operand, scope, instanceFrame) }
    return
  }
  if expression.kind == .always {
    let inner = expression.expression!
    if inner.kind == .boxAction {
      description.impliedActions.append(createImplied(inner))
    } else if try getLevelBound(inner, scope, environment) < actionLevel {
      description.invariants.append(createImplied(inner))
    } else {
      description.impliedTemporals.append(createImplied(expression))
    }
    return
  }
  let level = try getLevelBound(expression, scope, environment)
  if level <= variableLevel {
    description.impliedInits.append(createImplied(expression))
  } else if level == temporalLevel {
    description.impliedTemporals.append(createImplied(expression))
  }
}

func specGetOperatorDefinition(_ name: String, _ environment: Environment) throws -> Definition? {
  let key = getRootKey(name, environment)
  let definition = getDefinition(key, environment)
  if definition?.kind == .operatorDef,
    // TLC's defns gives a name the configuration substitutes the substitute's OpDefNode, not its value.
    try environment.substitutions.has(key) || !isConstantValue(definition, environment)
  {
    return definition
  }
  return nil
}
