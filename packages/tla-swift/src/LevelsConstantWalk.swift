/// tla-ts src/levels.ts, lines 2615-2827

extension ConstantOperatorAnalysis {
  func walk(_ expression: Expression, _ exceptAt: Int?) throws -> Int? {
    switch expression.kind {
    case .number, .decimal, .string:
      applied = nil
      return 0
    case .exceptAt:
      applied = nil
      return exceptAt
    case .identifier:
      return context.goalSelections?.has(expression) == true
        ? nil : try walkName(expression.name!, [], exceptAt)
    case .apply:
      return try walkName(expression.operatorName!, expression.args, exceptAt)
    case .and, .or:
      return try apply(
        expression.kind == .and ? analyzer.andLevels : analyzer.orLevels,
        expression.operands,
        exceptAt)
    case .ifThenElse:
      return try apply(
        analyzer.ifLevels,
        [expression.condition!, expression.consequent!, expression.alternative!],
        exceptAt)
    case .caseOf:
      return try apply(
        analyzer.caseLevels,
        expression.arms.flatMap { [$0.condition, $0.body] }
          + (expression.other.map { [$0] } ?? []),
        exceptAt)
    case .letIn:
      if expression.recursive != nil || expression.instances != nil { return nil }
      let depth = locals.count
      for inner in expression.definitions {
        locals.append(ConstantLocal(kind: .pending, name: inner.name))
      }
      for index in 0..<expression.definitions.count {
        let inner = expression.definitions[index]
        let outerAllParams = allParams
        let outerOwnAllParams = ownAllParams
        let outerNonLeibnizParams = nonLeibnizParams
        allParams = nil
        ownAllParams = nil
        nonLeibnizParams = nil
        let params =
          inner.kind == .operatorDef && inner.params.count == 0
          ? try walk(inner.body, exceptAt)
          : nil
        locals[depth + index] = ConstantLocal(
          kind: .letIn, name: inner.name, params: params ?? 0, applied: applied,
          allParams: allParams, nonLeibnizParams: nonLeibnizParams)
        allParams = outerAllParams
        ownAllParams = outerOwnAllParams
        nonLeibnizParams = outerNonLeibnizParams
        if params == nil {
          locals.removeSubrange(depth...)
          return nil
        }
      }
      let body = try walk(expression.body!, exceptAt)
      locals.removeSubrange(depth...)
      return body
    case .forall, .exists:
      return try applyBound(
        expression.kind == .forall ? analyzer.forallLevels : analyzer.existsLevels,
        [expression.body!],
        expression.bounds.map(\.set),
        expression.bounds.map(\.pattern),
        exceptAt)
    case .choose:
      return try applyBound(
        expression.set != nil ? analyzer.boundedChooseLevels : analyzer.unboundedChooseLevels,
        [expression.body!],
        expression.set.map { [$0] } ?? [],
        [expression.pattern!],
        exceptAt)
    case .setEnumeration:
      return try apply(analyzer.setEnumerateLevels, expression.elements, exceptAt)
    case .tuple:
      return try apply(analyzer.tupleLevels, expression.elements, exceptAt)
    case .setFilter:
      return try applyBound(
        analyzer.subsetOfLevels,
        [expression.predicate!],
        [expression.bound!.set],
        [expression.bound!.pattern],
        exceptAt)
    case .setMap:
      return try applyBound(
        analyzer.setOfAllLevels,
        [expression.expression!],
        expression.bounds.map(\.set),
        expression.bounds.map(\.pattern),
        exceptAt)
    case .functionConstruction:
      if isRecursiveConstruction(expression) { return nil }
      return try applyBound(
        analyzer.fcnConstructorLevels,
        [expression.body!],
        expression.bounds.map(\.set),
        expression.bounds.map(\.pattern),
        exceptAt)
    case .record:
      return try apply(
        analyzer.rcdConstructorLevels,
        expression.fields.map { field in field.value },
        exceptAt)
    case .except:
      guard var params = try walk(expression.function!, exceptAt) else { return nil }
      var isApplying = applied != nil
      var appliedParams = applied ?? params
      constrain(params, getMaxLevel(analyzer.exceptLevels, 0))
      for update in expression.updates {
        let before = params
        let operands =
          update.path.flatMap { $0.kind == .index ? $0.args : [] } + [update.value]
        for index in 0..<operands.count {
          let operand: Int?
          if index == operands.count - 1 {
            operand = try walk(operands[index], before)
          } else {
            operand = try walk(operands[index], exceptAt)
          }
          guard let operand else { return nil }
          if applied != nil { isApplying = true }
          appliedParams |= applied ?? operand
          params |= operand
          constrain(operand, getMaxLevel(analyzer.exceptLevels, 0))
        }
      }
      applied = isApplying ? appliedParams : nil
      return params
    case .functionApplication:
      if expression.args.count == 0 { return nil }
      guard let innerApplied = try walk(expression.function!, exceptAt) else { return nil }
      let fnApplied = applied
      let args: Int?
      if expression.args.count == 1 {
        args = try walk(expression.args[0], exceptAt)
      } else {
        args = try apply(analyzer.tupleLevels, expression.args, exceptAt)
      }
      guard let args else { return nil }
      constrain(innerApplied, getMaxLevel(analyzer.applyLevels, 0))
      constrain(args, getMaxLevel(analyzer.applyLevels, 1))
      applied =
        fnApplied == nil && applied == nil
        ? nil
        : (fnApplied ?? innerApplied) | (applied ?? args)
      return innerApplied | args
    case .fieldAccess:
      let record = try walk(expression.record!, exceptAt)
      if record != nil { constrain(record!, getMaxLevel(analyzer.selectLevels, 0)) }
      return record
    default:
      return nil
    }
  }

  func run(_ definition: Definition) throws -> OperatorLevels? {
    for formal in definition.params {
      let bit = formal.arity == 0 ? getBit(formal.name) : nil
      guard let bit else { return nil }
      locals.append(ConstantLocal(kind: .formal, name: formal.name, bit: bit))
    }
    guard let body = try walk(definition.body, nil) else { return nil }
    let constraints = OrderedMap<String, Int>()
    for (bit, name) in names.enumerated() {
      if (constrained & (1 << bit)) != 0 { constraints.set(name, maxima[bit]) }
    }
    func getNames(_ bitset: Int) -> OrderedSet<String> {
      let named = OrderedSet<String>()
      for bit in 0..<names.count {
        if (bitset & (1 << bit)) != 0 { named.add(names[bit]) }
      }
      return named
    }
    return toOperatorLevels(
      definition.name, definition.params,
      LevelData(
        level: constantLevel, isCorrect: true, params: getNames(body), constraints: constraints,
        argConstraints: argConstraints, argParams: argParams,
        allParams: allParams ?? emptyParams,
        nonLeibnizParams: nonLeibnizParams ?? emptyParams,
        appliedParams: applied.map(getNames), requiredLeibnizArgs: noRequiredLeibnizArgs))
  }
}
