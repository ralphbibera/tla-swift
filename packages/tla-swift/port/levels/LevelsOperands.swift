/// tla-ts src/levels.ts, lines 1404-1536

extension LevelAnalyzer {
  func toOperand(_ expression: Expression, _ scope: LevelScope) throws -> Operand {
    if expression.kind == .lambda {
      let operatorLevels =
        try lambdaLevels.get(expression)
        ?? analyzeOperator(
          expression.operatorName ?? "LAMBDA",
          toFormals(expression.params),
          expression.body!,
          scope,
          expression
        )
      lambdaLevels.set(expression, operatorLevels)
      return .operator(operatorLevels)
    }
    let name: String?
    if expression.kind == .operatorReference {
      name = expression.operatorName
    } else if expression.kind == .identifier {
      name = expression.name
    } else {
      name = nil
    }
    if let name {
      let resolved = try resolve(name, scope)
      if case .defined(let levels) = resolved,
        !levels.formals.isEmpty || expression.kind == .operatorReference
      {
        return .operator(levels)
      }
      if case .declared(_, _, let arity) = resolved, arity > 0 {
        let data = createData()
        data.params.add(name)
        data.allParams = OrderedSet([name])
        return .declared(data, OperatorParam(name: name, arity: arity))
      }
      if expression.kind == .operatorReference { return .value(createData()) }
    }
    return .value(try analyze(expression, scope))
  }

  func toOperands(_ expressions: [Expression], _ scope: LevelScope) throws -> [Operand] {
    try expressions.map { try toOperand($0, scope) }
  }

  // SANY level-checks a goal's clause with the goal, so selecting it in the proof reports nothing new.
  func analyzeGoalSelection(_ selection: Expression, _ operands: [Operand], _ scope: LevelScope)
    throws
    -> LevelData
  {
    let reported = errors.count
    let pending = messages.count
    let operand = try toOperand(selection, scope)
    _ = splice(&errors, reported)
    _ = splice(&messages, pending)
    if let operatorLevels = operand.asOperator {
      return applyDefined(operatorLevels, operands)
    }
    return operand.data
  }

  func applyBuiltin(
    _ operatorLevels: OperatorLevels, _ expressions: [Expression], _ scope: LevelScope,
    _ bounds: [Bound] = [], _ bound: [String]? = nil
  ) throws -> LevelData {
    let bound = bound ?? getBoundNames(bounds)
    let operands = try toOperands(expressions, bindFormals(scope, toFormals(bound)))
    let groups = bounds.enumerated().filter { !hasSameSetAsPrevious(bounds, $0.offset) }.map(
      \.element)
    let ranges = try groups.map { try analyze($0.set, scope) }
    let data = applyDefined(operatorLevels, operands, ranges, bound)
    for index in 0..<ranges.count {
      let range = ranges[index]

      if range.level <= actionLevel { continue }
      data.isCorrect = false
      if !range.isCorrect { continue }
      let pattern = groups[index].pattern
      let symbol = pattern.ranges?.first
      messages.append(
        LevelMessage(
          kind: .level,
          message:
            "Level error in applying operator \(operatorLevels.name):\nThe level of the range for the bounded variable \(symbol.map { formatRange($0) } ?? getPatternNames(pattern)[0]) \nexceeds the maximum level allowed by the operator"
        ))
    }
    return data
  }

  func applyResolved(
    _ resolved: Resolved, _ operands: [Operand], _ reference: Expression, _ scope: LevelScope
  ) throws -> LevelData {
    switch resolved {
    case .defined(let operatorLevels):
      return applyDefined(operatorLevels, operands)
    case .declared(let name, let level, _):
      return applyDeclared(name, level, operands)
    case .unknown(let name):
      if let selection = context.goalSelections?.get(reference) {
        return try analyzeGoalSelection(selection, operands, scope)
      }
      return applyDeclared(name, 0, operands)
    }
  }

  func checkJunction(_ levels: [Int], _ name: String) {
    if isMixed(levels) {
      messages.append(
        LevelMessage(
          kind: .level, message: "\(name) has both temporal formula and action as arguments"))
    }
  }

  func checkApply(_ expression: Expression, _ operands: [Operand]) {
    let isLeadsTo = expression.operatorName! == "~>" || expression.operatorName! == "-+->"
    if isLeadsTo && operands.contains(where: { $0.data.level == actionLevel }) {
      messages.append(
        LevelMessage(
          kind: .level,
          message: "Action used where only temporal formula or state predicate allowed"))
    }
    if isLogicalOperator(expression.operatorName!) {
      checkJunction(
        operands.map { $0.data.level },
        resolveSynonym(expression.operatorName!))
    }
  }

  func checkTemporal(_ expression: Expression, _ level: Int) {
    let operand = expression.expression!
    let form: ExpressionKind = expression.kind == .always ? .boxAction : .angleAction
    if level != actionLevel || !isOperatorApplication(operand) || operand.kind == form { return }
    messages.append(
      LevelMessage(
        kind: .level,
        message:
          expression.kind == .always
          ? "[] followed by action not of form [A]_v"
          : "<> followed by action not of form <<A>>_v"
      ))
  }
}
