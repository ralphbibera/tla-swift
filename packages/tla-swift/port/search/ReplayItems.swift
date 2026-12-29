/// tla-ts src/tlc/replay.ts, lines 481-764

func proceed(_ replay: Replay, _ items: ActionItem?, _ partial: State, _ node: Int) throws -> Bool {
  let isProduced = try proceedItems(replay, items, partial, node)
  if isProduced, let coverage = replay.coverage, !replay.isInit {
    countCoverage(coverage, node)
  }
  return isProduced
}

private func addState(_ replay: Replay, _ state: State, _ node: Int) throws -> Bool {
  let coverage = replay.coverage
  if let coverage, replay.isInit {
    countCoverage(coverage, node)
    countCoverage(coverage, coverage.roots[node])
  }
  guard let coverage, coverage.frames.count != 0 else {
    try replay.onState(state)
    return true
  }
  let hidden = hideFrames(coverage, 0)
  do {
    defer { restoreFrames(coverage, hidden) }
    try replay.onState(state)
  }
  return true
}

private func getFrameDepth(_ item: ActionItem) -> Int {
  switch item {
  case .expression(let expression): return expression.frameDepth
  case .bound(let bound): return bound.frameDepth
  }
}

private func proceedItems(
  _ replay: Replay, _ items: ActionItem?, _ partial: State, _ node: Int
) throws -> Bool {
  guard let items else {
    if isComplete(partial) { return try addState(replay, partial, node) }
    return try replay.onIncomplete?(partial) ?? false
  }
  let coverage = replay.coverage
  if let coverage, coverage.frames.count > getFrameDepth(items) {
    let hidden = hideFrames(coverage, getFrameDepth(items))
    defer { restoreFrames(coverage, hidden) }
    return try proceedItems(replay, items, partial, node)
  }
  if isComplete(partial) && isAssignedShortcut(replay.environment, replay.run) {
    return try proceedAssigned(replay, items, partial, node)
  }
  let item = try getExpressionItem(items)
  if item.kind == .predicate {
    return try visit(replay, item.expression, item.rest, item.scope, partial, item.node)
  }
  if item.kind == .unchanged {
    return try visitUnchanged(replay, item.expression, item.rest, item.scope, partial, item.node)
  }
  return try isChanged(replay, item, partial) && proceed(replay, item.rest, partial, item.node)
}

func evaluateInPartial(
  _ replay: Replay, _ node: Int, _ expression: Expression, _ scope: Scope?, _ partial: State,
  _ next: State?
) throws -> PartialResult {
  do {
    let value = try evaluateAt(
      replay, node, expression,
      Context(environment: replay.environment, scope: scope, state: partial, next: next))
    return .value(value)
  } catch {
    if replay.isEnabled, let unassigned = error as? TlaUnassignedError {
      return .unassigned(unassigned)
    }
    throw error
  }
}

private func isChanged(_ replay: Replay, _ item: ExpressionItem, _ partial: State) throws -> Bool {
  let before = try evaluateAt(
    replay, item.node, item.expression,
    Context(
      environment: replay.environment, scope: item.scope, state: replay.current, next: nil))
  // TLC evaluates CHANGED items with TLCState.Empty in getNextStates, TLCState.Null in enabled.
  let after = try evaluateInPartial(
    replay,
    item.node,
    item.expression,
    item.scope,
    partial,
    replay.isEnabled ? nullState : nil)
  let afterValue: Value
  switch after {
  case .value(let value):
    afterValue = value
  case .unassigned(let error):
    throw toUnspecifiedSubscriptError(error, replay.environment.runtime.version)
  }
  do {
    return try !isEqualLikeTlc(before, afterValue)
  } catch {
    if let callStack = replay.callStack {
      try freezeCallStack(callStack, [before], error)
    }
    throw error
  }
}

private func proceedAssigned(
  _ replay: Replay, _ items: ActionItem?, _ partial: State, _ node: Int
) throws -> Bool {
  let coverage = replay.coverage
  var item = try items.map(getExpressionItem)
  while let currentItem = item {
    if let coverage, coverage.frames.count > currentItem.frameDepth {
      let hidden = hideFrames(coverage, currentItem.frameDepth)
      defer { restoreFrames(coverage, hidden) }
      return try proceedAssigned(replay, .expression(currentItem), partial, node)
    }
    if currentItem.kind == .unchanged {
      return try visitUnchanged(
        replay, currentItem.expression, currentItem.rest, currentItem.scope, partial,
        currentItem.node)
    }
    let isHeld: Bool
    if currentItem.kind == .changed {
      isHeld = try isChanged(replay, currentItem, partial)
    } else {
      isHeld = try holdsValue(
        replay.run,
        currentItem.expression,
        try evaluateAt(
          replay, currentItem.node, currentItem.expression,
          getContext(replay, currentItem.scope, partial)),
        false)
    }
    if !isHeld {
      if let coverage, replay.isInit { coverage.secondary[coverage.roots[node]] += 1 }
      let current = replay.current
      if let current, currentItem.kind == .predicate,
        currentItem.expression.kind == .unchanged
      {
        let variables = getUnchangedVariables(
          currentItem.expression.expression!, replay.environment)
        let changed: UnchangedVariable?
        if let variables {
          changed = try findChangedVariable(variables, partial, current)
        } else {
          changed = nil
        }
        if let changed {
          try warnChangedUnchanged(replay.environment, changed.index, changed.expression)
        }
      }
      return false
    }
    item = try currentItem.rest.map(getExpressionItem)
  }
  return try addState(replay, partial, node)
}

func visit(
  _ replay: Replay, _ expression: Expression, _ items: ActionItem?, _ scope: Scope?,
  _ partial: State, _ parent: Int
) throws -> Bool {
  return try visitAt(
    replay, expression, items, scope, partial, getNode(replay, parent, expression))
}

func visitAt(
  _ replay: Replay, _ expression: Expression, _ items: ActionItem?, _ scope: Scope?,
  _ partial: State, _ node: Int
) throws -> Bool {
  if expression.kind == .enabledVariable {
    return try visit(replay, expression.substitution!, items, scope, partial, node)
  }
  let coverage = replay.coverage
  let frames = coverage != nil ? substitutionFrames.get(expression) : nil
  let entered: Int
  if let coverage, let frames {
    entered = enterFrames(coverage, frames, node, false)
  } else {
    entered = 0
  }
  guard let coverage, entered != 0 else {
    return try visitFramed(replay, expression, items, scope, partial, node)
  }
  defer { exitFrames(coverage, entered) }
  return try visitFramed(replay, expression, items, scope, partial, node)
}

private func getEnteredReplacement(_ expression: Expression, _ replacement: Expression)
  -> Expression?
{
  if expression.kind == .identifier {
    return replacement.kind == .identifier && expression.name == replacement.name
      ? replacement
      : expression
  }
  let children = getChildren(expression)
  let replaced = getChildren(replacement)
  if children.count != replaced.count { return nil }
  for index in 0..<children.count {
    if children[index] !== replaced[index] { return nil }
  }
  return replacement
}

private func visitFramed(
  _ replay: Replay, _ expression: Expression, _ items: ActionItem?, _ scope: Scope?,
  _ partial: State, _ node: Int
) throws -> Bool {
  return try withFrame(replay, expression) {
    let coverage = replay.coverage
    let substitution: Substitution?
    if let coverage, !replay.isInit, coverage.substitutionNodes.size != 0 {
      substitution = substitutedExpressions.get(expression)
    } else {
      substitution = nil
    }
    let entered: Expression?
    if let substitution {
      entered = getEnteredReplacement(expression, substitution.replacement)
    } else {
      entered = nil
    }
    let substitutionNode: Int
    if let coverage, let substitution, entered != nil {
      substitutionNode = getSubstitutionNode(coverage, substitution, true)
    } else {
      substitutionNode = -1
    }
    if let entered, substitutionNode != -1, substitutionNode != node {
      return try visitApplication(replay, entered, items, scope, partial, substitutionNode)
    }
    switch expression.kind {
    case .letIn:
      let context = getContext(replay, scope, partial)
      let definitions = expression.definitions
      let bound: Scope?
      if let coverage = replay.coverage {
        bound = runAtCoverageNode(coverage, node) {
          bindDefinitions(
            definitions, context,
            ReevaluatedDefinitions(
              impure: OrderedSet(
                (replay.isEnabled && !replay.environment.boundSubstitutions.lets.has(expression)
                  ? definitions.filter { definition in
                    isSubstitutionDefinition(definition) || isCalledCopy(definition)
                  }
                  : definitions).map { ObjectIdentifier($0) }),
              streamed: OrderedSet()))
        }
      } else {
        if replay.isEnabled {
          if replay.environment.boundSubstitutions.lets.has(expression) {
            bound = bindDefinitions(definitions, context, nil)
          } else {
            bound = bindDefinitions(
              definitions, context,
              ReevaluatedDefinitions(
                impure: getUncachedDefinitions(definitions, replay.environment),
                streamed: OrderedSet()))
          }
        } else {
          bound = bindDefinitions(
            definitions, context,
            ReevaluatedDefinitions(
              impure: OrderedSet(
                definitions
                  .filter { definition in definition.kind == .operatorDef }
                  .map { ObjectIdentifier($0) }),
              streamed: OrderedSet(),
              isFunctionRebuilt: true))
        }
      }
      return try visit(replay, expression.body!, items, bound, partial, node)
    case .label:
      return try visit(replay, expression.body!, items, scope, partial, node)
    case .selection:
      return try visit(replay, expression.expression!, items, scope, partial, node)
    default:
      if literalKinds.contains(expression.kind) || isAssumeProve(expression) {
        throw createRunError(replay.run, try getRelationMessage(replay.run, expression))
      }
      return try withFrame(replay, expression) {
        try visitApplication(replay, expression, items, scope, partial, node)
      }
    }
  }
}

func visitValue(
  _ replay: Replay, _ expression: Expression, _ value: Value, _ items: ActionItem?,
  _ partial: State, _ node: Int
) throws -> Bool {
  return try holdsValue(replay.run, expression, value) && proceed(replay, items, partial, node)
}
