/// tla-ts src/successors.ts

private func toLabelGuard(_ expression: Expression, _ environment: Environment) -> LabelGuard? {
  guard expression.kind == .apply, expression.operatorName == "=", !isLocallyResolved(expression)
  else { return nil }
  guard let target = getItem(expression.args, 0), let label = getItem(expression.args, 1),
    target.kind == .functionApplication, label.kind == .string
  else { return nil }
  let argument = target.args.count == 1 ? target.args[0] : nil
  guard let argument, argument.kind == .identifier, isLocallyResolved(argument) else { return nil }
  guard let variable = getStaticVariableIndex(target.function!, environment, false) else {
    return nil
  }
  return LabelGuard(
    variable: variable, argument: argument.name!,
    labels: OrderedSet([Array(label.stringValue!.utf16)]), before: nil)
}

private func getConjuncts(_ expression: Expression) -> [Expression] {
  expression.kind == .and ? expression.operands.flatMap(getConjuncts) : [expression]
}

private func isLeadingGuard(_ expression: Expression, _ environment: Environment) -> Bool {
  (expression.kind == .identifier
    || (expression.kind == .apply
      && (expression.operatorName == "=" || expression.operatorName == "#")))
    && isGuard(expression, environment, false)
}

private func compileLeadingGuards(_ guards: [Expression]) -> (SuccessorRun, Scope?, State) throws ->
  Void
{
  let evaluators = EvaluatorCache()
  return { run, scope, partial in
    let context = getContext(run, scope, partial)
    for index in guards.indices {
      let expression = guards[index]
      let value = try evaluateCached(evaluators, index, expression, context)
      if try !holdsValue(run.kind, expression, value) { return }
    }
  }
}

private func getLabelGuard(
  _ expression: Expression, _ environment: Environment, _ visited: OrderedSet<ObjectIdentifier>
) throws -> LabelGuard? {
  let id = ObjectIdentifier(expression)
  if visited.has(id) { return nil }
  visited.add(id)
  if expression.kind == .and {
    let conjuncts = getConjuncts(expression)
    let position = conjuncts.firstIndex {
      !isLeadingGuard($0, environment) || toLabelGuard($0, environment) != nil
    }
    let labelGuard = position.flatMap { toLabelGuard(conjuncts[$0], environment) }
    guard let position, let labelGuard else { return nil }
    return LabelGuard(
      variable: labelGuard.variable, argument: labelGuard.argument, labels: labelGuard.labels,
      before: position == 0 ? nil : compileLeadingGuards(Array(conjuncts.prefix(position))))
  }
  if expression.kind == .or {
    let guards = try expression.operands.map { try getLabelGuard($0, environment, visited) }
    let first = guards.first ?? nil
    let isShared = guards.allSatisfy { labelGuard in
      guard let labelGuard else { return false }
      return labelGuard.before == nil && labelGuard.variable == first?.variable
        && labelGuard.argument == first?.argument
    }
    guard let first, isShared else { return nil }
    let labels = OrderedSet(guards.flatMap { $0?.labels.items ?? [] })
    return LabelGuard(
      variable: first.variable, argument: first.argument, labels: labels, before: nil)
  }
  if expression.kind != .apply || isLocallyResolved(expression) { return nil }
  guard case .closure(let closure)? = resolveGlobalOperator(expression.operatorName!, environment),
    closure.scope == nil
  else { return nil }
  let labelGuard = try getLabelGuard(closure.body, environment, visited)
  let position = closure.params.firstIndex { $0.arity == 0 && $0.name == labelGuard?.argument }
  let argument = position.flatMap { getItem(expression.args, $0) }
  guard let labelGuard, let argument, argument.kind == .identifier, isLocallyResolved(argument)
  else { return nil }
  let before = labelGuard.before
  let bindArguments =
    before == nil ? nil : try compileArgumentScope(closure, expression.args, environment)
  let compiledBefore: ((SuccessorRun, Scope?, State) throws -> Void)?
  if let before, let bindArguments {
    compiledBefore = { run, scope, partial in
      try before(run, try bindArguments(getContext(run, scope, partial), nil), partial)
    }
  } else {
    compiledBefore = nil
  }
  return LabelGuard(
    variable: labelGuard.variable, argument: argument.name!, labels: labelGuard.labels,
    before: compiledBefore)
}

private func getLabel(_ run: SuccessorRun, _ scope: Scope?, _ labelGuard: LabelGuard) -> TlaString?
{
  let binding = lookupScope(scope, labelGuard.argument)
  let functionValue = run.current?.getAssigned(labelGuard.variable)
  guard case .value(let binding)? = binding, let object = functionValue?.object,
    object.kind == .function
  else { return nil }
  let function = object.asFunction
  let position = function.domain.items.firstIndex { $0 === binding.value }
  guard let position, position < function.range.length,
    case .string(let label) = function.range[position]
  else {
    return nil
  }
  return label
}

func compileDisjunction(_ operands: [Expression], _ environment: Environment, _ isInit: Bool)
  throws -> Runner
{
  let runners = try operands.map { try getRunner($0, environment, isInit) }
  let guards = isInit ? [] : try operands.map { try getLabelGuard($0, environment, OrderedSet()) }
  let dispatch = guards.first { $0 != nil } ?? nil
  let dispatched = guards.map { labelGuard in
    labelGuard?.variable == dispatch?.variable && labelGuard?.argument == dispatch?.argument
      ? labelGuard : nil
  }
  return { run, scope, partial, action, isFixed, onComplete in
    let label = dispatch.flatMap { getLabel(run, scope, $0) }
    for index in runners.indices {
      if run.isStopped { break }
      let labelGuard = getItem(dispatched, index) ?? nil
      if let label, let labelGuard, !labelGuard.labels.has(label.units) {
        try labelGuard.before?(run, scope, partial)
        continue
      }
      try runners[index](run, scope, partial, action, isFixed, onComplete)
    }
  }
}

private func compileRandomChoice(_ choices: [Runner]) -> Runner {
  { run, scope, partial, action, isFixed, onComplete in
    guard let generator = run.generator else {
      throw TlaInvariantError("A random choice needs the run's generator")
    }
    let start = (generator.random.nextDouble() * Double(choices.count)).rounded(.down)
    let prime = nextPrime(generator.random)
    for attempt in choices.indices {
      let position = (start + Double(attempt) * Double(prime))
        .truncatingRemainder(dividingBy: Double(choices.count))
      try choices[Int(position)](run, scope, partial, action, isFixed, onComplete)
      if generator.kept > 0 || run.isStopped { return }
    }
  }
}

private func compileRandomExists(_ expression: Expression, _ environment: Environment) throws
  -> Runner
{
  let body = try getRunner(expression.body!, environment, false)
  return { run, scope, partial, action, isFixed, onComplete in
    let context = getContext(run, scope, partial)
    let orders = try mapBoundValues(
      expression.bounds,
      { set in try evaluate(set, context) },
      { value, set in try createBoundOrder(value, set, environment.runtime) })
    let random = try environment.runtime.getRandom()
    _ = try forEachRandomBinding(expression.bounds, orders, scope, random) { boundScope in
      try body(run, boundScope, partial, action, isFixed, onComplete)
      return (run.generator?.kept ?? 0) > 0 || run.isStopped
    }
  }
}

// Deviation from TLC: Tool#getNextStates in -generate throws an UnsupportedOperationException at a CASE, which tla-swift takes as the model checker does.
func compileRandomAction(_ expression: Expression, _ environment: Environment) throws -> Runner? {
  if expression.kind == .exists { return try compileRandomExists(expression, environment) }
  if expression.kind != .or { return nil }
  let runners = try expression.operands.map { try getRunner($0, environment, false) }
  if expression.isBulleted == true { return compileRandomChoice(runners) }
  guard let first = runners.first else { return nil }
  return runners.dropFirst().reduce(first) { compileRandomChoice([$0, $1]) }
}

private func getForallIndex(_ index: Int, _ count: Int) -> Int {
  index == 0 ? 0 : count - index
}

func compileAction(_ expression: Expression, _ environment: Environment, _ isInit: Bool) throws
  -> Runner
{
  try SuccessorsActionCompiler(expression, environment, isInit).compileAction()
}

private final class SuccessorsActionCompiler {
  let expression: Expression
  let environment: Environment
  let isInit: Bool

  init(_ expression: Expression, _ environment: Environment, _ isInit: Bool) {
    self.expression = expression
    self.environment = environment
    self.isInit = isInit
  }

  func getChildRunner(_ node: Expression) throws -> Runner {
    try getRunner(node, environment, isInit)
  }

  func compileAction() throws -> Runner {
    switch expression.kind {
    case .and:
      return try compileConjunction(expression.operands, environment, isInit)
    case .or:
      return try compileDisjunction(expression.operands, environment, isInit)
    case .exists:
      return try compileExists()
    case .forall:
      return try compileForall()
    case .ifThenElse:
      return try compileIf()
    case .caseOf:
      return try compileCase()
    case .letIn:
      return try compileLet()
    case .unchanged:
      return isInit
        ? compileGuard(expression)
        : try successorsCompileUnchanged(expression.expression!, environment)
    case .angleAction:
      return try compileAngleAction()
    case .boxAction:
      return try compileBoxAction()
    case .label:
      return try getChildRunner(expression.body!)
    case .selection:
      return try getChildRunner(expression.expression!)
    case .identifier:
      return successorsCompileIdentifier(expression, environment, isInit)
    case .functionApplication:
      return compileFunctionAction(expression, environment, isInit)
    case .apply:
      return try compileApply()
    case .enabledVariable:
      return try getChildRunner(expression.substitution!)
    default:
      return compileGuard(expression)
    }
  }

  func compileExists() throws -> Runner {
    let body = try getChildRunner(expression.body!)
    if expression.bounds.count == 1, let bound = expression.bounds.first,
      bound.pattern.kind == .name
    {
      let name = bound.pattern.name!
      var cachedSetEvaluator: Evaluator?
      return { [environment] run, scope, partial, action, isFixed, onComplete in
        let context = getContext(run, scope, partial)
        let setValue: Value
        if run.environment.callStack == nil && run.environment.coverage == nil {
          let evaluator = try getCachedEntryEvaluator(
            &cachedSetEvaluator, bound.set, run.environment)
          try checkEngineStack()
          setValue = try evaluator(context)
        } else {
          setValue = try evaluate(bound.set, context)
        }
        let elements = try getQuantifierElements(
          setValue, bound.set, environment.runtime.version)
        let count = try getElementCount(elements)
        var index = 0
        while index < count && !run.isStopped {
          try body(
            run, bindValue(scope, name, getElementAt(elements, index)), partial, action, isFixed,
            onComplete)
          index += 1
        }
      }
    }
    let hoisted = isInit ? nil : getHoistedGuards(expression, environment)
    if let hoisted {
      let rest = try compileConjunction(hoisted.rest, environment, isInit)
      return { [expression] run, scope, partial, action, isFixed, onComplete in
        let sets = try getBoundElements(expression.bounds, getContext(run, scope, partial))
        if try sets.contains(where: { try getElementCount($0) == 0 }) { return }
        let visitor = SuccessorsExistsVisitor(
          sets, hoisted, rest, run, partial, action, isFixed, onComplete)
        try visitor.visit(sets.count - 1, scope)
      }
    }
    return { [expression] run, scope, partial, action, isFixed, onComplete in
      _ = try forEachBinding(expression.bounds, getContext(run, scope, partial)) { boundScope in
        try body(run, boundScope, partial, action, isFixed, onComplete)
        return run.isStopped
      }
    }
  }

  func compileForall() throws -> Runner {
    let source = expression.body!
    let body = try getChildRunner(source)
    let isBodyGuard = isGuard(source, environment, isInit)
    var cachedSourceEvaluator: Evaluator?
    var cachedSetEvaluator: Evaluator?
    func holdsElement(
      _ run: SuccessorRun, _ boundScope: Scope?, _ partial: State, _ action: String?
    )
      throws -> Bool
    {
      if isBodyGuard {
        let context = getContext(run, boundScope, partial)
        let value: Value
        if run.environment.callStack == nil && run.environment.coverage == nil {
          let evaluator = try getCachedEntryEvaluator(
            &cachedSourceEvaluator, source, run.environment)
          try checkEngineStack()
          value = try evaluator(context)
        } else {
          value = try evaluate(source, context)
        }
        return try holdsValue(run.kind, source, value)
      }
      var isHeld = false
      try body(run, boundScope, partial, action, true) { _, _ in isHeld = true }
      return isHeld
    }
    let readLocals =
      !isInit && getReadVariables(expression, environment) != nil
        && !hasBranches(source, environment, OrderedSet())
      ? getReadLocals(expression, noNames) : nil
    let bound = expression.bounds.first
    let boundName =
      expression.bounds.count == 1 && bound?.pattern.kind == .name
      ? bound?.pattern.name : nil
    return { [expression, environment] run, scope, partial, action, _, onComplete in
      let isBoundToValues =
        readLocals?.allSatisfy { name in
          if case .value? = lookupScope(scope, name) { return true }
          return false
        } == true
      if isBoundToValues, let boundName, let bound {
        let context = getContext(run, scope, partial)
        let setValue: Value
        if run.environment.callStack == nil && run.environment.coverage == nil {
          let evaluator = try getCachedEntryEvaluator(
            &cachedSetEvaluator, bound.set, run.environment)
          try checkEngineStack()
          setValue = try evaluator(context)
        } else {
          setValue = try evaluate(bound.set, context)
        }
        let elements = try getQuantifierElements(
          setValue, bound.set, environment.runtime.version)
        let count = try getElementCount(elements)
        // Deviation from TLC: Tool#getNextStates recurses once per element of an action's \A, so TLC overflows its stack on \A i \in 1 .. 20000 : i > 0.
        var index = 0
        while index < count {
          let element = getElementAt(elements, getForallIndex(index, count))
          let boundScope = bindValue(scope, boundName, element)
          if try !holdsElement(run, boundScope, partial, action) { return }
          index += 1
        }
        try onComplete(partial, action)
        return
      }
      let bindings = try getBoundScopes(
        expression.bounds, try getBoundElements(expression.bounds, getContext(run, scope, partial)),
        scope)
      let visitor = SuccessorsForallVisitor(bindings, body, source, run, onComplete)
      if isBoundToValues {
        var index = 0
        while index < bindings.count {
          if try !holdsElement(run, try visitor.getBoundScope(index), partial, action) { return }
          index += 1
        }
        try onComplete(partial, action)
        return
      }
      try visitor.visit(0, partial, action)
    }
  }

  func compileIf() throws -> Runner {
    let consequent = try getChildRunner(expression.consequent!)
    let alternative = try getChildRunner(expression.alternative!)
    let conditionExpression = expression.condition!
    var cachedConditionEvaluator: Evaluator?
    return { [expression] run, scope, partial, action, isFixed, onComplete in
      let context = getContext(run, scope, partial)
      let condition: Value
      if run.environment.callStack == nil && run.environment.coverage == nil {
        let evaluator = try getCachedEntryEvaluator(
          &cachedConditionEvaluator, conditionExpression, run.environment)
        try checkEngineStack()
        condition = try evaluator(context)
      } else {
        condition = try evaluate(conditionExpression, context)
      }
      guard case .boolean(let truth) = condition else {
        throw createRunError(run.kind, getIfConditionMessage(run.kind, condition, expression))
      }
      let branch = truth ? consequent : alternative
      try branch(run, scope, partial, action, isFixed, onComplete)
    }
  }

  func compileCase() throws -> Runner {
    let arms = try expression.arms.map { arm in
      (condition: arm.condition, source: arm.body, body: try getChildRunner(arm.body))
    }
    let other = try expression.other.map(getChildRunner)
    var cachedConditionEvaluators: [Evaluator?] = Array(repeating: nil, count: arms.count)
    return { [expression] run, scope, partial, action, isFixed, onComplete in
      let context = getContext(run, scope, partial)
      let isCacheable = run.environment.callStack == nil && run.environment.coverage == nil
      var matchedBody: Runner?
      for index in 0..<arms.count {
        let candidate = arms[index]
        let value: Value
        if isCacheable {
          let evaluator: Evaluator
          if let existing = cachedConditionEvaluators[index] {
            evaluator = existing
          } else {
            let compiled = try getEntryEvaluator(candidate.condition, run.environment)
            cachedConditionEvaluators[index] = compiled
            evaluator = compiled
          }
          try checkEngineStack()
          value = try evaluator(context)
        } else {
          value = try evaluate(candidate.condition, context)
        }
        if case .boolean(let truth) = value {
          if truth {
            matchedBody = candidate.body
            break
          }
          continue
        }
        throw createRunError(run.kind, getCaseGuardMessage(run.kind, value, candidate.source))
      }
      guard let body = matchedBody ?? other else {
        throw createRunError(run.kind, getCaseOtherMessage(run.kind, expression))
      }
      try body(run, scope, partial, action, isFixed, onComplete)
    }
  }

  func compileLet() throws -> Runner {
    let body = try getChildRunner(expression.body!)
    let reevaluated = getReevaluatedDefinitions(expression.definitions, environment)
    let sites = getLetSites(expression.definitions)
    // TLC's Tool#enabled binds a LET's definitions to lazy values it caches, where Tool#getNextStates evaluates them at every use. Both bind an instance's substitutions with getVal(..., false), which caches nothing.
    let cached =
      environment.boundSubstitutions.lets.has(expression)
      ? reevaluated
      : ReevaluatedDefinitions(
        impure: getUncachedDefinitions(expression.definitions, environment), streamed: OrderedSet())
    return { [expression] run, scope, partial, action, isFixed, onComplete in
      try body(
        run,
        bindDefinitions(
          expression.definitions, getContext(run, scope, partial),
          run.isEnabled ? cached : reevaluated, sites),
        partial, action, isFixed, onComplete)
    }
  }

  func compileAngleAction() throws -> Runner {
    let body = try getChildRunner(expression.action!)
    let subscriptExpression = expression.subscript!
    let unchanged = Expression(kind: .unchanged, location: subscriptExpression.location)
    unchanged.expression = subscriptExpression
    let indexes = getUnchangedVariables(subscriptExpression, environment)?.map(\.index)
    return { run, scope, partial, action, isFixed, onComplete in
      try body(run, scope, partial, action, isFixed) { nextPartial, nextAction in
        let context = getContext(run, scope, nextPartial)
        if !run.isEnabled {
          // TLC evaluates CHANGED items with TLCState.Empty in getNextStates, TLCState.Null in enabled.
          let unchanged = try indexes.flatMap {
            try isUnchangedState($0, context.state, nextPartial)
          }
          let isSame =
            try unchanged
            ?? isReceiverEqual(
              try evaluate(subscriptExpression, toEmptyContext(context)),
              try evaluate(subscriptExpression, toEmptyNextContext(context)))
          if !isSame { try onComplete(nextPartial, nextAction) }
          return
        }
        let isHeld = try holdsUnchanged(run, unchanged, context)
        switch isHeld {
        case .unassigned(let error):
          throw toUnspecifiedSubscriptError(error, run.environment.runtime.version)
        case .held(let held):
          if !held { try onComplete(nextPartial, nextAction) }
        }
      }
    }
  }

  func compileBoxAction() throws -> Runner {
    let subscriptExpression = expression.subscript!
    let runner = try compileDisjunction(
      [expression.action!, getUnchangedWrapper(subscriptExpression, environment, false)],
      environment, isInit)
    if subscriptExpression.kind != .tuple { return runner }
    let enabled = try compileDisjunction(
      [expression.action!, getUnchangedWrapper(subscriptExpression, environment, true)],
      environment, isInit)
    return { run, scope, partial, action, isFixed, onComplete in
      try (run.isEnabled ? enabled : runner)(run, scope, partial, action, isFixed, onComplete)
    }
  }

  func compileApply() throws -> Runner {
    if isAssumeProve(expression) {
      return { [expression] run, _, _, _, _, _ in
        throw createRunError(run.kind, getRelationMessage(run.kind, expression))
      }
    }
    let args = expression.args
    let op = expression.operatorName!
    if isAssignmentOperator(op), let target = getItem(args, 0) {
      let index = getAssignableIndex(target, environment, isInit)
      if let index {
        if op != "=" { return compileMembership(expression) { _, _, _ in index } }
        return try compileConjunction([expression], environment, isInit)
      }
      if isPossiblyAssignable(target, isInit) {
        return compileDynamicAssignment(expression, isInit)
      }
    }
    if !isInit && op == "\\cdot" && args.count == 2 {
      return try compileComposition(expression, environment)
    }
    if op == "=>", let rightExpression = getItem(args, 1) {
      let right = try getChildRunner(rightExpression)
      let leftExpression = args[0]
      var cachedLeftEvaluator: Evaluator?
      return { [expression] run, scope, partial, action, isFixed, onComplete in
        let context = getContext(run, scope, partial)
        let condition: Value
        if run.environment.callStack == nil && run.environment.coverage == nil {
          let evaluator = try getCachedEntryEvaluator(
            &cachedLeftEvaluator, leftExpression, run.environment)
          try checkEngineStack()
          condition = try evaluator(context)
        } else {
          condition = try evaluate(leftExpression, context)
        }
        guard case .boolean(let truth) = condition else {
          throw createRunError(
            run.kind, getImpliesConditionMessage(run.kind, condition, expression))
        }
        if !truth {
          try onComplete(partial, action)
          return
        }
        try right(run, scope, partial, action, isFixed, onComplete)
      }
    }
    return try compileCall(expression, environment, isInit)
  }
}

private final class SuccessorsExistsVisitor {
  let sets: [BoundElements]
  let hoisted: (names: [String], guards: [Expression], rest: [Expression])
  let rest: Runner
  let run: SuccessorRun
  let partial: State
  let action: String?
  let isFixed: Bool
  let onComplete: Continuation

  init(
    _ sets: [BoundElements], _ hoisted: (names: [String], guards: [Expression], rest: [Expression]),
    _ rest: @escaping Runner, _ run: SuccessorRun, _ partial: State, _ action: String?,
    _ isFixed: Bool,
    _ onComplete: @escaping Continuation
  ) {
    self.sets = sets
    self.hoisted = hoisted
    self.rest = rest
    self.run = run
    self.partial = partial
    self.action = action
    self.isFixed = isFixed
    self.onComplete = onComplete
  }

  func visit(_ index: Int, _ boundScope: Scope?) throws {
    if index < 0 {
      try rest(run, boundScope, partial, action, isFixed, onComplete)
      return
    }
    let elements = sets[index]
    let count = try getElementCount(elements)
    var position = 0
    while position < count {
      if run.isStopped { return }
      let elementScope = bindValue(
        boundScope, hoisted.names[index], getElementAt(elements, position))
      if index == sets.count - 1 {
        let guardContext = getContext(run, elementScope, partial)
        if try !hoisted.guards.allSatisfy({ try holds(run, $0, guardContext) }) {
          position += 1
          continue
        }
      }
      try visit(index - 1, elementScope)
      position += 1
    }
  }
}

private final class SuccessorsForallVisitor {
  let bindings: BoundScopes
  let body: Runner
  let source: Expression
  let run: SuccessorRun
  let onComplete: Continuation

  init(
    _ bindings: BoundScopes, _ body: @escaping Runner, _ source: Expression, _ run: SuccessorRun,
    _ onComplete: @escaping Continuation
  ) {
    self.bindings = bindings
    self.body = body
    self.source = source
    self.run = run
    self.onComplete = onComplete
  }

  func getBoundScope(_ index: Int) throws -> Scope? {
    try bindings.getScopeAt(getForallIndex(index, bindings.count))
  }

  func visit(_ index: Int, _ nextPartial: State, _ nextAction: String?) throws {
    if index == bindings.count {
      try onComplete(nextPartial, nextAction)
      return
    }
    if index > 0 && run.isInit && isComplete(nextPartial) {
      var rest = index
      while rest < bindings.count {
        let restContext = getContext(run, try getBoundScope(rest), nextPartial)
        let value = try evaluate(source, restContext)
        if try !holdsValue(run.kind, source, value, false) { return }
        rest += 1
      }
      try onComplete(nextPartial, nextAction)
      return
    }
    try body(run, try getBoundScope(index), nextPartial, nextAction, true) {
      afterPartial, afterAction in
      try self.visit(index + 1, afterPartial, afterAction)
    }
  }
}
