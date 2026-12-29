/// tla-ts src/successors.ts

private func getComposedStates(
  _ first: Runner, _ scope: Scope?, _ state: State?, _ partial: State, _ environment: Environment
) throws -> [State] {
  let run = SuccessorRun(
    environment: environment, isInit: false, isEnabled: false, current: state,
    isStopped: false, generator: nil, successors: 0, initPredicates: nil)
  var states: [State] = []
  try environment.runtime.runWithEvalControl(.clear) {
    try first(run, scope, partial, nil, false) { next, _ in states.append(next) }
  }
  return states
}

func compileComposition(_ expression: Expression, _ environment: Environment) throws -> Runner {
  let guardRunner = compileGuard(expression)
  let first = try getRunner(expression.args[0], environment, false)
  let second = try getRunner(expression.args[1], environment, false)
  return { run, scope, partial, action, isFixed, onComplete in
    if !isActionCompositionEnabled(environment.runtime) {
      try guardRunner(run, scope, partial, action, isFixed, onComplete)
      return
    }
    let state = run.current
    let composed = State.unassignedState(partial.length)
    for index in 0..<partial.length {
      if partial.getAssigned(index) != nil {
        composed.setAssigned(index, state?.getAssigned(index))
      }
    }
    let intermediates = try getComposedStates(first, scope, state, composed, environment)
    // Deviation from TLC: Worker finds no deadlock where only A takes a step, since it counts the intermediate states as generated.
    if !run.isEnabled { try run.onGenerated?(intermediates.count) }
    for intermediate in intermediates {
      if run.isStopped { break }
      run.current = intermediate
      try second(run, scope, partial, action, isFixed) { next, _ in
        // Deviation from TLC: Tool#getNextStates checks the action items after A \cdot B in both s -A-> t and t -B-> u, where tla-swift checks them in s -> u.
        run.current = state
        try onComplete(next, action)
        run.current = intermediate
      }
    }
    run.current = state
  }
}

func holdsComposition(_ first: Expression, _ second: Expression, _ context: Context) throws -> Bool
{
  let environment = context.environment
  let intermediates = try getComposedStates(
    try getRunner(first, environment, false), context.scope, context.state,
    getEmptyState(environment),
    environment)
  // Deviation from TLC: Tool#eval casts the value of B to a BoolValue, and the ClassCastException crashes TLC.
  return try intermediates.contains { intermediate in
    var composed = context
    composed.state = intermediate
    return try expectBooleanBody(try evaluate(second, composed), second)
  }
}

func compileEnabled(_ action: Expression) throws -> Evaluator {
  { context in .boolean(try isEnabled(action, context)) }
}

func isEnabled(_ expression: Expression, _ context: Context) throws -> Bool {
  let state = context.state
  let environment = context.environment
  let runtime = environment.runtime
  let outerControl = runtime.evalControl
  runtime.evalControl = .enabled
  defer { runtime.evalControl = outerControl }
  if environment.callStack != nil || environment.coverage != nil {
    return try replayEnabled(expression, context.scope, state, environment)
  }
  let run = SuccessorRun(
    environment: environment, isInit: false, isEnabled: true, current: state, isStopped: false,
    generator: nil, successors: 0, initPredicates: nil)
  try getRunner(expression, environment, false)(
    run, context.scope, getEmptyState(environment), nil, false
  ) { _, _ in
    run.isStopped = true
  }
  return run.isStopped
}

func forEachInitialState(
  _ expression: Expression, _ environment: Environment, _ onState: (ValueArray) throws -> Bool,
  _ scope: Scope? = nil, _ initPredicates: OrderedMap<ObjectIdentifier, Expression>? = nil,
  _ onIncomplete: ((State) throws -> Bool)? = nil
) throws {
  let run = SuccessorRun(
    environment: environment, isInit: true, isEnabled: false, current: nil, isStopped: false,
    generator: nil, successors: 0, initPredicates: initPredicates)
  try withoutActuallyEscaping(onState) { onState in
    try getRunner(expression, environment, true)(
      run, scope, getEmptyState(environment), nil, false
    ) { partial, _ in
      if run.isStopped { return }
      if !isComplete(partial) {
        if let onIncomplete {
          run.isStopped = try onIncomplete(partial.slice())
          return
        }
        let state = (0..<partial.length).map { partial.getAssigned($0) }
        throw setExitCode(TlaIllegalStateError(state), ExitStatus.error)
      }
      run.isStopped = try onState(partial)
    }
  }
}

func getInitialStates(_ expression: Expression, _ environment: Environment, _ scope: Scope? = nil)
  throws -> [ValueArray]
{
  var states: [ValueArray] = []
  try forEachInitialState(
    expression, environment,
    { state in
      states.append(state)
      return false
    }, scope)
  return states
}

func createIncompleteSuccessorError(_ partial: State, _ action: String?, _ environment: Environment)
  -> TlaIncompleteSuccessorError
{
  let missing = getUnassignedVariables(partial, environment.variables)
  return TlaIncompleteSuccessorError(
    "Successor state is not completely specified by action \(action ?? "Next"). The following variables are not assigned: \(missing.joined(separator: ", "))",
    (0..<partial.length).map { partial.getAssigned($0) }, action, missing)
}

@discardableResult
func forEachSuccessor(
  _ expression: Expression, _ state: ValueArray, _ environment: Environment,
  _ onSuccessor: (Successor) throws -> Bool, _ scope: Scope? = nil,
  _ generator: SuccessorGenerator? = nil,
  _ onUnsatisfied: ((State, Expression) throws -> Void)? = nil,
  _ onIncomplete: ((State, String?) throws -> Void)? = nil, _ action: String? = nil,
  _ onGenerated: ((Int) throws -> Void)? = nil
) throws -> Int {
  let run = SuccessorRun(
    environment: environment, isInit: false, isEnabled: false, current: state, isStopped: false,
    generator: generator, successors: 0, onUnsatisfied: onUnsatisfied, onGenerated: onGenerated,
    initPredicates: nil)
  try withoutActuallyEscaping(onSuccessor) { onSuccessor in
    try getRunner(expression, environment, false)(
      run, scope, getEmptyState(environment), action, false
    ) { partial, innerAction in
      if run.isStopped { return }
      if !isComplete(partial) {
        if let onIncomplete {
          try onIncomplete(partial, innerAction)
          return
        }
        throw createIncompleteSuccessorError(partial, innerAction, environment)
      }
      run.successors += 1
      run.isStopped = try onSuccessor(Successor(state: partial, action: innerAction))
    }
  }
  return run.successors
}

// Tool#getState generates every successor of an action and fingerprints them in order up to the match, so it never reads an incomplete one past it.
func findGeneratedMatch(_ generated: [GeneratedSuccessor], _ isMatch: (Successor) throws -> Bool)
  throws -> Successor?
{
  for generatedSuccessor in generated {
    switch generatedSuccessor {
    case .incomplete(let error): throw error
    case .successor(let successor):
      if try isMatch(successor) { return successor }
    }
  }
  return nil
}

func findMatchingSuccessor(
  _ expression: Expression, _ state: ValueArray, _ environment: Environment,
  _ isMatch: (Successor) throws -> Bool, _ scope: Scope? = nil
) throws -> Successor? {
  try withoutActuallyEscaping(isMatch) { isMatch in
    var generated: [GeneratedSuccessor] = []
    var match: Successor?
    func addSuccessor(_ successor: GeneratedSuccessor) throws -> Bool {
      generated.append(successor)
      if generated.count > getSetBound() {
        if match == nil { match = try findGeneratedMatch(generated, isMatch) }
        generated.removeAll()
      }
      return match != nil
    }
    try forEachSuccessor(
      expression, state, environment, { try addSuccessor(.successor($0)) }, scope, nil, nil,
      { partial, action in
        _ = try addSuccessor(
          .incomplete(createIncompleteSuccessorError(partial.slice(), action, environment)))
      })
    return try match ?? findGeneratedMatch(generated, isMatch)
  }
}

func findIncompleteSuccessor(
  _ expression: Expression, _ state: ValueArray, _ environment: Environment, _ scope: Scope? = nil
) throws -> State? {
  var incomplete: State?
  let run = SuccessorRun(
    environment: environment, isInit: false, isEnabled: false, current: state, isStopped: false,
    generator: nil, successors: 0, initPredicates: nil)
  // TLC's Tool#getState generates every successor of the action before it compares them.
  try getRunner(expression, environment, false)(
    run, scope, getEmptyState(environment), nil, false
  ) { partial, _ in
    if !isComplete(partial) && incomplete == nil { incomplete = partial.slice() }
  }
  return incomplete
}
