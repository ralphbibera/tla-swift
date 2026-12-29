/// tla-ts src/spec-description.ts, lines 428-719

func getActions(
  _ expression: Expression,
  _ scope: Scope?,
  _ closure: SplitClosure?,
  _ environment: Environment,
  _ instanceActions: OrderedMap<String, InstanceAction>,
  _ context: [(String, Value)],
  _ description: SpecDescription,
  _ definition: Definition? = nil
) throws {
  try checkEngineStack()
  // TLC keeps the actions it added before an exception and adds the call after them.
  func splitCall(_ split: () throws -> Void, _ getAction: () throws -> SpecAction) throws {
    let count = description.actions.count
    try tryCollect(
      split,
      {
        if description.actions.count > count { description.isNextOverlapping = true }
        description.actions.append(try getAction())
      },
      closure
    )
  }
  func createSplitAction() throws -> SpecAction {
    let ranges = getDefinitionRanges(definition)
    return SpecAction(
      name: closure?.closure.name ?? unnamedAction,
      location: expression.location,
      head: ranges?.head,
      body: ranges?.body,
      parameters: try getParameters(closure?.closure, scope),
      context: context,
      expression: expression,
      scope: scope
    )
  }
  if literalKinds.contains(expression.kind) { throw try createRelationError(expression) }
  let predicate = getActionPredicate(expression)
  if predicate !== expression {
    let action = try createSplitAction()
    action.location = predicate.location
    action.body = predicate.location.range
    description.actions.append(action)
    return
  }
  switch expression.kind {
  case .letIn:
    try getActions(
      expression.body!,
      try bindLetDefinitions(expression, scope, environment),
      closure,
      environment,
      instanceActions,
      context,
      description,
      definition
    )
    return
  case .label:
    try getActions(
      expression.body!,
      scope,
      closure,
      environment,
      instanceActions,
      context,
      description,
      definition
    )
    return
  case .selection:
    // TLC's Tool#getActions takes SANY's $Nop as an action of its own.
    if expression.location.range == nil {
      try getActions(
        expression.expression!,
        scope,
        closure,
        environment,
        instanceActions,
        context,
        description,
        definition
      )
      return
    }
    description.actions.append(try createSplitAction())
    return
  case .or:
    for operand in expression.operands {
      try getActions(
        operand,
        scope,
        closure,
        environment,
        instanceActions,
        context,
        description,
        definition
      )
    }
    return
  case .exists:
    let count = description.actions.count
    try tryCollect(
      {
        let names = getBoundNames(expression.bounds)
        let sets = try getSplitElements(expression.bounds, environment, scope)
          .map { BoundElements($0) }
        _ = try forEachBoundElement(expression.bounds, sets, scope) { boundScope in
          try getActions(
            expression.body!,
            boundScope,
            closure,
            environment,
            instanceActions,
            context + (try getBoundValues(names, boundScope)),
            description,
            definition
          )
          return false
        }
        if description.actions.count == count {
          description.actions.append(try createSplitAction())
        }
      },
      {
        description.actions.removeLast(description.actions.count - count)
        description.actions.append(try createSplitAction())
      },
      closure
    )
    return
  default:
    break
  }
  // TLC's getActionsAppl throws a ClassCastException at a parameter in action position.
  // Deviation from TLC: it throws for a parameter bound to an action too, as n in S(n) == [][n]_v, where tla-ts checks n as one action.
  if expression.kind == .identifier,
    isLocallyResolved(expression),
    let binding = lookupScope(scope, expression.name!),
    case .value = binding
  {
    throw try createRelationError(expression)
  }
  // Deviation from TLC: Tool#getActionsAppl casts a variable or a declared constant to an OpDefNode, and the ClassCastException crashes TLC unless an enclosing \E or operator catches it.
  if expression.kind == .identifier,
    !isLocallyResolved(expression),
    environment.variableIndex.has(expression.name!)
      || (environment.constants.has(expression.name!)
        && getDefinition(expression.name!, environment) == nil)
  {
    throw try createRelationError(expression)
  }
  let instanceAction =
    isLocallyResolved(expression)
    ? nil
    : instanceActions.get(getOperatorName(expression) ?? "")
  let called = try resolveClosure(expression, scope, environment)
  let theorem: Expression? = called.flatMap { getAssumeProveBody($0.body) }
  // Deviation from TLC: Tool#getActionsAppl casts a theorem to an OpDefNode, and the ClassCastException crashes TLC unless an enclosing \E or operator catches it.
  if let theorem { throw try createRelationError(theorem) }
  let args = getArguments(expression)
  if called != nil
    && args.contains(where: { $0.kind == .number || $0.kind == .string })
  {
    description.hasLiteralArgument = true
  }
  if let instanceAction,
    !(called.map { untracedExpressions.has($0.body) } ?? false)
  {
    description.actions.append(
      contentsOf: try getInstanceActions(
        instanceAction, expression, scope, called, environment, context))
    return
  }
  let letDefinition = getLocalDefinition(expression, scope)
  let thunk: Thunk? = letDefinition != nil ? specGetThunk(expression, scope) : nil
  if let letDefinition, let thunk {
    func getLetAction() throws -> SpecAction {
      let action = try createSplitAction()
      action.name = letDefinition.name
      let ranges = getDefinitionRanges(letDefinition)
      if let ranges {
        action.head = ranges.head
        action.body = ranges.body
      }
      action.parameters = []
      return action
    }
    if getBodyLiteral(thunk.expression, environment) != nil {
      description.actions.append(try getLetAction())
      return
    }
    try splitCall(
      {
        var site: CodeSite? = nil
        if let thunkSite = thunk.site, case .code(let codeSite) = thunkSite { site = codeSite }
        try getActions(
          thunk.expression,
          thunk.scope,
          SplitClosure(
            closure: Closure(
              name: letDefinition.name,
              params: [],
              body: thunk.expression,
              scope: thunk.scope,
              site: site
            ),
            caller: closure
          ),
          environment,
          instanceActions,
          context,
          description,
          letDefinition
        )
      },
      getLetAction
    )
    return
  }
  let functionBody: Expression?
  if called != nil || isLocallyResolved(expression) {
    functionBody = nil
  } else {
    functionBody = try getEnteredFunctionBody(
      environment.definitions.get(getOperatorName(expression) ?? ""),
      environment
    )
  }
  if let functionBody {
    let action = createAction(getOperatorName(expression) ?? "", functionBody)
    action.context = context
    description.actions.append(action)
    return
  }
  let calledClosure: Closure
  if let called {
    calledClosure = called
  } else {
    let builtin =
      isLocallyResolved(expression)
      ? nil
      : environment.builtins.get(getOperatorName(expression) ?? "")
    let standard: Definition?
    if let builtin {
      standard = try getStandardDefinition(builtin.name, environment)
    } else {
      standard = nil
    }
    let overridden =
      isLocallyResolved(expression)
      ? nil
      : (environment.configuredDefinitions.get(getOperatorName(expression) ?? "")
        ?? (builtin != nil ? nil : environment.definitions.get(getOperatorName(expression) ?? "")))
    if let overridden, overridden.kind == .operatorDef {
      let action = try createSplitAction()
      action.name = overridden.name
      let ranges = getDefinitionRanges(overridden)
      if let ranges {
        action.head = ranges.head
        action.body = ranges.body
      }
      action.parameters = []
      description.actions.append(action)
    } else if let builtin, standard != nil || builtin.arity == 0 {
      let action = try createSplitAction()
      action.name = resolveSynonym(builtin.name)
      action.head = standard?.head
      action.body = standard?.body.location.range
      action.parameters = []
      description.actions.append(action)
    } else {
      description.actions.append(try createSplitAction())
    }
    return
  }
  let operatorName = getOperatorName(expression) ?? ""
  let calledName =
    isLocallyResolved(expression)
    ? calledClosure.name
    : (environment.instanceNames.get(operatorName) ?? calledClosure.name)
  let calledDefinition = getCalledDefinition(expression, scope, environment)
  let namedDefinition =
    isLocallyResolved(expression)
    ? nil
    : environment.definitions.get(operatorName)
  // Deviation from TLC: Tool#getActionsAppl throws a ClassCastException on a call of an overridden constant operator it doesn't enter, which this names by its declaration.
  let namedConstant =
    isLocallyResolved(expression)
    ? nil
    : environment.overriddenOperatorConstants.get(operatorName)
  func getCallAction() -> SpecAction {
    var name: String
    var head: SourceRange? = nil
    var body: SourceRange? = nil
    if let instanceAction {
      name = instanceAction.name
      head = instanceAction.head
      body = instanceAction.body
    } else if let namedConstant {
      name = namedConstant.name
      head = namedConstant.location.range
    } else {
      if let namedDefinition, namedDefinition !== calledDefinition {
        name = namedDefinition.name
      } else {
        name = calledName
      }
      let ranges = getDefinitionRanges(namedDefinition ?? calledDefinition)
      if let ranges {
        head = ranges.head
        body = ranges.body
      }
    }
    return SpecAction(
      name: name,
      location: expression.location,
      head: head,
      body: body,
      parameters: [],
      context: context,
      expression: expression,
      scope: scope
    )
  }
  if try isConstantDefinition(calledClosure, expression, scope, environment)
    || !(try hasConstantArguments(args, scope, environment))
    || (untracedExpressions.has(calledClosure.body)
      && (try resolveClosure(calledClosure.body, calledClosure.scope, environment)) == nil)
  {
    description.actions.append(getCallAction())
    return
  }
  try splitCall(
    {
      let boundScope = try bindSplitArguments(calledClosure, args, scope, environment)
      try getActions(
        calledClosure.body,
        boundScope,
        SplitClosure(
          closure: Closure(
            name: calledName,
            params: calledClosure.params,
            body: calledClosure.body,
            scope: calledClosure.scope,
            site: calledClosure.site,
            definition: calledClosure.definition,
            isScopedAtLookup: calledClosure.isScopedAtLookup
          ),
          caller: closure
        ),
        environment,
        instanceActions,
        context + (try getParameters(calledClosure, boundScope)),
        description,
        calledDefinition
      )
    },
    getCallAction
  )
}
