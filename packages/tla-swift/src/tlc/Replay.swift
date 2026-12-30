/// tla-ts src/tlc/replay.ts, lines 1336-1744

func warnChangedUnchanged(_ environment: Environment, _ index: Int, _ expression: Expression) throws
{
  let name =
    getItem(environment.variables, index)
    ?? getKeyName(environment.variableIndex.entries.first(where: { $0.value == index })?.key ?? "")
  try environment.runtime.warn(
    MessageCode.unchangedVariableChanged,
    "The variable \(name) was changed while it is specified as UNCHANGED at\n\(describeRange(getSubstitutedOccurrence(expression) ?? expression))"
  )
}

// Deviation from TLC: Tool#enabledUnchanged fails on a variable the step leaves unassigned in an application, whose body tla-swift keeps unchanged instead.
func bindUnchangedApplication(
  _ expression: Expression, _ context: Context, _ error: TlaUnassignedError
)
  throws -> (body: Expression, scope: Scope?)
{
  let `operator`: Operator? =
    expression.kind == .apply ? resolveApplyOperator(expression, context) : nil
  guard expression.kind == .apply, let `operator`,
    case .closure(let closure) = `operator`,
    closure.params.count == expression.args.count
  else {
    throw toUnspecifiedSubscriptError(error, context.environment.runtime.version)
  }
  return (
    body: closure.body, scope: try bindOperatorArguments(closure, expression.args, context)
  )
}

func visitUnchanged(
  _ replay: Replay, _ expression: Expression, _ items: ActionItem?, _ scope: Scope?,
  _ partial: State,
  _ parent: Int
) throws -> Bool {
  let index = try getVariable(replay.environment, expression, scope)
  // TLC's getVar resolves a substitute to its variable, so only the occurrence it replaced enters the call stack.
  let framed =
    index == nil ? expression : (getSubstitutedOccurrence(expression) ?? expression)
  return try withFrame(replay, framed) {
    let node = getNode(replay, parent, expression)
    if let index {
      let value: Value?
      if replay.isEnabled {
        value = try evaluateAt(
          replay, node, expression,
          Context(
            environment: replay.environment, scope: scope, state: replay.current, next: partial))
      } else {
        value = replay.current?.getAssigned(index)
      }
      guard let value else { return false }
      if let assigned = partial.getAssigned(index) {
        let sets: ValueArray? = replay.isEnabled ? setTrace.sets : nil
        sets?.push(assigned)
        let isSame =
          try
          (replay.isEnabled
          ? isEqualLikeTlc(assigned, value)
          : isEqualLikeTlc(value, assigned))
        sets?.pop()
        if !isSame {
          try warnChangedUnchanged(replay.environment, index, expression)
          return false
        }
      }
      return try proceedWithValue(replay, items, partial, index, value, node)
    }
    if expression.kind == .tuple {
      let elements = expression.elements
      if elements.isEmpty { return try proceed(replay, items, partial, node) }
      var rest = items
      // TLC's enabledUnchanged conses the other elements first to last, so it checks them last to first.
      for remaining in stride(from: elements.count - 1, to: 0, by: -1) {
        let position = replay.isEnabled ? elements.count - remaining : remaining
        rest = .expression(
          createItem(replay, .unchanged, elements[position], scope, node, rest))
      }
      return try visitUnchanged(replay, elements[0], rest, scope, partial, node)
    }
    if expression.kind == .identifier {
      let binding = lookupScope(scope, expression.name!)
      if case .thunk(let thunk)? = binding {
        return try visitUnchanged(replay, thunk.expression, items, thunk.scope, partial, node)
      }
      let `operator`: Operator?
      if let binding {
        if case .operator(let found) = binding {
          `operator` = found
        } else {
          `operator` = nil
        }
      } else {
        `operator` = resolveEnteredOperator(expression.name!, replay.environment)
      }
      let definition: Definition? =
        binding != nil ? nil : getZeroArityBody(expression.name!, replay.environment)
      // Deviation from TLC: Tool#processUnchanged takes the SubstInNode of an instance's definition for an expression and fails on an unassigned variable.
      if case .closure(let closure)? = `operator`, closure.params.isEmpty {
        let isStartup =
          try definition.map { try hasStartupValue($0, replay.environment) } ?? false
        if !isStartup {
          return try visitUnchanged(
            replay, closure.body, items, closure.scope, partial, node)
        }
      }
    }
    if expression.kind == .apply && expression.resolution?.isSubstitute == true {
      if let closure = getSubstituteClosure(expression, scope) {
        let callScope = try bindOperatorArguments(
          closure,
          expression.args,
          getContext(replay, scope, partial)
        )
        // Tool#processUnchangedImpl0Arity counts a substitute at its declaration's CostModel, as SANY has no application there.
        return try visitUnchanged(
          replay, closure.body, items, callScope, partial, parent)
      }
    }
    let before = try evaluateAt(
      replay, node, expression,
      Context(
        environment: replay.environment, scope: scope, state: replay.current, next: nil))
    let callStack = replay.callStack
    let depth = callStack?.expressions.count ?? 0
    let fingerprint = callStack?.fingerprint
    let after: PartialResult
    if replay.isEnabled {
      after = try replay.environment.runtime.runWithEvalControl(.primed) {
        try evaluateInPartial(replay, node, expression, scope, partial, nil)
      }
    } else {
      after = try evaluateInPartial(replay, node, expression, scope, partial, nullState)
    }
    if case .value(let after) = after {
      return try isEqualLikeTlc(before, after) && proceed(replay, items, partial, node)
    }
    guard case .unassigned(let error) = after else { return false }
    let application = try bindUnchangedApplication(
      expression,
      getContext(replay, scope, partial),
      error
    )
    if let callStack {
      callStack.expressions.removeLast(callStack.expressions.count - depth)
      callStack.isFrozen = false
      callStack.fingerprint = fingerprint
    }
    return try visitUnchanged(
      replay, application.body, items, application.scope, partial, node)
  }
}

private func createReplay(
  _ environment: Environment, _ kind: ReplayKind, _ current: State?,
  _ onState: @escaping (State) throws -> Void,
  _ onIncomplete: ((State) throws -> Bool)? = nil,
  _ generator: SuccessorGenerator? = nil
) -> Replay {
  Replay(
    environment: environment, callStack: environment.callStack, coverage: environment.coverage,
    isInit: kind == .initial, isEnabled: kind == .enabled, current: current, onState: onState,
    onIncomplete: onIncomplete, generator: generator)
}

private struct EnabledFound: Error {}

func replayEnabled(
  _ expression: Expression, _ scope: Scope?, _ state: State?, _ environment: Environment
) throws -> Bool {
  let node = environment.coverage?.current ?? -1
  let replay = createReplay(
    environment,
    .enabled,
    state,
    { _ in
      throw EnabledFound()
    },
    { _ in
      throw EnabledFound()
    }
  )
  let callStack = replay.callStack
  let depth = callStack?.expressions.count ?? 0
  do {
    if expression.kind == .angleAction, expression.location === expression.action?.location {
      let changed = createItem(replay, .changed, expression.`subscript`!, scope, node, nil)
      _ = try visit(
        replay, expression.action!, .expression(changed), scope, getEmptyState(environment), node)
    } else {
      _ = try visit(replay, expression, nil, scope, getEmptyState(environment), node)
    }
    return false
  } catch is EnabledFound {
    if let callStack {
      callStack.expressions.removeLast(callStack.expressions.count - depth)
      callStack.isFrozen = false
    }
    return true
  }
}

func replayInitialStates(
  _ inits: [ReplayAction], _ environment: Environment, _ onState: @escaping (State) throws -> Void,
  _ onIncomplete: ((State) throws -> Bool)? = nil
) throws {
  let first = getItem(inits, 0)
  guard let first else { return }
  let replay = createReplay(environment, .initial, nil, onState, onIncomplete)
  var rest: ActionItem? = nil
  for index in stride(from: inits.count - 1, through: 1, by: -1) {
    let `init` = inits[index]
    rest = .expression(
      createItem(replay, .predicate, `init`.expression, `init`.scope, `init`.node ?? -1, rest))
  }
  _ = try visit(
    replay, first.expression, rest, first.scope, getEmptyState(environment), first.node ?? -1)
}

func isLiteralAction(_ action: ReplayAction) -> Bool {
  literalKinds.contains(action.expression.kind)
}

func getReplayedSuccessors(
  _ action: ReplayAction, _ state: State, _ environment: Environment,
  _ onFull: @escaping ([State]) throws -> Void
) throws -> [State] {
  var successors: [State] = []
  var count = 0
  let node = action.node ?? -1
  try walkSuccessors(
    action, node, state, environment,
    { next in
      if successors.count == getSetBound() { try onFull(successors) }
      successors.append(next)
      count += 1
    })
  let coverage = environment.coverage
  if let coverage, node != -1 { coverage.primary[node] += count }
  return successors
}

func walkSuccessors(
  _ action: ReplayAction, _ node: Int, _ state: State, _ environment: Environment,
  _ onState: @escaping (State) throws -> Void,
  _ onIncomplete: ((State) throws -> Bool)? = nil,
  _ generator: SuccessorGenerator? = nil
) throws {
  // TLC's Tool#getActions binds no LET definition, so its call stack replay builds each value again with its source.
  if environment.callStack != nil {
    var item = action.scope
    while let current = item {
      if case .thunk(let thunk) = current.binding { thunk.cache = nil }
      item = current.parent
    }
  }
  let replay = createReplay(environment, .next, state, onState, onIncomplete, generator)
  _ = try visit(replay, action.expression, nil, action.scope, getEmptyState(environment), node)
}

func getPrimedRanges(_ actions: [ReplayAction], _ environment: Environment) throws -> [SourceRange]
{
  var ranges: [Expression] = []
  let createContext: (Scope?) -> Context = { scope in
    Context(environment: environment, scope: scope, state: nil, next: nil)
  }
  var frames: [Expression] = []
  func collectUnchanged(_ expression: Expression, _ scope: Scope?) throws {
    let occurrence = getNamedOccurrence(expression, frames)
    if let occurrence {
      if environment.variableIndex.has(occurrence.name) { ranges.append(occurrence.expression) }
      return
    }
    if expression.kind == .tuple {
      for element in expression.elements { try collectUnchanged(element, scope) }
      return
    }
    if expression.kind != .identifier { return }
    if environment.variableIndex.has(expression.name!) {
      ranges.append(expression)
      return
    }
    let binding = lookupScope(scope, expression.name!)
    let `operator`: Operator?
    if case .operator(let found)? = binding {
      `operator` = found
    } else if binding != nil {
      `operator` = nil
    } else {
      `operator` = resolveEnteredOperator(expression.name!, environment)
    }
    if case .closure(let closure)? = `operator`, closure.params.isEmpty,
      getEnteredFrames(closure.body, frames).isEmpty
    {
      try collectUnchanged(closure.body, closure.scope)
    }
  }
  func collect(_ expression: Expression, _ scope: Scope?, _ visited: inout Set<ObjectIdentifier>)
    throws
  {
    let entered = getEnteredFrames(expression, frames)
    frames.append(contentsOf: entered)
    try collectExpression(expression, scope, &visited)
    frames.removeLast(entered.count)
  }
  func collectExpression(
    _ expression: Expression, _ scope: Scope?, _ visited: inout Set<ObjectIdentifier>
  ) throws {
    switch expression.kind {
    case .letIn:
      let impure = OrderedSet<ObjectIdentifier>(
        expression.definitions.map { ObjectIdentifier($0) })
      try collect(
        expression.body!,
        bindDefinitions(
          expression.definitions, createContext(scope),
          ReevaluatedDefinitions(impure: impure, streamed: OrderedSet<ObjectIdentifier>())),
        &visited
      )
      return
    case .label:
      try collect(expression.body!, scope, &visited)
      return
    case .selection:
      try collect(expression.expression!, scope, &visited)
      return
    case .functionApplication:
      try collect(expression.function!, scope, &visited)
      return
    case .ifThenElse:
      try collect(expression.consequent!, scope, &visited)
      try collect(expression.alternative!, scope, &visited)
      return
    case .caseOf:
      for arm in expression.arms { try collect(arm.body, scope, &visited) }
      if let other = expression.other { try collect(other, scope, &visited) }
      return
    case .and, .or:
      for operand in expression.operands { try collect(operand, scope, &visited) }
      return
    case .exists, .forall:
      try collect(expression.body!, scope, &visited)
      return
    case .unchanged:
      try collectUnchanged(expression.expression!, scope)
      return
    case .angleAction:
      try collect(expression.action!, scope, &visited)
      return
    case .boxAction:
      try collect(expression.action!, scope, &visited)
      ranges.append(expression.`subscript`!)
      return
    case .identifier, .apply:
      if expression.kind == .apply {
        if expression.operatorName == "=>" {
          for argument in expression.args { try collect(argument, scope, &visited) }
          return
        }
        if expression.operatorName == "=" || expression.operatorName == "\\in" {
          if try getPrimedVariable(environment, expression.args[0], scope, frames) != nil {
            ranges.append(expression)
          }
          return
        }
      }
      let name = expression.kind == .identifier ? expression.name! : expression.operatorName!
      let binding = lookupScope(scope, name)
      if case .thunk(let thunk)? = binding {
        try collect(thunk.expression, thunk.scope, &visited)
        return
      }
      let `operator`: Operator?
      if expression.kind == .apply {
        `operator` = resolveApplyOperator(expression, createContext(scope))
      } else if case .operator(let found)? = binding {
        `operator` = found
      } else if binding != nil {
        `operator` = nil
      } else {
        `operator` = resolveEnteredOperator(name, environment)
      }
      guard case .closure(let closure)? = `operator`,
        !visited.contains(ObjectIdentifier(closure.body))
      else { return }
      let definition = environment.definitions.get(name)
      if definition?.isRecursive == true { return }
      let args = expression.kind == .apply ? expression.args : []
      if closure.params.count != args.count { return }
      visited.insert(ObjectIdentifier(closure.body))
      let callScope = try bindOperatorArguments(closure, args, createContext(scope))
      try collect(closure.body, callScope, &visited)
      visited.remove(ObjectIdentifier(closure.body))
    default:
      return
    }
  }
  for action in actions {
    var visited = Set<ObjectIdentifier>()
    try collect(action.expression, action.scope, &visited)
  }
  return ranges.compactMap { $0.location.range }
}
