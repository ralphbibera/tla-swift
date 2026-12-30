/// tla-ts src/successors.ts

private func isSharedState(_ current: State, _ partial: State, _ context: Context?) -> Bool {
  current === partial || context != nil
}

func compileConjunction(_ operands: [Expression], _ environment: Environment, _ isInit: Bool)
  throws -> Runner
{
  let conjuncts = try operands.map { try toConjunct($0, environment, isInit) }
  // TLC's Tool#getNextStatesAllAssigned passes each element of an UNCHANGED tuple to processUnchanged, which warns, instead of evaluating it.
  let isUnchangedElements = operands.contains { isUnchangedWrapper($0, environment) }
  let conjunction = SuccessorsConjunction(conjuncts, isUnchangedElements)
  return { run, scope, partial, action, _, onComplete in
    try conjunction.runFrom(0, run, scope, partial, action, onComplete)
  }
}

private final class SuccessorsConjunction {
  let conjuncts: [Conjunct]
  let isUnchangedElements: Bool
  let evaluators = EvaluatorCache()
  let restEvaluators = EvaluatorCache()

  init(_ conjuncts: [Conjunct], _ isUnchangedElements: Bool) {
    self.conjuncts = conjuncts
    self.isUnchangedElements = isUnchangedElements
  }

  func runFrom(
    _ start: Int, _ run: SuccessorRun, _ scope: Scope?, _ partial: State, _ action: String?,
    _ onComplete: @escaping Continuation
  ) throws {
    var current = partial
    var context: Context?
    var stateOnlyContext: Context?
    let isShortcut = !isUnchangedElements && isAssignedShortcut(run.environment, run.kind)
    for index in start..<conjuncts.count {
      if index > 0 && isShortcut && isComplete(current) {
        if context == nil { context = getContext(run, scope, current) }
        for rest in index..<conjuncts.count {
          let conjunct = conjuncts[rest]
          let state = run.current
          if let state, case .unchanged(_, let variables, _) = conjunct,
            let changed = try findChangedVariable(variables, current, state)
          {
            try warnChangedUnchanged(run.environment, changed.index, changed.expression)
            return
          }
          let expression = conjunct.expression
          let value = try evaluateCached(restEvaluators, rest, expression, context!)
          if try !holdsValue(run.kind, expression, value, false) {
            try run.onUnsatisfied?(current, expression)
            return
          }
        }
        try onComplete(current, action)
        return
      }
      let conjunct = conjuncts[index]
      switch conjunct {
      case .guard(let expression, let isAction), .assign(_, _, let expression, let isAction):
        let evaluationContext: Context
        if isAction {
          if context == nil { context = getContext(run, scope, current) }
          evaluationContext = context!
        } else {
          if stateOnlyContext == nil {
            stateOnlyContext = Context(
              environment: run.environment, scope: scope, state: run.current, next: nil,
              isNaming: true)
          }
          evaluationContext = stateOnlyContext!
        }
        let value = try evaluateCached(evaluators, index, expression, evaluationContext)
        if case .guard = conjunct {
          if try !holdsValue(run.kind, expression, value) { return }
          continue
        }
        if case .assign(_, let index, _, _) = conjunct {
          if let assigned = current.getAssigned(index) {
            if try !isEqualLikeTlc(assigned, value) { return }
          } else {
            if isSharedState(current, partial, context) {
              current = assign(current, index, value)
            } else {
              current.setAssigned(index, value)
            }
            context = nil
          }
        }
      case .unchanged(_, let variables, let enabledVariables):
        guard let state = run.current else { return }
        var unchanged = isSharedState(current, partial, context) ? nil : current
        for variable in run.isEnabled ? enabledVariables : variables {
          let value =
            try state.getAssigned(variable.index)
            ?? evaluate(variable.expression, getContext(run, scope, current))
          let assigned = (unchanged ?? current).getAssigned(variable.index)
          if let assigned {
            if try !isUnchangedLikeTlc(run, value, assigned) {
              try warnChangedUnchanged(run.environment, variable.index, variable.expression)
              return
            }
          } else {
            if unchanged == nil { unchanged = current.slice() }
            unchanged?.setAssigned(variable.index, value)
          }
        }
        if let unchanged {
          current = unchanged
          context = nil
        }
      case .branch(_, let runner):
        let next = index + 1
        try runner(run, scope, current, action, true) { nextPartial, nextAction in
          try self.runFrom(next, run, scope, nextPartial, nextAction, onComplete)
        }
        return
      }
    }
    try onComplete(current, action)
  }
}

func compileGuard(_ expression: Expression) -> Runner {
  let enabledFailure = getEnabledFailure(expression)
  var cachedEvaluator: Evaluator?
  return { run, scope, partial, action, _, onComplete in
    if run.isEnabled, let enabledFailure { throw createRunError(run.kind, enabledFailure) }
    let context = getContext(run, scope, partial)
    let value: Value
    if run.environment.callStack == nil && run.environment.coverage == nil {
      let evaluator = try getCachedEntryEvaluator(&cachedEvaluator, expression, run.environment)
      try checkEngineStack()
      value = try evaluator(context)
    } else {
      value = try evaluate(expression, context)
    }
    if try holdsValue(run.kind, expression, value) {
      try onComplete(partial, action)
    }
  }
}

func compileMembership(
  _ expression: Expression, _ getIndex: @escaping (SuccessorRun, Scope?, State) throws -> Int
) -> Runner {
  let set = expression.args[1]
  var cachedSetEvaluator: Evaluator?
  return { run, scope, partial, action, _, onComplete in
    let index = try getIndex(run, scope, partial)
    let context = getContext(run, scope, partial)
    let evaluated: Value
    if run.environment.callStack == nil && run.environment.coverage == nil {
      let evaluator = try getCachedEntryEvaluator(&cachedSetEvaluator, set, run.environment)
      try checkEngineStack()
      evaluated = try evaluator(context)
    } else {
      evaluated = try evaluate(set, context)
    }
    let value: Value =
      expression.operatorName == "\\subseteq" ? .object(SubsetValue(evaluated, nil)) : evaluated
    if let assigned = partial.getAssigned(index) {
      if try isElementOf(assigned, value) { try onComplete(partial, action) }
      return
    }
    if !isTlcEnumerable(value) {
      throw createRunError(run.kind, getNotEnumerableMessage(run.kind, expression))
    }
    let generator = run.generator
    let runtime = run.environment.runtime
    if let generator,
      try someRandomElement(
        value, try runtime.getRandom(), runtime.version, nil,
        { element in
          try onComplete(assign(partial, index, element), action)
          return generator.kept > 0 || run.isStopped
        })
    {
      return
    }
    if let value = value.object, value.kind == .set {
      try markSortedSet(.object(value))
      var position = 0
      while position < value.asSet.elements.length && !run.isStopped {
        try onComplete(assign(partial, index, value.asSet.elements[position]), action)
        position += 1
      }
      return
    }
    if let value = value.object, value.kind == .interval {
      let interval = value.asInterval
      var element = interval.low
      while element <= interval.high && !run.isStopped {
        try onComplete(assign(partial, index, .number(element)), action)
        let (next, overflow) = element.addingReportingOverflow(1)
        if overflow { break }
        element = next
      }
      return
    }
    _ = try someStreamedElement(value) { element in
      if !run.isStopped { try onComplete(assign(partial, index, element), action) }
      return run.isStopped
    }
  }
}

func getUnchangedWrapper(
  _ expression: Expression, _ environment: Environment, _ isEnabled: Bool
) -> Expression {
  let wrappers =
    isEnabled && expression.kind == .tuple
    ? environment.enabledUnchangedWrappers : environment.unchangedWrappers
  if let cached = wrappers.get(expression) { return cached }
  let wrapper: Expression
  if expression.kind == .tuple {
    wrapper = Expression(kind: .and, location: expression.location)
    let elements = isEnabled ? toEnabledUnchangedOrder(expression.elements) : expression.elements
    wrapper.operands = elements.map { getUnchangedWrapper($0, environment, isEnabled) }
  } else {
    wrapper = Expression(kind: .unchanged, location: expression.location)
    wrapper.expression = expression
  }
  wrappers.set(expression, wrapper)
  return wrapper
}

private func isUnchangedWrapper(_ expression: Expression, _ environment: Environment) -> Bool {
  expression.kind == .and
    ? expression.operands.contains { isUnchangedWrapper($0, environment) }
    : expression.kind == .unchanged
      && environment.unchangedWrappers.get(expression.expression!) === expression
}

func compileDynamicAssignment(_ expression: Expression, _ isInit: Bool) -> Runner {
  let target = expression.args[0]
  let guardRunner = compileGuard(expression)
  func getIndex(_ run: SuccessorRun, _ scope: Scope?, _ partial: State) throws -> Int {
    try getRuntimeVariableIndex(target, scope, partial, run, !isInit) ?? -1
  }
  let membership = compileMembership(expression, getIndex)
  var cachedValueEvaluator: Evaluator?
  let valueExpression = expression.args[1]
  return { run, scope, partial, action, isFixed, onComplete in
    let index = try getIndex(run, scope, partial)
    if index != -1 && expression.operatorName != "=" {
      try membership(run, scope, partial, action, isFixed, onComplete)
      return
    }
    if index == -1 || partial.getAssigned(index) != nil {
      try guardRunner(run, scope, partial, action, isFixed, onComplete)
      return
    }
    let context = getContext(run, scope, partial)
    let value: Value
    if run.environment.callStack == nil && run.environment.coverage == nil {
      let evaluator = try getCachedEntryEvaluator(
        &cachedValueEvaluator, valueExpression, run.environment)
      try checkEngineStack()
      value = try evaluator(context)
    } else {
      value = try evaluate(valueExpression, context)
    }
    try onComplete(assign(partial, index, value), action)
  }
}

func compileFunctionAction(_ expression: Expression, _ environment: Environment, _ isInit: Bool)
  -> Runner
{
  let describeMissing = getMissingArgumentDescriber(environment.runtime.version)
  let functionExpression = expression.function!
  var cachedFunctionEvaluator: Evaluator?
  var cachedArgEvaluator: Evaluator?
  return { run, scope, partial, action, isFixed, onComplete in
    let context = getContext(run, scope, partial)
    let functionContext = isInit ? context : toKeepLazyContext(context)
    let value: Value
    if run.environment.callStack == nil && run.environment.coverage == nil {
      let evaluator = try getCachedEntryEvaluator(
        &cachedFunctionEvaluator, functionExpression, run.environment)
      try checkEngineStack()
      value = try evaluator(functionContext)
    } else {
      value = try evaluate(functionExpression, functionContext)
    }
    let lambda = getLazyFunction(value)
    if lambda == nil && !isFunctionValue(value) {
      throw createRunError(run.kind, getNonFunctionMessage(run.kind, value, expression))
    }
    let argument: Value
    if expression.args.count == 1 {
      let argExpression = expression.args[0]
      if run.environment.callStack == nil && run.environment.coverage == nil {
        let evaluator = try getCachedEntryEvaluator(
          &cachedArgEvaluator, argExpression, run.environment)
        try checkEngineStack()
        argument = try evaluator(context)
      } else {
        argument = try evaluate(argExpression, context)
      }
    } else {
      argument = .object(
        createTuple(ValueArray(try expression.args.map { try evaluate($0, context) })))
    }
    if let lambda {
      try getRunner(lambda.body, environment, isInit)(
        run, try bindLazyArguments(lambda, expression, argument, isElementOf), partial, action,
        isFixed, onComplete)
      return
    }
    let describe: ((FunctionValue, Value) throws -> String)? = describeMissing.map { describe in
      { function, argument in try describe(.object(function), argument) }
    }
    let result = try applyFunction(value, argument, describe)
    guard case .boolean(let result) = result else {
      throw createRunError(run.kind, getFunctionResultMessage(run.kind, expression))
    }
    if result { try onComplete(partial, action) }
  }
}

private func compileEnabledUnchanged(
  _ expression: Expression, _ environment: Environment, _ runner: @escaping Runner
)
  -> Runner
{
  let definition =
    expression.kind == .identifier && !isLocallyResolved(expression)
    ? getZeroArityBody(expression.name!, environment) : nil
  return { run, scope, partial, action, isFixed, onComplete in
    let index = try getRuntimeVariableIndex(expression, scope, partial, run, false)
    if index == nil, let definition {
      try getRunner(
        getUnchangedWrapper(definition.body, environment, run.isEnabled), environment, false)(
          run, nil, partial, action, isFixed, onComplete)
      return
    }
    guard let index else {
      try runner(run, scope, partial, action, isFixed, onComplete)
      return
    }
    let value = try evaluate(expression, getContext(run, scope, partial))
    guard let assigned = partial.getAssigned(index) else {
      try onComplete(assign(partial, index, value), action)
      return
    }
    if try !isEqualLikeTlc(assigned, value) {
      try warnChangedUnchanged(run.environment, index, expression)
      return
    }
    try onComplete(partial, action)
  }
}

func successorsCompileUnchanged(_ expression: Expression, _ environment: Environment) throws
  -> Runner
{
  let unchanged = getUnchangedWrapper(expression, environment, false)
  let isVariables = getUnchangedVariables(expression, environment) != nil
  if isVariables || expression.kind == .tuple {
    func compileWrapper(_ wrapper: Expression) throws -> Runner {
      try isVariables
        ? compileConjunction([wrapper], environment, false)
        : getRunner(wrapper, environment, false)
    }
    let runner = try compileWrapper(unchanged)
    if expression.kind != .tuple { return runner }
    let enabled = try compileWrapper(getUnchangedWrapper(expression, environment, true))
    return { run, scope, partial, action, isFixed, onComplete in
      try (run.isEnabled ? enabled : runner)(run, scope, partial, action, isFixed, onComplete)
    }
  }
  let definition =
    expression.kind == .identifier && !isLocallyResolved(expression)
    ? getZeroArityBody(expression.name!, environment) : nil
  let runner: Runner = { run, scope, partial, action, isFixed, onComplete in
    if let index = try getRuntimeVariableIndex(expression, scope, partial, run, false) {
      guard let current = run.current else { return }
      let value =
        try current.getAssigned(index) ?? evaluate(expression, getContext(run, scope, partial))
      guard let assigned = partial.getAssigned(index) else {
        try onComplete(assign(partial, index, value), action)
        return
      }
      if try !isUnchangedLikeTlc(run, value, assigned) {
        try warnChangedUnchanged(run.environment, index, expression)
        return
      }
      try onComplete(partial, action)
      return
    }
    let binding = expression.kind == .identifier ? lookupScope(scope, expression.name!) : nil
    if case .thunk(let thunk)? = binding, !thunk.isReleased {
      try getRunner(
        getUnchangedWrapper(thunk.expression, environment, run.isEnabled), environment, false)(
          run, thunk.scope, partial, action, isFixed, onComplete)
      return
    }
    if case .operator(.closure(let local))? = binding, local.params.isEmpty {
      try getRunner(
        getUnchangedWrapper(local.body, environment, run.isEnabled), environment, false)(
          run, local.scope, partial, action, isFixed, onComplete)
      return
    }
    // Deviation from TLC: Tool#processUnchanged takes the SubstInNode of an instance's definition for an expression and fails on an unassigned variable.
    if binding == nil, let definition, try !hasStartupValue(definition, environment) {
      try getRunner(
        getUnchangedWrapper(definition.body, environment, run.isEnabled), environment, false)(
          run, nil, partial, action, isFixed, onComplete)
      return
    }
    let context = getContext(run, scope, partial)
    if expression.kind == .apply && expression.resolution?.isSubstitute == true,
      let substitute = getSubstituteClosure(expression, scope)
    {
      try getRunner(
        getUnchangedWrapper(substitute.body, environment, run.isEnabled), environment, false)(
          run, try bindOperatorArguments(substitute, expression.args, context), partial, action,
          isFixed,
          onComplete)
      return
    }
    let isHeld =
      run.isEnabled
      ? try holdsEnabledUnchanged(expression, context) : try holdsUnchanged(run, unchanged, context)
    switch isHeld {
    case .held(let held):
      if held { try onComplete(partial, action) }
    case .unassigned(let error):
      let application = try bindUnchangedApplication(expression, context, error)
      try getRunner(
        getUnchangedWrapper(application.body, environment, run.isEnabled), environment, false)(
          run, application.scope, partial, action, isFixed, onComplete)
    }
  }
  return environment.enabledSubstitutions.has(expression)
    ? compileEnabledUnchanged(expression, environment, runner) : runner
}

func compileCall(_ expression: Expression, _ environment: Environment, _ isInit: Bool) throws
  -> Runner
{
  let name = expression.operatorName!
  let guardRunner = compileGuard(expression)
  let global = isLocallyResolved(expression) ? nil : resolveGlobalOperator(name, environment)
  if case .builtin? = global { return guardRunner }
  if case .closure(let global)? = global, getBodyLiteral(global.body, environment) != nil {
    return guardRunner
  }
  if case .closure(let global)? = global {
    let bindArguments = try compileArgumentScope(global, expression.args, environment)
    let actionName = environment.instanceNames.get(name) ?? global.name
    let called = getCalledBody(expression, global.body, environment)
    return { run, scope, partial, action, isFixed, onComplete in
      let context = getContext(run, scope, partial)
      if let called, let scope {
        try getRunner(called, environment, isInit)(
          run, try bindArguments(context, scope), partial, isFixed ? action : actionName, isFixed,
          onComplete)
        return
      }
      try getRunner(global.body, environment, isInit)(
        run, try bindArguments(context, nil), partial, isFixed ? action : actionName, isFixed,
        onComplete)
    }
  }
  return { run, scope, partial, action, isFixed, onComplete in
    let context = getContext(run, scope, partial)
    guard case .closure(let op)? = resolveApplyOperator(expression, context),
      getBodyLiteral(op.body, environment) == nil
    else {
      try guardRunner(run, scope, partial, action, isFixed, onComplete)
      return
    }
    try checkEngineStack()
    try getRunner(op.body, environment, isInit)(
      run, try bindOperatorArguments(op, expression.args, context), partial,
      isFixed ? action : name,
      isFixed, onComplete)
  }
}

func successorsCompileIdentifier(
  _ expression: Expression, _ environment: Environment, _ isInit: Bool
) -> Runner {
  let name = expression.name!
  let guardRunner = compileGuard(expression)
  let definition = isLocallyResolved(expression) ? nil : getZeroArityBody(name, environment)
  let actionName = definition.map { environment.instanceNames.get(name) ?? $0.name }
  let called = definition.flatMap { getCalledBody(expression, $0.body, environment) }
  let hasLiteralBody = definition.flatMap { getBodyLiteral($0.body, environment) } != nil
  // TLC's lookup gives a name the configuration substitutes the substitute's OpDefNode, not its value.
  let isSubstituted = !isLocallyResolved(expression) && environment.substitutions.has(name)
  let variableIndex = isLocallyResolved(expression) ? nil : environment.variableIndex.get(name)
  let isDefinitionReference = expression.resolution?.isDefinition == true
  let functionDefinition =
    isLocallyResolved(expression) || isSubstituted
    ? nil : environment.definitions.get(name)
  return { run, scope, partial, action, isFixed, onComplete in
    let binding = lookupScope(scope, name)
    // TLC's getNextStates takes a LET definition's literal body and an argument's LazyValue#getCachedValue as a value, where enabled enters both.
    var isCached = false
    if case .thunk(let thunk)? = binding, !thunk.isReleased, !isDefinitionReference, !run.isEnabled
    {
      isCached = try hasCachedValue(thunk, getContext(run, scope, partial))
    }
    if case .thunk(let thunk)? = binding, !thunk.isReleased,
      run.isEnabled || (!isCached && getBodyLiteral(thunk.expression, environment) == nil)
    {
      try checkEngineStack()
      try getRunner(thunk.expression, environment, isInit)(
        run, thunk.scope, partial, action, isFixed, onComplete)
      return
    }
    if case .operator(.closure(let op))? = binding, op.params.isEmpty {
      try checkEngineStack()
      try getRunner(op.body, environment, isInit)(
        run, op.scope, partial, action, isFixed, onComplete)
      return
    }
    if case .value(let bound)? = binding, let argument = bound.argument {
      throw createRunError(run.kind, getRelationMessage(run.kind, argument))
    }
    let boundValue: Value?
    switch binding {
    case .value(let bound): boundValue = bound.value
    case .thunk(let thunk):
      boundValue = getBodyLiteral(thunk.expression, environment) ?? (isCached ? thunk.cache : nil)
    default: boundValue = nil
    }
    if let boundValue {
      if case .boolean = boundValue {
      } else {
        throw try createBoundValueError(run.kind, expression, boundValue)
      }
    }
    let functionBody =
      binding != nil ? nil : try getEnteredFunctionBody(functionDefinition, environment)
    if let functionBody {
      try checkEngineStack()
      try getRunner(functionBody, environment, isInit)(
        run, nil, partial, action, isFixed, onComplete)
      return
    }
    let useGuard: Bool
    if binding != nil {
      useGuard = true
    } else if let definition {
      useGuard =
        try expression.location.range != nil && !isSubstituted
        && (hasLiteralBody || hasStartupValue(definition, environment))
    } else {
      useGuard = true
    }
    if useGuard {
      let lookupState = isInit ? partial : run.isEnabled ? run.current : nil
      if binding == nil, let variableIndex, let lookupState,
        lookupState.getAssigned(variableIndex) == nil
      {
        throw createUnassignedConjunctError(run.environment, run.kind, expression, variableIndex)
      }
      try guardRunner(run, scope, partial, action, isFixed, onComplete)
      return
    }
    if let called, let scope {
      try checkEngineStack()
      try getRunner(called, environment, isInit)(
        run, scope, partial, isFixed ? action : actionName, isFixed, onComplete)
      return
    }
    try checkEngineStack()
    try getRunner(definition!.body, environment, isInit)(
      run, nil, partial, isFixed ? action : actionName, isFixed, onComplete)
  }
}
