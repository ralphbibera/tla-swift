import Foundation

private let widenedPass = 5
private let maximumPasses = 12
private let maximumStatedSet = 64

/// Finds the values each variable can have and compiles the program for them.
extension TypedCompiler {
  func compile() throws -> TypedProgram {
    guard let initial = search.spec.`init`, let next = search.spec.next else {
      throw TypedDecline("no next-state relation")
    }
    try inferShapes(initial, next)
    let shapes = try variableShapes.enumerated().map { index, shape in
      guard let shape else { throw TypedDecline("\(variables[index]) has no values") }
      return shape
    }
    let layout = TypedLayout(shapes: shapes, tlcOrder: try search.getTlcOrder())
    self.layout = layout
    let initialRange = try compileAction(initial, isInit: true)
    let nextRanges =
      try actions.isEmpty
      ? [compileAction(next, isInit: false)]
      : actions.map {
        try compileAction($0.expression, isInit: false, scope: getScope($0.scope))
      }
    var invariants: [TypedPredicate] = []
    var invariantNames: [String] = []
    for invariant in search.invariants {
      let scope = try getScope(invariant.scope)
      for conjunct in expandConjuncts(invariant.expression) {
        guard let predicate = try compilePredicate(conjunct, scope) else { continue }
        invariants.append(predicate)
        invariantNames.append(invariant.name)
      }
    }
    let constraints = try search.constraints.compactMap {
      try compilePredicate([$0.expression], getScope($0.scope), isConstraint: true)
    }
    let initialPredicates = try search.properties.initialPredicates.compactMap {
      try compilePredicate($0.expression, getScope($0.scope))
    }
    let actionProperties = try search.properties.actionProperties.compactMap { property in
      try compilePredicate(
        [property.action, property.unchanged], getScope(property.scope), isAction: true)
    }
    let liveAtoms = try atoms.enumerated().map { try compileLiveAtom($1, isTaken: takers[$0]) }
    let permutations = try search.symmetryGroup.map {
      try $0.map { try TypedPermutation($0, layout, search.environment) }
    }
    return TypedProgram(
      layout: layout,
      tables: TypedRuntimeTables(
        layout: layout, code: code, stmts: stmts, slots: slots, sequences: sequences,
        tables: tables, remaps: remaps),
      initStart: initialRange.start, initEnd: initialRange.end, nextRanges: nextRanges,
      invariants: invariants, invariantNames: invariantNames, constraints: constraints,
      initialPredicates: initialPredicates, actionProperties: actionProperties,
      liveAtoms: liveAtoms, permutations: permutations, registerCount: Int(registerCount),
      readers: readers, needsInterpreter: needsInterpreter,
      isDeadlockChecked: config.checkDeadlock,
      usesSeqPool: shapes.contains(where: \.hasPooledSequence)
        || code.contains { $0.op.rawValue >= TypedOpcode.pooledSeqLen.rawValue },
      usesCounters: code.contains { $0.op == .loadCounter })
  }

  private func compileLiveAtom(_ atom: LiveAtom, isTaken: Bool) throws -> TypedLiveAtom {
    switch atom {
    case .state(let state):
      return .state(try compilePredicate(state.expression, getScope(state.scope)))
    case .action(let action):
      let scope = try getScope(action.scope)
      let start = position
      let context = TypedContext(scope: scope, isPrimedAllowed: true)
      let changed: TypedJump = { isTaken, jumps in
        guard let target = action.subscript else { return .constant(true) }
        let unchanged = Expression(kind: .unchanged, location: target.location)
        unchanged.expression = target
        return try self.negate({ try self.compileJump(unchanged, context, $0, &$1) })(
          isTaken, &jumps)
      }
      let operand = try materialize { isTaken, jumps in
        try self.jumpJunction(
          [changed, { try self.compileJump(action.expression, context, $0, &$1) }], true, isTaken,
          &jumps)
      }
      return .action(try finishPredicate(operand, start))
    case .enabled(let enabled):
      if isTaken { return .taken }
      return .enabled(try compileEnabled(enabled), enabled)
    }
  }

  /// Nil when only the interpreter can take the steps of the action.
  private func compileEnabled(_ enabled: LiveEnabled) throws -> TypedEnabled? {
    guard enabled.step.kind == .angleAction, let action = enabled.step.action,
      let target = enabled.step.subscript
    else { return nil }
    do {
      let scope = try getScope(enabled.scope)
      let steps = try compileAction(action, isInit: false, scope: scope)
      let unchanged = Expression(kind: .unchanged, location: target.location)
      unchanged.expression = target
      let start = position
      let context = TypedContext(scope: scope, isPrimedAllowed: true)
      return TypedEnabled(
        start: steps.start, end: steps.end,
        unchanged: try finishPredicate(compile(unchanged, context), start))
    } catch is TypedDecline {
      return nil
    }
  }

  /// Nil when the shapes of the variables already make the predicate true.
  private func compilePredicate(_ expression: Expression, _ scope: TypedScope) throws
    -> TypedPredicate?
  {
    try compilePredicate([expression], scope)
  }

  /// Holds when one of the expressions does.
  private func compilePredicate(
    _ expressions: [Expression], _ scope: TypedScope, isAction: Bool = false,
    isConstraint: Bool = false
  ) throws -> TypedPredicate? {
    let start = position
    reads = TypedReads()
    var context = TypedContext(scope: scope)
    context.isPrimedAllowed = isAction
    context.isConstraint = isConstraint
    let operand = try materialize { isTaken, jumps in
      try self.jumpJunction(
        expressions.map { expression in
          { try self.compileJump(expression, context, $0, &$1) }
        }, false, isTaken, &jumps)
    }
    if position == start, case .constant(.boolean(true)) = operand { return nil }
    return try finishPredicate(operand, start)
  }

  private func finishPredicate(_ operand: TypedOperand, _ start: Int32) throws -> TypedPredicate {
    var result: Int32 = 0
    if case .register(let register, _) = try convert(operand, to: .bool) { result = register }
    return TypedPredicate(
      codeStart: start, codeEnd: position, resultReg: result,
      readsVars: reads.current == 0 ? .max : reads.current)
  }

  private func expandConjuncts(_ expression: Expression) -> [Expression] {
    if expression.kind == .and { return expression.operands.flatMap(expandConjuncts) }
    if expression.kind == .label, let body = expression.body { return expandConjuncts(body) }
    if expression.kind == .identifier, let name = expression.name,
      case .definition(let definition) = findGlobal(name), definition.kind == .operatorDef,
      definition.params.isEmpty, !definition.isRecursive
    {
      return expandConjuncts(definition.body)
    }
    return [expression]
  }

  /// Takes the values an invariant states for a variable, and finds those of the other variables from the assignments. The code checks each value it stores, so a variable that breaks the invariant only ends the typed search.
  private func inferShapes(_ initial: Expression, _ next: Expression) throws {
    for invariant in search.invariants {
      for conjunct in expandConjuncts(invariant.expression) {
        if let (index, shape) = try getStatedShape(conjunct), variableShapes[index] == nil {
          variableShapes[index] = shape
          isShapeFixed[index] = true
        }
      }
    }
    let stated = variableShapes
    var isInferred = isShapeFixed.map { !$0 }
    var isTightened = false
    for (index, shape) in stated.enumerated() {
      if case .set(let universe) = shape, universe.count > maximumStatedSet {
        variableShapes[index] = nil
        isShapeFixed[index] = false
        isInferred[index] = true
        isTightened = true
      }
    }
    guard isInferred.contains(true) else { return }
    do {
      try runInference(initial, next)
    } catch  where isTightened && isTypedDeclinable(error) {
      variableShapes = stated
      isShapeFixed = stated.map { $0 != nil }
      if isShapeFixed.contains(false) { try runInference(initial, next) }
    }
  }

  private func runInference(_ initial: Expression, _ next: Expression) throws {
    isInferring = true
    defer {
      isInferring = false
      isWidening = false
      resetCode()
    }
    for pass in 0..<maximumPasses {
      isWidening = pass >= widenedPass
      isInferenceChanged = false
      resetCode()
      _ = try compileAction(initial, isInit: true)
      _ = try compileAction(next, isInit: false)
      if !isInferenceChanged { return }
    }
    throw TypedDecline("growing values")
  }

  private func getStatedShape(_ expression: Expression) throws -> (index: Int, shape: TypedShape)? {
    guard expression.kind == .apply, expression.args.count == 2,
      let name = expression.operatorName, findGlobal(name) == nil,
      expression.args[0].kind == .identifier,
      let index = getStaticVariableIndex(expression.args[0], environment, false),
      isConstant(expression.args[1], [:])
    else { return nil }
    let operatorName = getBuiltinName(name, environment)
    guard operatorName == "\\in" || operatorName == "\\subseteq" else { return nil }
    do {
      let set = try evaluateConstant(expression.args[1], [:])
      let shape =
        operatorName == "\\in"
        ? try shapes.getElementShape(set) : .set(try shapes.getSetUniverse(set))
      return (index, shape)
    } catch  where isTypedDeclinable(error) {
      return nil
    }
  }
}
