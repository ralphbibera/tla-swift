/// tla-ts src/liveness.ts, lines 122-267, 465-476, 723-749, 1103-1142, 1180-1235

func isWithinScope(_ outer: Scope?, _ scope: Scope?) -> Bool {
  var current = scope
  while let node = current {
    if node === outer { return true }
    current = node.parent
  }
  return false
}

func withExpandedSubstitutions(
  _ substitutions: [Expression], _ expression: Expression, _ frames: [Expression],
  _ environment: Environment
) -> Expression {
  let lets = environment.boundSubstitutions.lets
  var wrapped = expression
  for substitution in substitutions.reversed() {
    let bound = substitution.copy()
    bound.body = wrapped
    let owner = lets.get(substitution)
    if let owner { lets.set(bound, owner) }
    wrapped = bound
  }
  return withBoundFrames(wrapped, frames, environment.boundSubstitutions)
}

func createTautologyError() -> TlaEvaluationError {
  setExitCode(
    TlaEvaluationError("Temporal formula is a tautology (its negation is unsatisfiable)."),
    ExitStatus.livenessEvaluationFailure
  )
}

func getReferenceName(_ reference: Expression, _ key: String, _ environment: Environment) -> String?
{
  let written = reference.writtenKey
  guard let written else { return environment.instanceNames.get(key) }
  return environment.instanceNames.get(written) ?? getDefinition(written, environment)?.name
}

func createCannotHandleError(_ expression: Expression, _ inner: String? = nil) -> TlaEvaluationError
{
  TlaEvaluationError(
    "TLC cannot handle the temporal formula \(describeRange(expression))\(inner == nil ? "" : ":\n\(inner!)")"
  )
}

// TLC reads the level SANY gives a node, which counts a formal parameter as a constant whatever its argument.
func getSanyLevel(_ expression: Expression, _ scope: Scope?, _ environment: Environment) throws
  -> Int
{
  var bindings: [(name: String, definition: Definition?)] = []
  var node = scope
  while let current = node {
    bindings.insert((name: current.name, definition: letDefinitions.get(current)), at: 0)
    node = current.parent
  }
  return try environment.sanyLevels.analyze(expression, createBoundScope(bindings)).level
}

private func readOwnBound(_ definition: Definition, _ environment: Environment) throws -> (
  bound: Int, called: [Definition]
) {
  let called = CalledDefinitions()
  let bound =
    try getDefinitionExpressions(definition).map { item in
      try getLevel(item, nil, environment, [], BindingLevels(), true, called)
    }.max() ?? constantLevel
  return (bound: bound, called: called.items)
}

func getDefinitionBound(
  _ definition: Definition, _ environment: Environment, _ calledDefinitions: CalledDefinitions?
) throws -> Int {
  if let known = environment.levelBounds.get(definition) { return known }
  if let calledDefinitions {
    calledDefinitions.add(definition)
    return constantLevel
  }
  var own: [ObjectIdentifier: (bound: Int, called: [Definition])] = [:]
  var indexes: [ObjectIdentifier: Int] = [:]
  var lowLinks: [ObjectIdentifier: Int] = [:]
  var cycle: [Definition] = []
  var onCycle: Set<ObjectIdentifier> = []
  var pending: [(definition: Definition, next: Int)] = [(definition: definition, next: 0)]
  func visit(_ entered: Definition) throws {
    indexes[ObjectIdentifier(entered)] = indexes.count
    lowLinks[ObjectIdentifier(entered)] = indexes[ObjectIdentifier(entered)] ?? 0
    cycle.append(entered)
    onCycle.insert(ObjectIdentifier(entered))
    own[ObjectIdentifier(entered)] = try readOwnBound(entered, environment)
  }
  try visit(definition)
  while pending.count > 0 {
    let frame = pending[pending.count - 1]
    let called = own[ObjectIdentifier(frame.definition)]?.called ?? []
    if frame.next < called.count {
      let callee = called[frame.next]
      pending[pending.count - 1].next += 1
      if environment.levelBounds.has(callee) { continue }
      if indexes[ObjectIdentifier(callee)] == nil {
        try visit(callee)
        pending.append((definition: callee, next: 0))
      } else if onCycle.contains(ObjectIdentifier(callee)) {
        lowLinks[ObjectIdentifier(frame.definition)] = min(
          lowLinks[ObjectIdentifier(frame.definition)] ?? 0,
          indexes[ObjectIdentifier(callee)] ?? 0
        )
      }
      continue
    }
    pending.removeLast()
    let parent = pending.last
    if let parent {
      lowLinks[ObjectIdentifier(parent.definition)] = min(
        lowLinks[ObjectIdentifier(parent.definition)] ?? 0,
        lowLinks[ObjectIdentifier(frame.definition)] ?? 0
      )
    }
    if lowLinks[ObjectIdentifier(frame.definition)] != indexes[ObjectIdentifier(frame.definition)] {
      continue
    }
    let start = cycle.firstIndex { $0 === frame.definition } ?? 0
    let members = Array(cycle[start...])
    cycle.removeSubrange(start...)
    for member in members { onCycle.remove(ObjectIdentifier(member)) }
    let bound =
      members.flatMap { member -> [Int] in
        let read = own[ObjectIdentifier(member)]
        return [read?.bound ?? constantLevel]
          + (read?.called ?? []).map { callee in
            environment.levelBounds.get(callee) ?? constantLevel
          }
      }.max() ?? constantLevel
    for member in members { environment.levelBounds.set(member, bound) }
  }
  return environment.levelBounds.get(definition) ?? constantLevel
}

func getUnrolledElements(_ bounds: [Bound], _ context: Context) throws -> [BoundElements]? {
  do {
    return try getBoundElements(bounds, context)
  } catch let error as TlaEvaluationError {
    if !(try isEvalException(error)) { return nil }
    throw setExitCode(
      TlaEvaluationError("\(unexpectedEvalException)\(try error.message)"),
      ExitStatus.error
    )
  } catch {
    throw error
  }
}

func getLivenessConstantContext(_ environment: Environment, _ scope: Scope?) -> Context {
  Context(environment: environment, scope: scope, state: emptyState, next: nil)
}

// TLC takes a formula apart through a LET without binding its definitions, so it evaluates an impure one again at each reference.
func bindLetDefinitions(_ expression: Expression, _ scope: Scope?, _ environment: Environment)
  throws -> Scope?
{
  let bound = bindDefinitions(
    expression.definitions,
    getLivenessConstantContext(environment, scope),
    getReevaluatedDefinitions(expression.definitions, environment),
    getLetSites(expression.definitions)
  )
  var current = bound
  while let node = current, node !== scope {
    if case .thunk(let thunk) = node.binding { environment.definitionThunks.add(thunk) }
    let name = node.name
    let definition = expression.definitions.first { $0.name == name }
    if let definition { letDefinitions.set(node, definition) }
    if let definition, definition.isRecursive {
      environment.recursiveLetBodies.add(definition.body)
    }
    current = node.parent
  }
  return bound
}

func isRecursiveClosure(_ closure: Closure, _ environment: Environment) -> Bool {
  if environment.recursiveLetBodies.has(closure.body) { return true }
  let definition = getDefinition(getRootKey(closure.name, environment), environment)
  return definition?.body === closure.body && definition?.isRecursive == true
}

func isUnchangedStep(
  _ atom: LiveAction, _ state: State, _ next: State, _ environment: Environment
) throws -> Bool {
  let scope = atom.scope
  let `subscript` = atom.`subscript`
  // The tracing replay evaluates the subscript, whose tuple TLC names in the frames.
  let variables = environment.callStack != nil ? nil : atom.subscriptVariables
  guard let `subscript` else { return false }
  if let variables {
    return try isUnchangedState(variables, state, next) ?? false
  }
  return try isEqualLikeTlc(
    evaluate(
      `subscript`,
      Context(environment: environment, scope: scope, state: state, next: nil)),
    evaluate(
      `subscript`,
      Context(environment: environment, scope: scope, state: next, next: nullState))
  )
}

func getInterpretedAtoms(_ environment: Environment) -> LiveAtoms<State> {
  LiveAtoms(
    holdsState: { atom, state in
      let value: Value
      switch atom {
      case .state(let atom):
        let context = Context(environment: environment, scope: atom.scope, state: state, next: nil)
        value = try evaluate(atom.expression, context)
      case .enabled(let atom):
        let context = Context(environment: environment, scope: atom.scope, state: state, next: nil)
        value = .boolean(try isEnabled(atom.step, context))
      default:
        return false
      }
      guard case .boolean(let truth) = value else {
        throw TlaEvaluationError("A state predicate was evaluated to a non-boolean value.")
      }
      return truth
    },
    holdsAction: { atom, state, next in
      if try isUnchangedStep(atom, state, next, environment) { return false }
      let value = try evaluate(
        atom.expression,
        Context(environment: environment, scope: atom.scope, state: state, next: next))
      guard case .boolean(let truth) = value else {
        throw TlaEvaluationError("Encountered an action predicate that's not a boolean.")
      }
      return truth
    }
  )
}

private func getNextPosition(_ path: [State], _ cycleStart: Int, _ position: Int) -> Int {
  position + 1 < path.count ? position + 1 : cycleStart
}

func evaluateOnLasso(
  _ expression: LiveExpression, _ path: [State], _ cycleStart: Int, _ position: Int,
  _ atoms: LiveAtoms<State>
) throws -> Bool {
  switch expression {
  case .unary(let unary):
    switch unary.kind {
    case .not:
      return try !evaluateOnLasso(unary.body, path, cycleStart, position, atoms)
    case .next:
      return try evaluateOnLasso(
        unary.body, path, cycleStart, getNextPosition(path, cycleStart, position), atoms)
    case .always:
      for index in stride(from: min(position, cycleStart), to: path.count, by: 1) {
        if try !evaluateOnLasso(unary.body, path, cycleStart, index, atoms) { return false }
      }
      return true
    case .eventually:
      for index in stride(from: min(position, cycleStart), to: path.count, by: 1) {
        if try evaluateOnLasso(unary.body, path, cycleStart, index, atoms) { return true }
      }
      return false
    }
  case .junction(let junction):
    switch junction.kind {
    case .and:
      for index in 0..<junction.operands.count {
        if try !evaluateOnLasso(junction.operands[index], path, cycleStart, position, atoms) {
          return false
        }
      }
      return true
    case .or:
      for index in 0..<junction.operands.count {
        if try evaluateOnLasso(junction.operands[index], path, cycleStart, position, atoms) {
          return true
        }
      }
      return false
    }
  case .boolean(let boolean):
    return boolean.value
  case .state, .enabled:
    return try atoms.holdsState(expression, path[position])
  case .action(let action):
    return try atoms.holdsAction(
      action, path[position], path[getNextPosition(path, cycleStart, position)])
  }
}
