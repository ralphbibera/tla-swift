/// tla-ts src/instances.ts, lines 692-856

func getEnabledVariableName(_ name: String) -> String { "\(name)@ENABLED" }

func getMode(_ rewrite: Rewrite, _ mode: RewriteMode) -> Rewrite {
  rewrite.modes.rewrites[mode] ?? rewrite
}

func isForeignVariable(_ expression: Expression, _ instantiation: Instantiation) -> Bool {
  guard let declaration = variableDeclarations.get(expression) else { return false }
  return !isSameRange(declaration, instantiation.variableRanges.get(expression.name!) ?? nil)
}

// Deviation from TLC: Tool#enabled binds a primed variable by name through TLCStateMut#bind, so a variable another module declares under the same name shares the substituted one's slot.
func isVariable(_ expression: Expression, _ rewrite: Rewrite, _ bound: [String: String]) -> Bool {
  expression.kind == .identifier && bound[expression.name!] == nil
    && !isLocallyResolved(expression)
    && rewrite.instantiation.substitutedVariables.contains(expression.name!)
    && !isForeignVariable(expression, rewrite.instantiation)
}

func substituteInEnabled(
  _ expression: Expression, _ rewrite: Rewrite, _ bound: [String: String]
) -> Expression? {
  if rewrite.mode == .normal { return nil }
  if rewrite.mode == .primed {
    if isVariable(expression, rewrite, bound) && expression.kind == .identifier {
      let identifier = Expression(kind: .identifier, location: expression.location)
      identifier.name = getEnabledVariableName(expression.name!)
      return identifier
    }
    return nil
  }
  if expression.kind == .prime {
    let copy = expression.copy()
    copy.expression = substitute(expression.expression!, getMode(rewrite, .primed), bound)
    return copy
  }
  return nil
}

func createLocalIdentifier(_ name: String, _ location: SourceLocation) -> Expression {
  let identifier = Expression(kind: .identifier, location: location)
  identifier.name = name
  identifier.resolution = localResolution
  return identifier
}

func createSyntheticIdentifier(_ name: String, _ location: SourceLocation) -> Expression {
  let identifier = createLocalIdentifier(name, location)
  syntheticIdentifiers.add(identifier)
  return identifier
}

func createLocalArguments(_ params: [OperatorParam], _ location: SourceLocation) -> [Expression] {
  params.map { param in
    let argument = createSyntheticIdentifier(param.name, location)
    untracedExpressions.add(argument)
    return argument
  }
}

func createInstanceArguments(
  _ params: [OperatorParam], _ location: SourceLocation, _ instanceArguments: WeakSet<Expression>
) -> [Expression] {
  createLocalArguments(params, location).map { argument in
    instanceArguments.add(argument)
    return argument
  }
}

func createLocalAlias(
  _ name: String, _ key: String, _ params: [OperatorParam], _ forwarded: [OperatorParam],
  _ location: SourceLocation, _ resolution: LocalResolution? = nil
) -> Definition {
  let body: Expression
  if forwarded.isEmpty {
    body = Expression(kind: .identifier, location: location)
    body.name = key
  } else {
    body = Expression(kind: .apply, location: location)
    body.operatorName = key
    body.args = createLocalArguments(forwarded, location)
  }
  body.resolution = resolution
  untracedExpressions.add(body)
  let definition = Definition(
    kind: .operatorDef, name: name, body: body, isLocal: true, isRecursive: false,
    location: location)
  definition.params = params
  return definition
}

func getInstanceOperator(
  _ key: String, _ params: [OperatorParam], _ arity: Int, _ location: SourceLocation,
  _ resolution: LocalResolution?, _ instanceArguments: WeakSet<Expression>,
  _ instanceOperators: WeakSet<Expression>
) -> Expression {
  let names = (0..<arity).map { getArgumentName($0) }
  let args =
    createInstanceArguments(params, location, instanceArguments)
    + names.map { createSyntheticIdentifier($0, location) }
  let body = Expression(kind: .apply, location: location)
  body.operatorName = key
  body.args = args
  body.resolution = resolution
  untracedExpressions.add(body)
  for argument in args { untracedExpressions.add(argument) }
  let operatorExpression = Expression(kind: .lambda, location: location)
  operatorExpression.params = names
  operatorExpression.body = body
  instanceOperators.add(operatorExpression)
  return operatorExpression
}

func getCopy(_ rewrite: Rewrite, _ key: String) -> String? {
  rewrite.instantiation.isParameterized(key) ? copyDefinition(rewrite, key) : nil
}

func markCall(_ rewrite: Rewrite, _ source: Expression, _ reference: Expression) -> Expression {
  if let binding = rewrite.binding {
    binding.isReaching = true
    let calls = rewrite.instantiation.boundSubstitutions.calls
    calls.set(reference, (calls.get(source) ?? []) + [rewrite.instantiation])
  }
  return reference
}

func substitute(_ expression: Expression, _ rewrite: Rewrite, _ bound: [String: String])
  -> Expression
{
  let substituted = substituteExpression(expression, rewrite, bound)
  if rewrite.mode == .enabled { rewrite.instantiation.enabledSubstitutions.add(substituted) }
  if syntheticIdentifiers.has(expression) { syntheticIdentifiers.add(substituted) }
  if untracedExpressions.has(expression) { untracedExpressions.add(substituted) }
  let instanceArguments = rewrite.instantiation.instanceArguments
  if instanceArguments.has(expression) { instanceArguments.add(substituted) }
  let instanceOperators = rewrite.instantiation.instanceOperators
  if instanceOperators.has(expression) { instanceOperators.add(substituted) }
  copyResolution(expression, substituted)
  let substitution = substitutedExpressions.get(expression)
  guard let substitution, substituted !== expression,
    !substitutedExpressions.has(substituted)
  else { return substituted }
  substitutedExpressions.set(substituted, substitution)
  if substitutionFrames.isEmpty { return substituted }
  let frames = substitutionFrames.get(expression)
  if let frames = frames, !substitutionFrames.has(substituted) {
    substitutionFrames.set(substituted, frames)
  }
  return substituted
}
