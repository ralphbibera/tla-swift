/// tla-ts src/levels.ts, lines 1712-1986

extension LevelAnalyzer {
  func analyzeNode(_ expression: Expression, _ scope: LevelScope) throws -> LevelData {
    switch expression.kind {
    case .number, .decimal, .string:
      return createData()
    case .exceptAt:
      let data = createData()
      guard let entry = scope.get(exceptAt), entry.kind == .exceptAt else { return data }
      var allParams: OrderedSet<String>?
      for operand in entry.operands {
        let part = operand.data
        mergeLevels(data, part)
        allParams = addParams(allParams, part.allParams)
      }
      data.allParams = allParams ?? emptyParams
      return data
    case .enabledVariable:
      return createData(variableLevel)
    case .identifier:
      if let selection = context.goalSelections?.get(expression) {
        return try analyzeSelected(selection, splitName(expression.name!), [], scope)
      }
      return try applyResolved(try resolve(expression.name!, scope), [], expression, scope)
    case .apply:
      let operands = try toOperands(expression.args, scope)
      checkApply(expression, operands)
      return try applyResolved(
        try resolve(expression.operatorName!, scope), operands, expression, scope)
    case .operatorReference, .lambda:
      return try toOperand(expression, scope).data
    case .and, .or:
      let isAnd = expression.kind == .and
      if expression.isBulleted == true {
        let operands = try toOperands(expression.operands, scope)
        checkJunction(
          operands.map { operand in operand.data.level },
          "\(isAnd ? "Conjunction" : "Disjunction") list")
        return applyDefined(isAnd ? andLevels : orLevels, operands)
      }
      // SANY nests a chain of infix /\ or \/ to the left, so it checks each prefix of the chain.
      let name = isAnd ? "\\land" : "\\lor"
      let start = getWrittenRange(expression.operands[0])
      var operands: [Operand] = []
      var prefixLevel = constantLevel
      var isPrefixMixed = false
      for index in 0..<expression.operands.count {
        let operand = expression.operands[index]
        let analyzed = try toOperand(operand, scope)
        operands.append(analyzed)
        let levels = [prefixLevel, analyzed.data.level]
        prefixLevel = max(prefixLevel, analyzed.data.level)
        if index == 0 { continue }
        let end = getWrittenRange(operand)
        guard let start, let end, index != expression.operands.count - 1 else {
          checkJunction(levels, name)
          continue
        }
        if !isMixed(levels) { continue }
        errors.append(
          SanyError(
            location: formatRange(withRangeEnd(start, end.end)),
            message: "\(name) has both temporal formula and action as arguments."))
        isPrefixMixed = true
      }
      let data = applyDefined(isAnd ? andLevels : orLevels, operands)
      return isPrefixMixed ? data.with(isCorrect: false) : data
    case .prime:
      return try applyBuiltin(primeLevels, [expression.expression!], scope)
    case .unchanged:
      return try applyBuiltin(unchangedLevels, [expression.expression!], scope)
    case .enabled:
      return try applyBuiltin(enabledLevels, [expression.expression!], scope)
    case .always, .eventually:
      let operand = try toOperand(expression.expression!, scope)
      checkTemporal(expression, operand.data.level)
      return applyDefined(expression.kind == .always ? alwaysLevels : eventuallyLevels, [operand])
    case .ifThenElse:
      return try applyBuiltin(
        ifLevels,
        [expression.condition!, expression.consequent!, expression.alternative!],
        scope)
    case .caseOf:
      return try applyBuiltin(
        caseLevels,
        expression.arms.flatMap { [$0.condition, $0.body] } + (expression.other.map { [$0] } ?? []),
        scope)
    case .letIn:
      return try analyzeLet(expression, scope)
    case .forall, .exists:
      let data = try applyBuiltin(
        expression.kind == .forall ? forallLevels : existsLevels,
        [expression.body!],
        scope,
        expression.bounds)
      let actionBound: Bound? =
        data.level == temporalLevel
        ? try expression.bounds.first { try analyze($0.set, scope).level == actionLevel } : nil
      let range = actionBound?.set.location.range
      if let range = range {
        errors.append(
          SanyError(
            location: formatRange(range),
            message: "Action-level bound of quantified temporal formula."))
      }
      return actionBound != nil ? data.with(isCorrect: false) : data
    case .unboundedQuantifier:
      return try applyBuiltin(
        expression.isTemporal == true
          ? (expression.quantifier == .forall ? temporalForallLevels : temporalExistsLevels)
          : (expression.quantifier == .forall ? unboundedForallLevels : unboundedExistsLevels),
        [expression.body!],
        scope,
        [],
        expression.names ?? [])
    case .choose:
      return try applyBuiltin(
        expression.set != nil ? boundedChooseLevels : unboundedChooseLevels,
        [expression.body!],
        scope,
        expression.set.map { [Bound(pattern: expression.pattern!, set: $0)] } ?? [],
        getPatternNames(expression.pattern!))
    case .setEnumeration:
      return try applyBuiltin(setEnumerateLevels, expression.elements, scope)
    case .tuple:
      return try applyBuiltin(tupleLevels, expression.elements, scope)
    case .functionSet:
      return try applyBuiltin(
        setOfFcnsLevels, [expression.domain!, expression.range!], scope)
    case .product:
      return try applyBuiltin(cartesianProdLevels, expression.factors, scope)
    case .setFilter:
      return try applyBuiltin(subsetOfLevels, [expression.predicate!], scope, [expression.bound!])
    case .setMap:
      return try applyBuiltin(
        setOfAllLevels, [expression.expression!], scope, expression.bounds)
    case .functionConstruction:
      return try applyBuiltin(
        fcnConstructorLevels, [expression.body!], scope, expression.bounds)
    case .record:
      return try applyBuiltin(
        rcdConstructorLevels, expression.fields.map(\.value), scope)
    case .recordSet:
      return try applyBuiltin(
        setOfRcdsLevels, expression.fields.map(\.value), scope)
    case .except:
      var operands = [try toOperand(expression.function!, scope)]
      for update in expression.updates {
        let pathData = try reportAt(update.range) {
          applyDefined(
            seqLevels,
            try update.path.map { step in
              step.kind == .field
                ? Operand.value(createData())
                : step.args.count == 1
                  ? try toOperand(step.args[0], scope)
                  : Operand.value(
                    try reportAt(step.tupleRange) {
                      try applyBuiltin(tupleLevels, step.args, scope)
                    })
            })
        }
        let valueScope = scope.copy()
        valueScope.set(exceptAt, ScopeEntry(operands: operands))
        operands.append(
          .value(
            applyDefined(pairLevels, [.value(pathData), try toOperand(update.value, valueScope)])))
      }
      return applyDefined(exceptLevels, operands)
    case .functionApplication:
      return applyDefined(
        applyLevels,
        [
          try toOperand(expression.function!, scope),
          expression.args.count == 1
            ? try toOperand(expression.args[0], scope)
            : .value(try applyBuiltin(tupleLevels, expression.args, scope)),
        ])
    case .bracket:
      return createData()
    case .fieldAccess:
      return applyDefined(
        selectLevels,
        [
          try toOperand(expression.record!, scope),
          .value(createData()),
        ])
    case .boxAction, .angleAction:
      return try applyBuiltin(
        expression.kind == .boxAction ? squareActLevels : angleActLevels,
        [expression.action!, expression.subscript!],
        scope)
    case .weakFairness, .strongFairness:
      return try applyBuiltin(
        expression.kind == .weakFairness ? wfLevels : sfLevels,
        [expression.subscript!, expression.action!],
        scope)
    case .label:
      labelChecks += 1
      // Deviation from SANY: tla-swift keeps a labeled body's nonLeibnizParams, which LabelNode drops, so SANY accepts F(a) == lab :: ENABLED (x' = a) for an operator constant.
      let data = try analyze(expression.body!, scope)
      if checkedNodes.has(expression) { return data.with(isCorrect: true) }
      checkedNodes.set(expression, true)
      return data
    case .selection:
      let selected = expression.expression!
      let known = selectionLevels.get(selected)
      if let known = known {
        return selected.kind == .label && checkedNodes.has(selected)
          ? known.with(isCorrect: true) : known
      }
      let substituted = getSubstituted(selected)
      let data: LevelData =
        substituted != nil
        ? try analyzeSubstituted(substituted!, try getSelectedInstance(substituted!), scope)
        : try analyze(selected, scope)
      selectionLevels.set(selected, data)
      return data
    case .subexpression:
      let selection = context.goalSelections?.get(expression)
      if selection == nil { return createData() }
      let nameCount =
        expression.selectors.firstIndex { $0.kind != .name } ?? expression.selectors.count
      return try analyzeSelected(
        selection!,
        expression.selectors.prefix(nameCount).map { $0.name! },
        expression.selectors.flatMap(\.args),
        scope)
    }
  }
}
