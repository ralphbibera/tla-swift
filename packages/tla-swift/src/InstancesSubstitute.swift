/// tla-ts src/instances.ts, lines 858-1075

func substituteExpression(
  _ expression: Expression, _ rewrite: Rewrite, _ bound: [String: String]
) -> Expression {
  if hasNoOperands(expression) { return expression }
  func recurse(_ node: Expression) -> Expression { substitute(node, rewrite, bound) }
  if expression.kind == .selection && bound.allSatisfy({ $0.key == $0.value }) {
    let selected = expression.expression!
    let substituted = rewrite.selections.get(selected) ?? recurse(selected)
    rewrite.selections.set(selected, substituted)
    let copy = expression.copy()
    copy.expression = substituted
    return copy
  }
  let instantiation = rewrite.instantiation
  let params = instantiation.params
  let resolution = instantiation.isLocal ? localResolution : nil
  func isFree(_ name: String) -> Bool { bound[name] == nil && !isLocallyResolved(expression) }
  if expression.kind == .enabled && rewrite.mode == .normal {
    let copy = expression.copy()
    copy.expression = substitute(expression.expression!, getMode(rewrite, .enabled), bound)
    return copy
  }
  if (expression.kind == .weakFairness || expression.kind == .strongFairness)
    && rewrite.mode == .normal
  {
    let copy = expression.copy()
    copy.subscript = recurse(expression.subscript!)
    copy.action = recurse(expression.action!)
    copy.isEnabled = substitute(
      expression.isEnabled
        ?? {
          let angle = Expression(kind: .angleAction, location: expression.action!.location)
          angle.action = expression.action
          angle.subscript = expression.subscript
          return angle
        }(),
      getMode(rewrite, .enabled),
      bound
    )
    return copy
  }
  let enabled = substituteInEnabled(expression, rewrite, bound)
  if let enabled { return enabled }
  if expression.kind == .identifier && isFree(expression.name!) {
    let replacement =
      isForeignVariable(expression, instantiation)
      ? nil : instantiation.substitutions.get(expression.name!)
    let binding = rewrite.binding
    if let replacement, binding == nil || !isBoundOnce(replacement, instantiation) {
      let copy = withReplacedFrames(replacement, expression)
      let substitution = substitutedExpressions.get(replacement)
      if let substitution { substitutedExpressions.set(copy, substitution) }
      if rewrite.mode == .enabled
        && instantiation.substitutedVariables.contains(expression.name!)
      {
        let variable = Expression(kind: .enabledVariable, location: expression.location)
        variable.name = getEnabledVariableName(expression.name!)
        variable.substitution = copy
        return variable
      }
      return copy
    }
    if let replacement, let binding {
      binding.isReaching = true
      let reference = withSubstitutionFrames(
        createLocalIdentifier(getSubstitutionName(expression.name!), expression.location),
        substitutionFrames.get(expression) ?? []
      )
      instantiation.boundSubstitutions.references.set(reference, replacement)
      return reference
    }
    let copy = getCopy(rewrite, expression.name!)
    if copy == nil { return expression }
    let definition = instantiation.getDefinition(expression.name!)
    let arity = definition != nil ? getArity(definition!) : 0
    // TLC's SpecProcessor#processConstantDefns caches a value on the OpDefNode an instance's body still names.
    if arity == 0 && rewrite.isUnchanged(expression.name!) { return expression }
    if params.isEmpty {
      let reference = expression.copy()
      reference.name = copy!
      reference.resolution = resolution
      reference.writtenKey = expression.writtenKey ?? expression.name
      return markCall(rewrite, expression, reference)
    }
    if arity > 0 {
      let lambda = getInstanceOperator(
        copy!, params, arity, expression.location, resolution, instantiation.instanceArguments,
        instantiation.instanceOperators)
      _ = markCall(rewrite, expression, lambda.body!)
      return lambda
    }
    let application = Expression(kind: .apply, location: expression.location)
    application.operatorName = copy!
    application.args = createInstanceArguments(
      params, expression.location, instantiation.instanceArguments)
    application.resolution = resolution
    application.writtenKey = expression.writtenKey ?? expression.name
    return markCall(rewrite, expression, application)
  }
  if expression.kind == .apply && isFree(expression.operatorName!) {
    let args = expression.args.map(recurse)
    let replacement = instantiation.substitutions.get(expression.operatorName!)
    let isContextual =
      instantiation.substitutions.size > 0 || !params.isEmpty
      || contextualApplications.has(expression)
    func markContextual(_ rewritten: Expression) -> Expression {
      if isContextual { contextualApplications.add(rewritten) }
      return rewritten
    }
    if let replacement, replacement.kind == .identifier || replacement.kind == .operatorReference {
      let operatorName =
        replacement.kind == .identifier ? replacement.name! : replacement.operatorName!
      let copy = expression.copy()
      copy.operatorName = operatorName
      copy.args = args
      copy.resolution = replacement.kind == .identifier ? replacement.resolution : nil
      copy.hasSubstitutedOperator = true
      return markContextual(copy)
    }
    if let replacement, replacement.kind == .lambda,
      instantiation.instanceOperators.has(replacement), replacement.body!.kind == .apply
    {
      let copy = expression.copy()
      copy.operatorName = replacement.body!.operatorName
      let kept =
        replacement.params.isEmpty
        ? [] : Array(replacement.body!.args.dropLast(replacement.params.count))
      copy.args = kept + args
      copy.resolution = replacement.body!.resolution
      copy.hasSubstitutedOperator = true
      return markContextual(copy)
    }
    if let replacement, replacement.kind == .lambda {
      let definition = Definition(
        kind: .operatorDef, name: lambdaName, body: replacement.body!, isLocal: true,
        isRecursive: false, location: replacement.location)
      definition.params = replacement.params.map { OperatorParam(name: $0, arity: 0) }
      let letExpression = Expression(
        kind: .letIn,
        location: Point(line: expression.location.line, column: expression.location.column))
      letExpression.definitions = [definition]
      let application = expression.copy()
      application.operatorName = lambdaName
      application.args = args
      application.resolution = localResolution
      application.hasSubstitutedOperator = true
      letExpression.body = application
      return letExpression
    }
    let copy = getCopy(rewrite, expression.operatorName!)
    if copy == nil {
      let calls = instantiation.boundSubstitutions.calls
      let owners = rewrite.binding != nil ? calls.get(expression) : nil
      let keptExpression = expression.copy()
      keptExpression.args = args
      let kept = markContextual(keptExpression)
      if let owners { calls.set(kept, owners) }
      return kept
    }
    let target = expression.copy()
    target.operatorName = copy!
    target.args =
      createInstanceArguments(params, expression.location, instantiation.instanceArguments) + args
    target.resolution = resolution
    target.writtenKey = expression.writtenKey ?? expression.operatorName
    return markCall(rewrite, expression, target)
  }
  if expression.kind == .operatorReference && isFree(expression.operatorName!) {
    let replacement = instantiation.substitutions.get(expression.operatorName!)
    if let replacement,
      replacement.kind == .identifier || replacement.kind == .operatorReference
        || replacement.kind == .lambda
    {
      return withReplacedFrames(replacement, expression)
    }
    let copy = getCopy(rewrite, expression.operatorName!)
    if copy == nil { return expression }
    let definition = instantiation.getDefinition(expression.operatorName!)
    if !params.isEmpty && definition != nil {
      let lambda = getInstanceOperator(
        copy!, params, getArity(definition!), expression.location, resolution,
        instantiation.instanceArguments, instantiation.instanceOperators)
      _ = markCall(rewrite, expression, lambda.body!)
      return lambda
    }
    let target = expression.copy()
    target.operatorName = copy!
    return markCall(rewrite, expression, target)
  }
  let rename = createRenamer(rewrite)
  let mapped = mapChildren(expression) { child, names in
    names.isEmpty ? recurse(child) : substitute(child, rewrite, bindNames(bound, names, rename))
  }
  return renameNames(mapped, expression, bound, rewrite, rename)
}
