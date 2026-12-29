/// tla-ts src/resolve.ts, lines 1413-1623

func getInstances(
  _ names: [String], _ scope: LocalName?, _ unit: ResolveUnit, _ prefixCount: Int? = nil
) -> [InstancePrefix?] {
  let prefixCount = prefixCount ?? names.count - 1
  let prefixes = (0..<max(prefixCount, 0)).map { names.prefix($0 + 1).joined(separator: "!") }
  let bindings = prefixes.map {
    lookupLocal(scope, $0) ?? getModuleBinding($0, unit, nil)
  }
  let end = bindings.firstIndex { $0 != nil && $0!.kind != .instance }
  return bindings.enumerated().map { index, binding in
    binding?.kind == .instance && (end == nil || index < end!)
      ? InstancePrefix(
        name: prefixes[index], arity: binding!.arity, params: binding!.params,
        range: binding!.range)
      : nil
  }
}

func matchInstanceArguments(
  _ selectors: [Selector], _ ranges: [SourceRange]?, _ instances: [InstancePrefix?],
  _ scope: LocalName?, _ unit: ResolveUnit
) throws -> [Bool] {
  var matches: [Bool] = []
  for (position, instance) in instances.enumerated() {
    let selector = selectors[position]
    guard let instance, selector.kind == .name else { continue }
    let offset = (getItem(instances, position - 1) ?? nil)?.arity ?? 0
    for (index, argument) in selector.args.enumerated() {
      matches.append(
        try matchArgument(
          argument,
          getItem(instance.params, offset + index) ?? 0,
          offset + index,
          instance.name,
          getItem(ranges, position),
          scope,
          unit
        ))
    }
  }
  return matches
}

func findInstance(_ name: String, _ scope: LocalName?, _ unit: ResolveUnit) -> InstancePrefix? {
  let names = splitName(name)
  return getItem(getInstances(names, scope, unit, names.count), 0) ?? nil
}

func isInstanceArityReported(
  _ expression: Expression, _ scope: LocalName?, _ unit: ResolveUnit
) throws -> Bool {
  if !isReference(expression) { return false }
  let name: String? =
    expression.kind == .subexpression
    ? nil
    : expression.kind == .identifier
      ? expression.name
      : expression.operatorName
  if let name, !name.contains("!") { return false }
  let selectors = getSelectors(expression)
  let nameCount = selectors.firstIndex { $0.kind != .name }
  let names = selectors.prefix(nameCount ?? selectors.count).filter { $0.kind == .name }
  let instances = getInstances(
    names.map { $0.name! },
    scope,
    unit,
    nameCount == nil ? names.count - 1 : names.count
  )
  let index = instances.enumerated().first { position, instance in
    instance != nil
      && ((getItem(instances, position - 1) ?? nil)?.arity ?? 0) + names[position].args.count
        != instance!.arity
  }?.offset
  guard let index, let instance = instances[index] else { return false }
  _ = try matchInstanceArguments(
    selectors,
    expression.selectorRanges,
    Array(instances.prefix(index)),
    scope,
    unit
  )
  let range =
    (expression.kind == .identifier ? nil : getItem(expression.argumentRanges, index) ?? nil)
    ?? expression.location.range
  if let range {
    unit.errors.push(
      SanyError(
        location: formatRange(range),
        message:
          "The operator \(instance.name) requires \(instance.arity - ((getItem(instances, index - 1) ?? nil)?.arity ?? 0)) arguments."
      ))
  }
  return true
}

func isArgumentCountReported(
  _ callee: Binding?, _ expression: Expression, _ name: String, _ unit: ResolveUnit
) -> Bool {
  guard let callee, callee.kind == .definition, let params = callee.params,
    params.count != callee.arity
  else { return false }
  let range =
    expression.kind == .identifier
    ? getSpelledNameRange(expression, name)
    : expression.location.range
  if let range, !unit.isGenerated {
    unit.errors.push(
      SanyError(
        location: formatRange(range),
        message:
          "Wrong number of arguments (\(expression.kind == .identifier ? 0 : expression.args.count)) given to operator '\(resolveSynonym(name))', \nwhich requires \(params.count) arguments."
      ))
  }
  return true
}

func reportAt(_ unit: ResolveUnit, _ range: SourceRange?, _ message: String) {
  if let range {
    unit.errors.push(SanyError(location: formatRange(range), message: message))
  }
}

func resolveExpressionArgument(
  _ argument: Expression, _ scope: LocalName?, _ unit: ResolveUnit
) throws {
  let selectionError = operatorSelectionErrors.get(argument)
  // Deviation from SANY: SANY names its internal node kind here, where tla-swift words it as for a name.
  if argument.kind == .lambda && argument.operatorName != nil {
    unresolvedExpressions.add(argument)
    reportAt(
      unit,
      argument.location.range,
      "The operator \(resolveSynonym(argument.operatorName!)) requires 1 arguments."
    )
  } else if let selectionError {
    unit.errors.push(selectionError)
  } else if argument.kind == .lambda && argument.location.range != nil {
    unresolvedExpressions.add(argument)
    reportAt(
      unit,
      argument.location.range,
      "LAMBDA expression used where an expression is required."
    )
  } else if argument.kind == .operatorReference {
    unresolvedExpressions.add(argument)
    let operatorName = argument.operatorName!
    let argArity = try getSymbolArity(argument, operatorName, scope, unit)
    if let argArity {
      reportAt(
        unit,
        argument.location.range,
        "The operator \(resolveSynonym(operatorName)) requires \(argArity) arguments."
      )
    }
  } else {
    try resolveExpression(argument, scope, unit)
  }
}

func getSelectorArgumentError(
  _ reference: Expression, _ isDefEntry: Bool = false
) -> SelectorArgumentError? {
  if !isReference(reference) { return nil }
  // SANY reads a reference that ends in arguments as an application, not as a selector's arguments, outside a DEF clause.
  let selectors =
    isDefEntry || reference.kind == .subexpression
      || (reference.kind == .apply && reference.argumentCounts?.last == 0)
    ? getSelectors(reference)
    : []
  guard let index = selectors.firstIndex(where: { !$0.args.isEmpty }) else { return nil }
  let selector = selectors[index]
  return SelectorArgumentError(
    index: index,
    range: getItem(reference.selectorRanges, index),
    message:
      "Selector `\(selector.kind == .name ? selector.name! : "!(...)")' should not have argument(s)."
  )
}

func reportOperatorArity(
  _ name: String, _ arity: Int, _ expected: Int, _ index: Int, _ operatorName: String,
  _ operatorRange: SourceRange?, _ scope: LocalName?, _ unit: ResolveUnit
) {
  let definition =
    findInstance(operatorName, scope, unit)?.range ?? findBinding(operatorName, scope, unit)?.range
  guard let definition else { return }
  reportAt(
    unit,
    operatorRange,
    "Operator with incorrect arity passed as argument. \nOperator '\(resolveSynonym(name))' of arity \(arity) is argument number \(index + 1) (counting from 1) to operator `\(formatRange(definition))', \nbut an operator of arity \(expected) was expected."
  )
}

func isSelectorArgumentReported(_ reference: Expression, _ unit: ResolveUnit) -> Bool {
  let argumentError = getSelectorArgumentError(reference)
  if let argumentError { reportAt(unit, argumentError.range, argumentError.message) }
  return argumentError != nil
}
