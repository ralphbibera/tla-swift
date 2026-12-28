/// tla-ts src/resolve.ts, lines 1624-1894

func matchArgument(
  _ innerArgument: Expression, _ expected: Int, _ index: Int, _ operatorName: String,
  _ operatorRange: SourceRange?, _ scope: LocalName?, _ unit: ResolveUnit
) throws -> Bool {
  if expected == 0 {
    try resolveExpressionArgument(innerArgument, scope, unit)
    return true
  }
  let parenthesized = parenthesizedRanges.get(innerArgument)
  if let parenthesized = parenthesized {
    reportAt(
      unit,
      parenthesized,
      "An expression appears as argument number \(index + 1) (counting from 1) to operator '\(operatorName)', in a position an operator is required."
    )
    return false
  }
  let reference = selections.get(innerArgument) ?? innerArgument
  if isSelectorArgumentReported(reference, unit) { return false }
  if innerArgument.kind == .lambda {
    if selections.has(innerArgument) {
      try resolveExpression(innerArgument, scope, unit)
    } else {
      try resolveLambda(innerArgument, scope, unit)
    }
    if findNullError(nullSelections.get(innerArgument)) != nil { return false }
    let isMatched = innerArgument.params.count == expected
    if !isMatched && selections.has(innerArgument) {
      reportAt(
        unit,
        innerArgument.location.range,
        "Expected arity \(expected) but found operator of arity \(innerArgument.params.count)."
      )
    } else if !isMatched && innerArgument.location.range != nil
      && innerArgument.operatorName == nil
    {
      reportAt(
        unit,
        operatorRange,
        "Lambda expression with arity \(innerArgument.params.count) used as argument \(index + 1) of operator `\(operatorName)', \nbut an operator of arity \(expected) is required."
      )
    } else if !isMatched && innerArgument.operatorName != nil {
      reportOperatorArity(
        innerArgument.operatorName!,
        innerArgument.params.count,
        expected,
        index,
        operatorName,
        operatorRange,
        scope,
        unit
      )
    }
    return isMatched && !operatorParamSelections.has(innerArgument)
  }
  if reference !== innerArgument {
    let failed = findNullError(nullSelections.get(innerArgument))
    if let failed = failed { unit.errors.push(failed) }
    if failed == nil {
      reportAt(
        unit,
        reference.location.range,
        "Expected arity \(expected) but found operator of arity 0."
      )
    }
    return false
  }
  if innerArgument.kind == .subexpression {
    try resolveExpression(innerArgument, scope, unit)
    return false
  }
  if innerArgument.kind == .exceptAt {
    reportAt(unit, innerArgument.location.range, "Unknown operator: `@'.")
    return false
  }
  if innerArgument.kind != .identifier && innerArgument.kind != .operatorReference {
    reportAt(
      unit,
      innerArgument.location.range,
      "An expression appears as argument number \(index + 1) (counting from 1) to operator '\(operatorName)', in a position an operator is required."
    )
    return false
  }
  let name =
    innerArgument.kind == .identifier ? innerArgument.name! : innerArgument.operatorName!
  let binding = findBinding(name, scope, unit)
  let argParams = binding?.kind == .theorem ? [] : (binding?.params ?? [])
  let argArity = try getSymbolArity(innerArgument, name, scope, unit, true)
  if innerArgument.kind == .identifier && argArity != nil && argArity != expected {
    reportAt(
      unit,
      getSpelledNameRange(innerArgument, name),
      "Expected arity \(expected) but found operator of arity \(argArity!)."
    )
  }
  if innerArgument.kind == .operatorReference && argArity != nil && argArity != expected {
    reportOperatorArity(name, argArity!, expected, index, operatorName, operatorRange, scope, unit)
  }
  if argArity == expected && isAssumeProveTheorem(name, scope, unit) {
    reportAt(
      unit,
      innerArgument.location.range,
      "ASSUME/PROVE used where an expression is required."
    )
    return false
  }
  // Deviation from SANY: OpDefNode#matchingOpArgOperand reads as many parameters as a RECURSIVE declaration gives and crashes when the definition has fewer.
  return argArity == expected && argParams.allSatisfy { param in param == 0 }
}

func reportApplyArity(
  _ expression: Expression, _ operatorName: String, _ arity: Int, _ scope: LocalName?,
  _ unit: ResolveUnit
) throws {
  let instances = getInstances(splitName(operatorName), scope, unit)
  _ = try matchInstanceArguments(
    getNameSelectors(operatorName, expression.args, expression.argumentCounts),
    expression.selectorRanges,
    instances,
    scope,
    unit
  )
  unit.errors.push(
    SanyError(
      location: formatRange(
        expression.argumentsRange ?? getSpelledNameRange(expression, operatorName)),
      message:
        "The operator \(resolveSynonym(operatorName)) requires \(arity - (instances.last(where: { $0 != nil })??.arity ?? 0)) arguments."
    ))
}

func matchOperatorArguments(
  _ expression: Expression, _ operatorName: String, _ params: [Int], _ scope: LocalName?,
  _ unit: ResolveUnit
) throws -> [Bool] {
  var matches = try matchInstanceArguments(
    getNameSelectors(operatorName, expression.args, expression.argumentCounts),
    expression.selectorRanges,
    getInstances(splitName(operatorName), scope, unit),
    scope,
    unit
  )
  let operatorRange =
    expression.selectorRanges?.last ?? getSpelledNameRange(expression, operatorName)
  let prefixCount = matches.count
  var index = prefixCount
  while index < min(params.count, expression.args.count) {
    matches.append(
      try matchArgument(
        expression.args[index], params[index], index, operatorName, operatorRange, scope, unit))
    index += 1
  }
  return matches
}

func resolveApply(_ expression: Expression, _ scope: LocalName?, _ unit: ResolveUnit) throws {
  let operatorName = expression.operatorName!
  let callee =
    findBinding(operatorName, scope, unit)
    ?? renamedSymbols.get(expression)
    ?? findLinkedSymbol(operatorName, unit)
  let arity: Int? =
    try isInstanceArityReported(expression, scope, unit)
    ? nil : getSymbolArity(expression, operatorName, scope, unit)
  if arity != nil && arity != expression.args.count {
    try reportApplyArity(expression, operatorName, arity!, scope, unit)
  }
  if arity != expression.args.count {
    emptyExpressions.add(expression)
    return
  }
  var params: [Int]?
  if let callee {
    params =
      callee.kind == .definition || callee.kind == .theorem
      ? callee.params : expression.args.map { _ in 0 }
  }
  guard let params else {
    for argument in expression.args { try resolveArgument(argument, scope, unit) }
    return
  }
  var matches: [Bool] = []
  if operatorName == selectionName {
    var plain = unit
    plain.isGenerated = false
    for (index, (argument, param)) in zip(expression.args, params).enumerated() {
      let source = selectionArguments.get(argument)
      matches.append(
        try matchArgument(
          argument,
          param,
          source?.index ?? index,
          source?.operatorName ?? operatorName,
          source?.range ?? expression.selectorRanges?.last
            ?? getSpelledNameRange(expression, operatorName),
          scope,
          plain
        ))
    }
  } else {
    matches = try matchOperatorArguments(expression, operatorName, params, scope, unit)
  }
  if isAssumeProveTheorem(operatorName, scope, unit) && expression.location.range != nil {
    unit.errors.push(
      SanyError(
        location: formatRange(expression.location.range!),
        message: "ASSUME/PROVE used where an expression is required."
      ))
    return
  }
  if isArgumentCountReported(callee, expression, operatorName, unit) { return }
  if callee?.kind == .theorem { return }
  for index in 0..<matches.count {
    let isMatched = matches[index]

    if !isMatched && expression.location.range != nil {
      unit.errors.push(
        SanyError(
          location: formatRange(expression.location.range!),
          message:
            "Argument number \(index + 1) to operator '\(operatorName)' \nshould be a \(getItem(params, index).map(String.init) ?? "undefined")-parameter operator."
        ))
    }
  }
}

func resolveArgument(_ argument: Expression, _ scope: LocalName?, _ unit: ResolveUnit) throws {
  if argument.kind == .identifier {
    _ = try getSymbolArity(argument, argument.name!, scope, unit)
  } else {
    try resolveExpression(argument, scope, unit)
  }
}

func matchApplications(
  _ applications: [SelectionArguments], _ scope: LocalName?, _ unit: ResolveUnit
) throws {
  for application in applications {
    for (index, (argument, param)) in zip(application.args, application.params).enumerated() {
      let source = selectionArguments.get(argument)
      _ = try matchArgument(
        argument,
        param,
        source?.index ?? index,
        source?.operatorName ?? application.operatorName,
        source?.range ?? application.range,
        scope,
        unit
      )
    }
  }
}

func isSelectionReported(
  _ expression: Expression, _ scope: LocalName?, _ unit: ResolveUnit
) throws -> Bool {
  guard let failed = selectionErrors.get(expression) else { return false }
  try matchApplications(failed.applications, scope, unit)
  unit.errors.push(findNullError(failed.nulls) ?? failed.error)
  return true
}
