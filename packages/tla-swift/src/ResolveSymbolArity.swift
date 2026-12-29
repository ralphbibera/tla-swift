/// tla-ts src/resolve.ts, lines 1048-1230

func getSymbolArity(
  _ expression: Expression, _ name: String, _ scope: LocalName?, _ unit: ResolveUnit,
  _ isOperatorArgument: Bool = false
) throws -> Int? {
  let location = expression.location
  if try isSelectionReported(expression, scope, unit) { return nil }
  let renamed = renamedSymbols.get(expression)
  if let renamed = renamed { return renamed.arity }
  if isKey(name) {
    let linkedArity = findLinkedSymbol(name, unit)?.arity
    return linkedArity ?? (expression.kind == .apply ? expression.args.count : 0)
  }
  let local = lookupLocal(scope, name)
  if local?.nonFactStep != nil {
    unit.errors.push(
      SanyError(
        location: formatRange(getSpelledNameRange(expression, name)),
        message: "Step number of non-expression step used as an expression."))
    return nil
  }
  let keyword = local?.goal?.keyword
  if let keyword = keyword {
    unit.errors.push(
      SanyError(
        location: formatRange(getSpelledNameRange(expression, name)),
        message: "\(keyword) proof step selected instead of expression."))
    return nil
  }
  if checkReference(expression, scope, unit, .expression) != nil
    || (isStepName(name) && local != nil)
  {
    return expression.kind == .apply ? expression.args.count : 0
  }
  if isInstanceName(name, scope, unit) {
    let instance = lookupLocal(scope, name) ?? getModuleBinding(name, unit, nil)
    let count = expression.kind == .apply ? expression.args.count : 0
    let names = splitName(name)
    // SANY counts an instance's arguments only where an expression is expected.
    if !isOperatorArgument && instance?.kind == .instance && instance?.arity != count {
      let prefixes = getInstances(names, scope, unit)
      if expression.kind == .apply {
        _ = try matchInstanceArguments(
          getSelectors(expression), expression.selectorRanges, prefixes, scope, unit)
      }
      unit.errors.push(
        SanyError(
          location: formatRange(
            (expression.kind == .apply ? expression.argumentsRange : nil)
              ?? getSpelledNameRange(expression, name)),
          message:
            "The operator \(name) requires \(instance!.arity - (prefixes.last(where: { $0 != nil })??.arity ?? 0)) arguments."
        ))
      return nil
    }
    let range = getSpelledNameRange(expression, name)
    if !isOperatorArgument && expression.kind == .apply {
      _ = try matchInstanceArguments(
        getSelectors(expression), expression.selectorRanges,
        getInstances(names, scope, unit, names.count), scope, unit)
    }
    unit.errors.push(
      SanyError(
        location: formatRange(
          withRangeStart(
            range,
            Point(
              line: range.end.line,
              column: range.end.column - splitName(name).last!.utf16.count + 1))),
        message: "Operator name \(name) is incomplete."))
    return nil
  }
  let prefix = name.contains("!") ? splitName(name)[0] : ""
  let selected =
    prefix == "" ? nil : (lookupLocal(scope, prefix) ?? findSymbol(prefix, unit))
  if let selected = selected,
    !isSelectableKind(selected.kind) || lookupLocal(scope, prefix)?.nonFactStep != nil
  {
    reportUnselectable(
      prefix,
      (expression.kind != .operatorReference ? getItem(expression.selectorRanges, 0) : nil)
        ?? getSpelledNameRange(expression, name),
      unit)
    return nil
  }
  if try expression.kind != .operatorReference && prefix != ""
    && isPendingSelectionReported(
      prefix,
      expression.kind == .apply && expression.argumentCounts != nil
        ? Array(expression.args.prefix(expression.argumentCounts![0])) : [],
      getItem(expression.selectorRanges, 0),
      (expression.kind == .apply ? getItem(expression.argumentRanges, 0) ?? nil : nil)
        ?? location.range,
      scope,
      unit)
  {
    return nil
  }
  if let local = local, expression.kind != .operatorReference {
    expression.resolution =
      local.isSelf
      ? selfResolution : local.kind == .definition ? definitionResolution : localResolution
  }
  if let local = local { return local.arity }
  let binding = unit.bindings.get(name)
  if let binding, !binding.isSubstituted, case .assumeProve = binding.goal?.statement {
    return binding.arity
  }
  let symbol = findSymbol(name, unit)
  if let symbol = symbol {
    unit.linkSymbol(symbol.key!)
    if expression.kind == .identifier {
      expression.name = symbol.key!
    } else {
      expression.operatorName = symbol.key!
    }
    if symbol.kind == .variable, let range = symbol.range {
      variableDeclarations.set(expression, range)
    }
    for application in operandApplications.get(expression) ?? [] {
      application.operatorName = symbol.key!
    }
    renamedSymbols.set(expression, symbol)
    return symbol.arity
  }
  let parts = splitName(name)
  let isSelectedInto = (0..<max(parts.count - 1, 0)).contains { index in
    let head = parts.prefix(index + 1).joined(separator: "!")
    let headBinding = lookupLocal(scope, head) ?? findSymbol(head, unit)
    return headBinding != nil && headBinding!.kind != .instance
  }
  if (selected != nil && isSelectedInto) || (prefix != "" && isFact(prefix, unit)) {
    return expression.kind == .apply ? expression.args.count : 0
  }
  let fixity = getFixity(expression)
  let isOperatorApplication = expression.kind == .operatorReference || fixity != nil
  if !isOperatorSymbol(name) || isStepName(name) || !isOperatorApplication {
    if !isOperatorArgument && expression.kind == .apply {
      _ = try matchInstanceArguments(
        getSelectors(expression), expression.selectorRanges,
        getInstances(parts, scope, unit), scope, unit)
    }
    unit.errors.push(
      SanyError(
        location: formatRange(getSpelledNameRange(expression, name)),
        message: "Unknown operator: `\(resolveSynonym(name))'."))
    return nil
  }
  let spelling = expression.spelling ?? name
  unit.errors.push(
    SanyError(
      location: formatRange(
        fixity == "prefix" && spelling == "-."
          ? getNameRange(location, "-") : getSpelledNameRange(expression, name)),
      message: "Could not find declaration or definition of symbol '\(spelling)'."))
  if fixity != nil { unresolvedExpressions.add(expression) }
  if fixity != nil, let range = location.range {
    unit.errors.push(
      SanyError(
        location: formatRange(range),
        message: "Couldn't resolve \(fixity!) operator symbol `\(spelling)'."))
  }
  return nil
}
