/// tla-ts src/liveness.ts, lines 120-120, 160-163, 751-1096

private let maximumExpansionDepth = 100

private let junctions: [String: LiveJunction.Kind] = [
  "/\\": .and,
  "\\/": .or,
]

private final class LiveConverter {
  let environment: Environment
  let is174: Bool
  var expansionDepth = 0

  init(_ environment: Environment) {
    self.environment = environment
    self.is174 = environment.runtime.version == .v174
  }
}

extension LiveConverter {
  private func getSubscriptVariables(_ expression: Expression) -> [Int]? {
    getUnchangedVariables(expression, environment)?.map { $0.index }
  }
}

extension LiveConverter {
  private func toAtom(
    _ expression: Expression, _ scope: Scope?, _ level: Int
  ) throws -> LiveExpression {
    let atomLevel =
      level == constantLevel && !is174
      ? try getLevelBound(expression, scope, environment) : level
    if atomLevel == constantLevel {
      let value = try evaluate(expression, getLivenessConstantContext(environment, scope))
      guard case .boolean(let truth) = value else {
        throw TlaEvaluationError(
          "TLC expected a boolean value, but did not find one. \(describeNode(expression))"
        )
      }
      return .boolean(createBoolean(truth))
    }
    if atomLevel == variableLevel {
      return .state(LiveState(expression, scope))
    }
    if expression.kind == .angleAction {
      return .action(
        LiveAction(
          expression.action!,
          expression.`subscript`,
          getSubscriptVariables(expression.`subscript`!),
          scope
        )
      )
    }
    return .action(LiveAction(expression, nil, nil, scope))
  }
}

extension LiveConverter {
  private func expand(
    _ body: Expression, _ bodyScope: Scope?, _ expression: Expression, _ scope: Scope?
  ) throws -> LiveExpression {
    if expansionDepth >= maximumExpansionDepth {
      throw createStackOverflowError()
    }
    expansionDepth += 1
    let result = try convert(body, bodyScope)
    expansionDepth -= 1
    let level = getLiveLevel(result)
    // Deviation from TLC: Liveness#astToLive takes a temporal call with a constant body for an action, which classifyExpr rejects.
    let isConstantTemporal: Bool =
      if level == constantLevel {
        try getLevel(expression, scope, environment) > actionLevel
      } else {
        false
      }
    return level > actionLevel || isConstantTemporal
      ? result : try toAtom(expression, scope, level)
  }
}

extension LiveConverter {
  private func convertCall(
    _ expression: Expression, _ scope: Scope?
  ) throws -> LiveExpression {
    try checkEngineStack()
    let name =
      expression.kind == .identifier ? expression.name! : expression.operatorName!
    let context = getLivenessConstantContext(environment, scope)
    let binding =
      isLocallyResolved(expression) || getDefinition(name, environment) == nil
      ? lookupScope(scope, name)
      : nil
    if case .thunk(let thunk)? = binding,
      !thunk.isReleased,
      environment.definitionThunks.has(thunk)
    {
      return try expandCall(expression, scope, false) {
        try expand(thunk.expression, thunk.scope, expression, scope)
      }
    }
    let definition = binding == nil ? getDefinition(name, environment) : nil
    if let definition, try hasStartupValue(definition, environment) {
      return try toCallAtom(expression, scope)
    }
    let `operator`: Operator? =
      if case .operator(let bindingOperator)? = binding {
        bindingOperator
      } else if binding != nil {
        nil
      } else if isLocallyResolved(expression) {
        resolveOperator(name, context)
      } else {
        resolveGlobalOperator(name, environment)
      }
    let args = expression.kind == .apply ? expression.args : []
    let junction: LiveJunction.Kind? =
      if case .builtin(let builtin)? = `operator`, args.count == 2 {
        junctions[builtin.name]
      } else {
        nil
      }
    if let junction {
      let operands = try args.map { argument in
        try convert(argument, scope)
      }
      return try toWhole(expression, scope, .junction(createJunction(junction, operands)))
    }
    guard case .closure(let closure)? = `operator` else {
      return try toCallAtom(expression, scope)
    }
    let isRecursive = isRecursiveClosure(closure, environment)
    if isRecursive && !is174,
      try getLevelBound(expression, scope, environment) <= actionLevel
    {
      return try toCallAtom(expression, scope)
    }
    return try expandCall(expression, scope, isRecursive) {
      // TLC 1.7.4 evaluates the arguments of an operator it expands.
      if is174 {
        for argument in args.filter({ innerArgument in
          innerArgument.kind != .lambda && innerArgument.kind != .operatorReference
        }) {
          _ = try evaluate(argument, context)
        }
      }
      return try expand(
        closure.body,
        try bindUncachedArguments(closure, args, context),
        expression,
        scope
      )
    }
  }
}

extension LiveConverter {
  private func toCallAtom(
    _ expression: Expression, _ scope: Scope?
  ) throws -> LiveExpression {
    let level = try getLevel(expression, scope, environment)
    if level > actionLevel {
      throw createCannotHandleError(expression)
    }
    return try toAtom(expression, scope, level)
  }
}

extension LiveConverter {
  private func expandCall(
    _ expression: Expression, _ scope: Scope?, _ isRecursive: Bool,
    _ expandBody: () throws -> LiveExpression
  ) throws -> LiveExpression {
    do {
      return try expandBody()
    } catch {
      guard let evaluationError = error as? TlaEvaluationError,
        !(evaluationError is TlaStackOverflowError),
        !(isRecursive && !is174)
      else {
        throw error
      }
      return try toCallAtom(expression, scope)
    }
  }
}

extension LiveConverter {
  private func convertQuantifier(
    _ expression: Expression, _ scope: Scope?
  ) throws -> LiveExpression {
    let level = try getLevel(expression, scope, environment)
    var operands: [LiveExpression] = []
    let isForall = expression.kind == .forall
    do {
      _ = try forEachBinding(
        expression.bounds, getLivenessConstantContext(environment, scope)
      ) { boundScope in
        operands.append(try convert(expression.body!, boundScope))
        return false
      }
    } catch {
      guard let evaluationError = error as? TlaEvaluationError,
        !(evaluationError is TlaStackOverflowError)
      else {
        throw error
      }
      if level <= actionLevel {
        return try toAtom(expression, scope, level)
      }
      let inner: String? =
        if isForall, !(try isEvalException(evaluationError)) {
          try evaluationError.message
        } else {
          nil
        }
      throw createCannotHandleError(expression, inner)
    }
    if operands.isEmpty {
      return .boolean(createBoolean(isForall))
    }
    return try toWhole(
      expression,
      scope,
      .junction(createJunction(isForall ? .and : .or, operands))
    )
  }
}

extension LiveConverter {
  private func toWhole(
    _ expression: Expression, _ scope: Scope?, _ parts: LiveExpression
  ) throws -> LiveExpression {
    let level = getLiveLevel(parts)
    return level > actionLevel ? parts : try toAtom(expression, scope, level)
  }
}

extension LiveConverter {
  // SANY parses `a /\ b /\ c` as `(a /\ b) /\ c`, so TLC takes a prefix below the temporal level as one formula.
  private func convertJunction(
    _ expression: Expression, _ scope: Scope?
  ) throws -> LiveExpression {
    let kind: LiveJunction.Kind = expression.kind == .and ? .and : .or
    let operands = expression.operands
    let range = expression.location.range
    let prefixEnds = expression.prefixEnds
    if expression.isBulleted == true || range == nil || prefixEnds == nil {
      return try toWhole(
        expression,
        scope,
        .junction(
          createJunction(
            kind,
            try operands.map { operand in
              try convert(operand, scope)
            }
          )
        )
      )
    }
    var prefix = try convert(operands[0], scope)
    guard operands.count > 1 else { return prefix }
    for index in 0..<(operands.count - 1) {
      let operand = operands[index + 1]
      let node: Expression
      if index == operands.count - 2 {
        node = expression
      } else {
        let copy = expression.copy(
          location: Point(
            line: expression.location.line,
            column: expression.location.column,
            range: withRangeEnd(range!, prefixEnds![index])
          )
        )
        copy.operands = Array(operands[0..<(index + 2)])
        copy.prefixEnds = Array(prefixEnds![0..<(index + 1)])
        node = copy
      }
      prefix = try toWhole(
        node,
        scope,
        .junction(
          createJunction(
            kind,
            [prefix, try convert(operand, scope)]
          )
        )
      )
    }
    return prefix
  }
}

extension LiveConverter {
  // TLC's Liveness#astToLive tries an IF guard on no state at any level, and translates both branches when that fails.
  private func evaluateGuard(
    _ condition: Expression, _ scope: Scope?
  ) throws -> Value? {
    do {
      return try evaluate(condition, getLivenessConstantContext(environment, scope))
    } catch {
      guard let evaluationError = error as? TlaEvaluationError,
        !(evaluationError is TlaStackOverflowError)
      else {
        throw error
      }
      return nil
    }
  }
}

extension LiveConverter {
  // These forms and calls are translated part by part at every level, so TLC evaluates a constant part of a called definition at startup; any other form below the temporal level is an atom.
  func convert(
    _ expression: Expression, _ scope: Scope?
  ) throws -> LiveExpression {
    try checkEngineStack()
    let level = try getLevel(expression, scope, environment)
    switch expression.kind {
    case .label:
      return try convert(expression.body!, scope)
    case .selection:
      return try convert(expression.expression!, scope)
    case .letIn:
      return try convert(
        expression.body!,
        try bindLetDefinitions(expression, scope, environment)
      )
    case .apply:
      let args = expression.args
      if expression.operatorName == "~" && !isLocallyResolved(expression) {
        return try toWhole(
          expression,
          scope,
          .unary(createUnary(.not, try convert(args[0], scope)))
        )
      }
      if expression.operatorName == "=>" {
        return try toWhole(
          expression,
          scope,
          .junction(
            createPair(
              .or,
              .unary(createUnary(.not, try convert(args[0], scope))),
              try convert(args[1], scope)
            )
          )
        )
      }
      break
    case .and, .or:
      return try convertJunction(expression, scope)
    case .forall, .exists:
      return try convertQuantifier(expression, scope)
    case .ifThenElse:
      let guardValue: Value? =
        is174 ? nil : try evaluateGuard(expression.condition!, scope)
      if case .boolean(let truth)? = guardValue {
        return try convert(
          truth ? expression.consequent! : expression.alternative!,
          scope
        )
      }
      let condition = try convert(expression.condition!, scope)
      return try toWhole(
        expression,
        scope,
        .junction(
          createPair(
            .or,
            .junction(
              createPair(
                .and,
                condition,
                try convert(expression.consequent!, scope)
              )
            ),
            .junction(
              createPair(
                .and,
                .unary(createUnary(.not, condition)),
                try convert(expression.alternative!, scope)
              )
            )
          )
        )
      )
    default:
      break
    }
    if level <= actionLevel {
      if expression.kind == .identifier || expression.kind == .apply {
        return try convertCall(expression, scope)
      }
      return try toAtom(expression, scope, level)
    }
    switch expression.kind {
    case .identifier:
      return try convertCall(expression, scope)
    case .apply:
      if expression.operatorName == "~>" {
        return .unary(
          createUnary(
            .always,
            .junction(
              createPair(
                .or,
                .unary(createUnary(.not, try convert(expression.args[0], scope))),
                .unary(createUnary(.eventually, try convert(expression.args[1], scope)))
              )
            )
          )
        )
      }
      return try convertCall(expression, scope)
    case .always, .eventually:
      return .unary(
        createUnary(
          expression.kind == .always ? .always : .eventually,
          try convert(expression.expression!, scope)
        )
      )
    case .weakFairness, .strongFairness:
      let step = Expression(kind: .angleAction, location: expression.action!.location)
      step.action = expression.action!
      step.`subscript` = expression.`subscript`
      let enabled = LiveEnabled(expression.isEnabled ?? step, scope)
      let disabled = createUnary(.not, .enabled(enabled))
      let taken: LiveExpression = .action(
        LiveAction(
          expression.action!,
          expression.`subscript`,
          getSubscriptVariables(expression.`subscript`!),
          scope,
          enabled
        )
      )
      if expression.kind == .weakFairness {
        return .unary(
          createUnary(
            .always,
            .unary(
              createUnary(
                .eventually,
                .junction(createPair(.or, .unary(disabled), taken))
              )
            )
          )
        )
      }
      return .junction(
        createPair(
          .or,
          .unary(
            createUnary(
              .eventually,
              .unary(createUnary(.always, .unary(disabled)))
            )
          ),
          .unary(
            createUnary(
              .always,
              .unary(createUnary(.eventually, taken))
            )
          )
        )
      )
    default:
      throw createCannotHandleError(expression)
    }
  }
}

func toLiveExpression(
  _ root: Expression, _ rootScope: Scope?, _ environment: Environment
) throws -> LiveExpression {
  try LiveConverter(environment).convert(root, rootScope)
}
