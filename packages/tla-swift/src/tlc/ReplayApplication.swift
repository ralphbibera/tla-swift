/// tla-ts src/tlc/replay.ts, lines 1067-1334

func visitApplication(
  _ replay: Replay, _ expression: Expression, _ items: ActionItem?, _ scope: Scope?,
  _ partial: State, _ node: Int
) throws -> Bool {
  let context = getContext(replay, scope, partial)
  switch expression.kind {
  case .identifier:
    return try visitDefined(replay, expression, items, scope, partial, node)
  case .apply:
    if assignmentOperators.contains(expression.operatorName!) && expression.args.count == 2 {
      return try visitAssignment(replay, expression, items, scope, partial, node)
    }
    if expression.operatorName == "=>" && expression.args.count == 2 {
      let condition = try evaluateAt(replay, node, expression.args[0], context)
      guard case .boolean(let truth) = condition else {
        throw createRunError(
          replay.run, try getImpliesConditionMessage(replay.run, condition, expression))
      }
      if truth { return try visit(replay, expression.args[1], items, scope, partial, node) }
      return try proceed(replay, items, partial, node)
    }
    return try visitDefined(replay, expression, items, scope, partial, node)
  case .and:
    return try visitAnd(replay, expression, items, scope, partial, node)
  case .or:
    return try visitOr(replay, expression, items, scope, partial, node)
  case .exists:
    return try visitExists(replay, expression, items, scope, partial, node, context)
  case .forall:
    return try visitForall(replay, expression, items, scope, partial, node, context)
  case .ifThenElse:
    let condition = try evaluateAt(replay, node, expression.condition!, context)
    guard case .boolean(let truth) = condition else {
      throw createRunError(
        replay.run, try getIfConditionMessage(replay.run, condition, expression))
    }
    let branch = truth ? expression.consequent! : expression.alternative!
    return try visit(replay, branch, items, scope, partial, node)
  case .caseOf:
    return try visitCase(replay, expression, items, scope, partial, node, context)
  case .functionApplication:
    return try visitFunctionApplication(replay, expression, items, scope, partial, node, context)
  case .unchanged:
    if !replay.isInit {
      return try visitUnchanged(replay, expression.expression!, items, scope, partial, node)
    }
  case .boxAction:
    if !replay.isInit {
      let isProduced = try visit(replay, expression.action!, items, scope, partial, node)
      let isUnchanged = try visitUnchanged(
        replay, expression.subscript!, items, scope, partial, node)
      return isUnchanged || isProduced
    }
  case .angleAction:
    if !replay.isInit {
      return try visit(
        replay,
        expression.action!,
        .expression(
          try createItem(
            replay,
            .changed,
            expression.subscript!,
            scope,
            getNode(replay, node, expression.subscript!),
            items
          )
        ),
        scope,
        partial,
        node
      )
    }
  default:
    break
  }
  let failure = replay.isEnabled ? try getEnabledFailure(expression) : nil
  if let failure = failure { throw TlaEvaluationError(failure) }
  return try visitValue(
    replay,
    expression,
    try evaluateAt(replay, node, expression, context),
    items,
    partial,
    node
  )
}

private func visitAnd(
  _ replay: Replay, _ expression: Expression, _ items: ActionItem?, _ scope: Scope?,
  _ partial: State, _ node: Int
) throws -> Bool {
  let operands = expression.operands
  if expression.isBulleted == true || operands.count == 2 {
    var rest = items
    for index in stride(from: operands.count - 1, to: 0, by: -1) {
      rest = .expression(try createItem(replay, .predicate, operands[index], scope, node, rest))
    }
    return try visit(replay, operands[0], rest, scope, partial, node)
  }
  let last = operands[operands.count - 1]
  return try visitAt(
    replay,
    getPrefix(expression, operands.count - 1),
    .expression(try createItem(replay, .predicate, last, scope, node, items)),
    scope,
    partial,
    getPrefixNode(replay, node)
  )
}

private func visitOr(
  _ replay: Replay, _ expression: Expression, _ items: ActionItem?, _ scope: Scope?,
  _ partial: State, _ node: Int
) throws -> Bool {
  let operands = expression.operands
  let isWhole = expression.isBulleted == true || operands.count == 2
  let generator = replay.generator
  if let generator = generator {
    let count = isWhole ? operands.count : 2
    let start = Int((generator.random.nextDouble() * Double(count)).rounded(.down))
    let prime = nextPrime(generator.random)
    var isProduced = false
    for attempt in 0..<count {
      let choice = (start + attempt * prime) % count
      let isChoiceProduced: Bool
      if isWhole || choice == 1 {
        isChoiceProduced = try visit(
          replay,
          operands[isWhole ? choice : operands.count - 1],
          items,
          scope,
          partial,
          node
        )
      } else {
        isChoiceProduced = try visitAt(
          replay,
          getPrefix(expression, operands.count - 1),
          items,
          scope,
          partial,
          getPrefixNode(replay, node)
        )
      }
      isProduced = isChoiceProduced || isProduced
      if generator.kept > 0 { return isProduced }
    }
    return isProduced
  }
  if isWhole {
    var isProduced = false
    for index in 0..<operands.count {
      isProduced = try visit(replay, operands[index], items, scope, partial, node) || isProduced
    }
    return isProduced
  }
  let isPrefixProduced = try visitAt(
    replay,
    getPrefix(expression, operands.count - 1),
    items,
    scope,
    partial,
    getPrefixNode(replay, node)
  )
  let isLastProduced = try visit(
    replay,
    operands[operands.count - 1],
    items,
    scope,
    partial,
    node
  )
  return isPrefixProduced || isLastProduced
}

private func visitExists(
  _ replay: Replay, _ expression: Expression, _ items: ActionItem?, _ scope: Scope?,
  _ partial: State, _ node: Int, _ context: Context
) throws -> Bool {
  let generator = replay.generator
  var isProduced = false
  _ = try forEachExistentialBinding(replay, expression.bounds, context, node) { bound in
    isProduced = (try visit(replay, expression.body!, items, bound, partial, node)) || isProduced
    if let generator = generator { return generator.kept > 0 }
    return false
  }
  return isProduced
}

private func visitForall(
  _ replay: Replay, _ expression: Expression, _ items: ActionItem?, _ scope: Scope?,
  _ partial: State, _ node: Int, _ context: Context
) throws -> Bool {
  let coverage = replay.coverage
  var charged: [ChargedBound]? = nil
  if let coverage = coverage {
    charged = try runAt(replay, node) {
      try getChargedBounds(expression.bounds, context, coverage)
    }
  }
  let sets: [BoundElements]
  if let charged = charged {
    sets = charged.map { $0.elements }
  } else {
    sets = try runAt(replay, node) {
      try getBoundElements(expression.bounds, context)
    }
  }
  var advance: (() throws -> Void)? = nil
  if let coverage = coverage, let charged = charged {
    advance = try chargeContexts(coverage, charged)
  }
  let bindings = try getBoundScopes(expression.bounds, sets, context.scope, advance)
  if bindings.count == 0 { return try proceed(replay, items, partial, node) }
  // Deviation from TLC: Tool#getNextStates conses an ActionItemList entry for each element of an action's \A before it evaluates the first, so its memory grows with the bound.
  let rest: ActionItem?
  if bindings.count > 1 {
    rest = .bound(
      BoundItem(
        expression: expression.body!,
        bindings: bindings,
        position: bindings.count - 1,
        node: node,
        frameDepth: replay.coverage?.frames.count ?? 0,
        rest: items
      ))
  } else {
    rest = items
  }
  return try visit(replay, expression.body!, rest, try bindings.getScopeAt(0), partial, node)
}

private func visitCase(
  _ replay: Replay, _ expression: Expression, _ items: ActionItem?, _ scope: Scope?,
  _ partial: State, _ node: Int, _ context: Context
) throws -> Bool {
  func visitArm() throws -> Bool {
    let arm = try expression.arms.first { candidate in
      let value = try evaluateAt(replay, node, candidate.condition, context)
      guard case .boolean(let truth) = value else {
        throw createRunError(replay.run, try getCaseGuardMessage(replay.run, value, candidate.body))
      }
      return truth
    }
    let body = arm?.body ?? expression.other
    guard let body = body else {
      throw createRunError(replay.run, try getCaseOtherMessage(replay.run, expression))
    }
    return try visit(replay, body, items, scope, partial, node)
  }
  // TLC's enabled and getInitStates report the costs of a CASE's guards and arms into the CASE, not their $Pair.
  if replay.isEnabled || replay.isInit, let coverage = replay.coverage, node >= 0 {
    return try runReportedInto(coverage, node, visitArm)
  }
  return try visitArm()
}

private func visitFunctionApplication(
  _ replay: Replay, _ expression: Expression, _ items: ActionItem?, _ scope: Scope?,
  _ partial: State, _ node: Int, _ context: Context
) throws -> Bool {
  let value = try evaluateAt(
    replay,
    node,
    expression.function!,
    replay.isInit ? context : toKeepLazyContext(context)
  )
  let lambda = getLazyFunction(value)
  if lambda == nil && !isFunctionValue(value) {
    throw createRunError(replay.run, try getNonFunctionMessage(replay.run, value, expression))
  }
  let isTuple = expression.args.count > 1
  if let coverage = replay.coverage, isTuple {
    countArgumentTuple(coverage, node, expression)
  }
  let callStack = replay.callStack
  let argument = try runAt(replay, node) {
    guard let callStack = callStack, isTuple else {
      return try evaluateArgument(expression, context)
    }
    let tuple = getArgumentTuple(expression)
    return try withFrame(replay, tuple) {
      let tupleValue = try evaluateArgument(expression, context)
      setSource(callStack, tupleValue, tuple)
      return tupleValue
    }
  }
  let isMember: MemberTest
  if let coverage = replay.coverage {
    isMember = coverage.isMember
  } else {
    isMember = isElementOf
  }
  guard let lambda = lambda else {
    let sets = setTrace.sets
    sets?.push(value)
    let result = try runAt(replay, node) {
      let describeMissing: ((FunctionValue, Value) throws -> String)? =
        getMissingArgumentDescriber(replay.environment.runtime.version).map { describe in
          { functionValue, value in try describe(.object(functionValue), value) }
        }
      return try applyFunctionWith(
        value,
        argument,
        describeMissing,
        isMember,
        false
      )
    }
    sets?.pop()
    guard case .boolean(let truth) = result else {
      throw createRunError(replay.run, try getFunctionResultMessage(replay.run, expression))
    }
    if truth { return try proceed(replay, items, partial, node) }
    return false
  }
  let bound = try runAt(replay, node) {
    try bindLazyArguments(lambda, expression, argument, isMember)
  }
  // TLC's getNextStates uses the function's cost model, unlike getInitStates and enabled.
  let costNode: Int
  if replay.isInit || replay.isEnabled {
    costNode = node
  } else {
    guard let lazyValue = lambda.value else {
      throw TlaEvaluationError("LazyFunctionValue was released")
    }
    costNode = getLazyFunctionNode(lazyValue)
  }
  return try visit(replay, lambda.body, items, bound, partial, costNode)
}
