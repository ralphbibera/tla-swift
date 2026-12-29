/// tla-ts src/resolve.ts, lines 1895-2210

func resolveLambda(_ expression: Expression, _ scope: LocalName?, _ unit: ResolveUnit) throws {
  var inner = unit
  inner.labelParams = unit.labelParams + expression.params
  try resolveExpression(
    expression.body!,
    bindNames(scope, expression.params, expression.paramRanges, unit),
    inner)
}

func resolveExpression(_ expression: Expression, _ scope: LocalName?, _ unit: ResolveUnit) throws {
  if selections.has(expression) && !unit.isGenerated {
    if let reference = selections.get(expression), isReference(reference),
      try isHeadReported(reference, false, scope, unit)
    {
      emptyExpressions.add(expression)
      return
    }
    if let failed = findNullSelection(nullSelections.get(expression)) {
      emptyExpressions.add(expression)
      try matchApplications(failed.applications, scope, unit)
      unit.errors.push(failed.error)
      return
    }
    var inner = unit
    inner.isGenerated = true
    try resolveExpression(expression, scope, inner)
    return
  }
  switch expression.kind {
  case .number, .decimal, .string:
    return
  case .exceptAt:
    if !unit.isInExcept && expression !== unit.stepAt, let range = expression.location.range {
      emptyExpressions.add(expression)
      unit.errors.push(
        SanyError(
          location: formatRange(range),
          message: "@ used where its meaning is not defined."))
    }
    return
  case .identifier:
    let name = expression.name!
    let arity =
      try isInstanceArityReported(expression, scope, unit)
      ? nil : getSymbolArity(expression, name, scope, unit)
    if arity == 0 {
      let binding = findBinding(name, scope, unit)
      let kind = binding?.kind
      // SANY's selector chooses no operand of a variable, theorem, step or NEW symbol, unlike of a constant or definition.
      if kind == .variable || kind == .theorem || kind?.isNew == true || isFact(name, unit) {
        emptyExpressions.add(expression)
      }
      if isAssumeProveTheorem(name, scope, unit) {
        unit.errors.push(
          SanyError(
            location: formatRange(getSpelledNameRange(expression, name)),
            message: "ASSUME/PROVE used where an expression is required."))
        return
      }
      _ = isArgumentCountReported(binding, expression, name, unit)
      return
    }
    if arity != nil {
      unit.errors.push(
        SanyError(
          location: formatRange(getSpelledNameRange(expression, name)),
          message: "The operator \(resolveSynonym(name)) requires \(arity!) arguments."))
    }
    emptyExpressions.add(expression)
    return
  case .operatorReference:
    let name = expression.operatorName!
    guard let range = expression.location.range else { return }
    // SANY reads an operator fact with Generator#selectorToNode, so it names an unknown one instead of a missing declaration.
    if findBinding(name, scope, unit) == nil {
      unit.errors.push(
        SanyError(
          location: formatRange(range),
          message: "Unknown operator: `\(resolveSynonym(name))'."))
      return
    }
    let arity = try getSymbolArity(expression, name, scope, unit)
    if arity != nil {
      unit.errors.push(
        SanyError(
          location: formatRange(range),
          message: "The operator \(resolveSynonym(name)) requires \(arity!) arguments."))
    }
    return
  case .apply:
    try resolveApply(expression, scope, unit)
    return
  case .lambda:
    if selections.has(expression) {
      try resolveLambda(expression, scope, unit)
    } else if let range = expression.location.range {
      unresolvedExpressions.add(expression)
      unit.errors.push(
        SanyError(
          location: formatRange(range),
          message: "LAMBDA expression used where an expression is required."))
    }
    return
  case .and, .or:
    try resolveExpressions(expression.operands, scope, unit)
    return
  case .prime, .unchanged, .enabled, .always, .eventually:
    try resolveExpression(expression.expression!, scope, unit)
    return
  case .ifThenElse:
    try resolveExpression(expression.condition!, scope, unit)
    try resolveExpression(expression.consequent!, scope, unit)
    try resolveExpression(expression.alternative!, scope, unit)
    return
  case .caseOf:
    for index in 0..<expression.arms.count {
      try resolveExpression(expression.arms[index].condition, scope, unit)
      try resolveExpression(expression.arms[index].body, scope, unit)
    }
    if let other = expression.other { try resolveExpression(other, scope, unit) }
    return
  case .letIn:
    try resolveExpression(
      expression.body!,
      try resolveDefinitions(
        expression.definitions,
        scope,
        unit,
        expression.instances ?? [],
        expression.recursive ?? []),
      unit)
    return
  case .forall, .exists, .functionConstruction:
    try resolveExpression(
      expression.body!,
      try resolveBounds(expression.bounds, scope, unit),
      bindLabelParams(unit, getBoundNames(expression.bounds)))
    return
  case .unboundedQuantifier:
    try resolveExpression(
      expression.body!,
      bindNames(scope, expression.names!, expression.nameRanges, unit),
      bindLabelParams(unit, expression.names!))
    return
  case .choose:
    if let set = expression.set { try resolveExpression(set, scope, unit) }
    let range = expression.location.range
    // SANY locates the identifier of an unbounded CHOOSE x at the CHOOSE.
    let ranges =
      expression.set == nil && expression.pattern!.kind == .name && range != nil
      ? [withRangeEnd(range!, Point(line: range!.start.line, column: range!.start.column + 5))]
      : expression.pattern!.ranges
    try resolveExpression(
      expression.body!,
      bindNames(scope, getPatternNames(expression.pattern!), ranges, unit),
      bindLabelParams(unit, getPatternNames(expression.pattern!)))
    return
  case .setEnumeration, .tuple:
    try resolveExpressions(expression.elements, scope, unit)
    return
  case .setFilter:
    try resolveExpression(
      expression.predicate!,
      try resolveBounds([expression.bound!], scope, unit),
      bindLabelParams(unit, getPatternNames(expression.bound!.pattern)))
    return
  case .setMap:
    try resolveExpression(
      expression.expression!,
      try resolveBounds(expression.bounds, scope, unit),
      bindLabelParams(unit, getBoundNames(expression.bounds)))
    return
  case .functionSet:
    try resolveExpression(expression.domain!, scope, unit)
    try resolveExpression(expression.range!, scope, unit)
    return
  case .record, .recordSet:
    for index in 0..<expression.fields.count {
      let field = expression.fields[index]
      if let earlier = expression.fields.firstIndex(where: { $0.name == field.name }),
        earlier < index
      {
        unit.errors.push(
          SanyError(
            location: formatRange(getNameRange(field.location, field.name)),
            message: "Non-unique fields in constructor."))
      }
      try resolveExpression(field.value, scope, unit)
    }
    return
  case .except:
    try resolveExpression(expression.function!, scope, unit)
    for index in 0..<expression.updates.count {
      let update = expression.updates[index]
      for position in 0..<update.path.count {
        let step = update.path[position]
        if step.kind == .index { try resolveExpressions(step.args, scope, unit) }
      }
      var inner = unit
      inner.isInExcept = true
      try resolveExpression(update.value, scope, inner)
    }
    return
  case .functionApplication:
    let applied = expression.function!
    let name: String?
    if applied.kind == .identifier {
      name = applied.name
    } else if applied.kind == .apply {
      name = applied.operatorName
    } else {
      name = nil
    }
    let arity = name == nil ? nil : findBinding(name!, scope, unit)?.functionArity
    try resolveExpression(applied, scope, unit)
    // SANY generates neither the arguments nor the application of a function it failed to generate.
    if unresolvedExpressions.has(applied) {
      unresolvedExpressions.add(expression)
      return
    }
    let count = expression.args.count
    if arity == nil || count < 2 || arity! == count || isEmptyExpression(applied) {
      try resolveExpressions(expression.args, scope, unit)
      return
    }
    emptyExpressions.add(expression)
    if let range = expression.location.range {
      unit.errors.push(
        SanyError(
          location: formatRange(range),
          message:
            "Function '\(name!)' is defined with \(arity!) parameters, but is applied to \(count) arguments."
        ))
    }
    return
  case .fieldAccess:
    try resolveExpression(expression.record!, scope, unit)
    return
  case .product:
    try resolveExpressions(expression.factors, scope, unit)
    return
  case .boxAction, .angleAction:
    try resolveExpression(expression.action!, scope, unit)
    try resolveExpression(expression.`subscript`!, scope, unit)
    return
  case .weakFairness, .strongFairness:
    try resolveExpression(expression.`subscript`!, scope, unit)
    try resolveExpression(expression.action!, scope, unit)
    return
  case .label:
    if isLabelReported(expression.location, unit) { return }
    var inner = unit
    inner.labelParams = []
    inner.labels = LabelSet()
    try resolveExpression(expression.body!, scope, inner)
    checkLabel(
      expression.name!, expression.params, expression.paramRanges, expression.location, scope, unit)
    return
  case .subexpression:
    if try isSubexpressionReported(expression, scope, unit) {
      emptyExpressions.add(expression)
    }
    return
  case .bracket:
    unresolvedExpressions.add(expression)
    if let range = expression.location.range {
      unit.errors.push(
        SanyError(
          location: formatRange(withRangeEnd(range, range.start)),
          message: "Unsupported expression type `['."))
    }
    return
  case .selection, .enabledVariable:
    return
  }
}

func resolveExpressions(_ expressions: [Expression], _ scope: LocalName?, _ unit: ResolveUnit)
  throws
{
  for index in 0..<expressions.count {
    try resolveExpression(expressions[index], scope, unit)
  }
}

func bindLabelParams(_ unit: ResolveUnit, _ names: [String]) -> ResolveUnit {
  var inner = unit
  inner.labelParams = unit.labelParams + names
  return inner
}
