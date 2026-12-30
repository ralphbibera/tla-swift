/// tla-ts src/liveness.ts, lines 478-721

func expandTemporal(
  _ expression: Expression,
  _ scope: Scope?,
  _ environment: Environment,
  _ isProperty: Bool,
  _ expansion: Expansion = Expansion()
) throws -> [ExpandedExpression] {
  try checkEngineStack()
  func expand(
    _ child: Expression,
    _ childScope: Scope?,
    _ childName: String?,
    _ childExpanding: Set<ObjectIdentifier>? = nil,
    _ definition: Definition? = nil,
    _ substitutions: [ExpandedSubstitutions]? = nil,
    _ pathName: String? = nil
  ) throws -> [ExpandedExpression] {
    try expandTemporal(
      child,
      childScope,
      environment,
      isProperty,
      Expansion(
        name: childName,
        path: pathName == nil ? expansion.path : expansion.path + [pathName!],
        expanding: childExpanding ?? expansion.expanding,
        isSubstituted:
          expansion.isSubstituted
          || (definition.map { environment.substitutedDefinitions.has($0) } ?? false),
        frames:
          expansion.frames
          + (substitutionFrames.get(child) ?? []).filter { frame in
            !expansion.frames.contains { $0 === frame }
          },
        substitutions: substitutions ?? expansion.substitutions
      )
    )
  }
  func getLeaf(
    _ theorem: TheoremReference? = nil,
    _ argumentFreeDefinition: Definition? = nil,
    _ whole: Expression? = nil
  ) -> [ExpandedExpression] {
    [
      ExpandedExpression(
        expression: expression,
        scope: scope,
        name: expansion.name,
        path: expansion.path,
        frames: expansion.frames,
        theorem: theorem,
        argumentFreeDefinition: argumentFreeDefinition,
        substitutions: expansion.substitutions.compactMap { item in
          isWithinScope(item.scope, scope) ? item.expression : nil
        },
        predicate:
          expansion.frames.first { frame in frameSubstitutions.has(frame) }
          ?? getActionPredicate(whole ?? expression)
      )
    ]
  }
  func getTheoremReference(
    _ reference: Expression,
    _ key: String
  ) -> TheoremReference? {
    let isLocal = isLocallyResolved(reference)
    let letDefinition = isLocal ? getLetDefinition(key, scope) : nil
    let range: SourceRange?
    if isLocal {
      range = letDefinition?.kind == .operatorDef ? letDefinition?.theoremRange : nil
    } else {
      range = environment.theorems.get(key)
    }
    guard let range else { return nil }
    let written = reference.writtenKey
    let original = getDefinition(key, environment)
    return TheoremReference(
      name: getReferenceName(reference, key, environment) ?? original?.name ?? getKeyName(key),
      range:
        written.flatMap { environment.theorems.get($0) }
        ?? (expansion.isSubstituted ? original?.location.range : nil)
        ?? range
    )
  }
  if expression.kind == .and {
    // TLC names a conjunct by its position in SANY's body, which keeps the declaration a substitute replaced.
    return try expression.operands.flatMap { operand in
      try expand(
        operand, scope, describeRange(getSubstitutedOccurrence(operand) ?? operand))
    }
  }
  if expression.kind == .label { return try expand(expression.body!, scope, expansion.name) }
  if expression.kind == .selection {
    return try expand(expression.expression!, scope, expansion.name)
  }
  if expression.kind == .letIn && environment.runtime.version != .v174 {
    let bound = try bindLetDefinitions(expression, scope, environment)
    let lets = environment.boundSubstitutions.lets
    let owner = lets.get(expression)
    let impure =
      owner != nil
      ? getReevaluatedDefinitions(expression.definitions, environment).impure
      : OrderedSet<ObjectIdentifier>()
    let definitions = expression.definitions.filter { definition in
      impure.has(ObjectIdentifier(definition))
    }
    let substitution = expression.copy()
    substitution.definitions = definitions
    if owner != nil && definitions.count > 0 { lets.set(substitution, owner!) }
    let substitutions =
      definitions.count > 0
      ? expansion.substitutions
        + [ExpandedSubstitutions(expression: substitution, scope: bound)]
      : expansion.substitutions
    return try expand(expression.body!, bound, expansion.name, nil, nil, substitutions)
  }
  if expression.kind == .identifier {
    let isSubstitute = getSubstitutedName(expression) != nil
    // TLC never takes a VARIABLE's substitute apart, and SANY keeps one at most state-level.
    if try isSubstitute
      && getLevelBound(expression, scope, environment) <= variableLevel
    {
      return getLeaf()
    }
    let binding =
      isLocallyResolved(expression) ? lookupScope(scope, expression.name!) : nil
    let theorem = getTheoremReference(expression, expression.name!)
    if let theorem { return getLeaf(theorem) }
    if case .thunk(let thunk)? = binding, !thunk.isReleased {
      if environment.definitionThunks.has(thunk)
        && getBodyLiteral(thunk.expression, environment) != nil
      {
        return getLeaf()
      }
      return try expand(
        thunk.expression,
        thunk.scope,
        environment.definitionThunks.has(thunk) && !isSubstitute
          ? (getReferenceName(expression, expression.name!, environment) ?? expression.name)
          : expansion.name
      )
    }
    let `operator`: Operator?
    if case .operator(let value)? = binding {
      `operator` = value
    } else {
      `operator` = nil
    }
    if case .closure(let closure)? = `operator`, closure.params.isEmpty {
      return try expand(
        closure.body, closure.scope, isSubstitute ? expansion.name : expression.name)
    }
    let definition =
      environment.constants.has(expression.name!)
      ? nil
      : getDefinition(expression.name!, environment)
    let isConfigSubstitute = environment.substitutions.has(expression.name!)
    if binding == nil, let definition = definition,
      definition.kind == .function
        || (definition.kind == .operatorDef && definition.params.isEmpty),
      try isConfigSubstitute || !hasLookupValue(definition, environment)
    {
      if expansion.expanding.contains(ObjectIdentifier(definition)) {
        throw createStackOverflowError()
      }
      if !isProperty && definition.kind == .operatorDef,
        (try getLevelBound(definition.body, nil, environment)) == variableLevel
      {
        return getLeaf(nil, nil, definition.body)
      }
      let writtenName = isConfigSubstitute ? getKeyName(expression.name!) : definition.name
      return try expand(
        getOpDefBody(definition),
        nil,
        getReferenceName(expression, expression.name!, environment) ?? writtenName,
        expansion.expanding.union([ObjectIdentifier(definition)]),
        definition,
        nil,
        definition.kind == .operatorDef ? writtenName : nil
      )
    }
  }
  // A parameterized INSTANCE passes its parameters to each theorem it copies, which SANY's body names with none.
  if expression.kind == .apply && expression.writtenKey != nil {
    let theorem = getTheoremReference(expression, expression.operatorName!)
    if let theorem { return getLeaf(theorem) }
  }
  let context = getLivenessConstantContext(environment, scope)
  if expression.kind == .apply && environment.runtime.version != .v174 {
    let `operator` = resolveApplyOperator(expression, context)
    let name = expression.operatorName ?? ""
    let definition =
      isLocallyResolved(expression) ? nil : getDefinition(name, environment)
    // SANY sets getInRecursive only on the definition a RECURSIVE declaration names, and an INSTANCE's copy is a new one, which a LET reaches through its instance's `!`.
    let isRecursive: Bool
    if let definition = definition {
      isRecursive =
        definition.isRecursive && !environment.substitutedDefinitions.has(definition)
    } else {
      isRecursive =
        isLocallyResolved(expression)
        && getLetDefinition(name, scope)?.isRecursive == true
        && !name.contains("!")
    }
    let isOwnArgumentFree: Bool
    if case .closure(let closure)? = `operator` {
      isOwnArgumentFree = closure.params.allSatisfy { param in
        environment.instanceParams.has(param.name)
      }
    } else {
      isOwnArgumentFree = false
    }
    // TLC's lookup finds an override on an instanced body through its SubstInNode, so processConfigProps keeps the call.
    let isOverridden: Bool
    if case .closure(let closure)? = `operator` {
      if untracedExpressions.has(closure.body) && closure.body.kind == .apply {
        let resolved = resolveApplyOperator(
          closure.body, getLivenessConstantContext(environment, closure.scope))
        if case .closure? = resolved {
          isOverridden = false
        } else {
          isOverridden = true
        }
      } else {
        isOverridden = false
      }
    } else {
      isOverridden = false
    }
    if case .closure(let closure)? = `operator`,
      closure.params.count == expression.args.count,
      !isRecursive,
      !isOverridden,
      !expansion.isSubstituted || isOwnArgumentFree
    {
      let isArgumentFree = expansion.isSubstituted && isOwnArgumentFree
      if isArgumentFree, let definition = definition,
        try hasLookupValue(definition, environment)
      {
        return getLeaf(nil, definition)
      }
      if getBodyLiteral(closure.body, environment) != nil { return getLeaf() }
      let bound = try bindUncachedArguments(closure, expression.args, context)
      if !isProperty && isArgumentFree,
        (try getLevelBound(closure.body, bound, environment)) == variableLevel
      {
        return getLeaf()
      }
      return try expand(
        closure.body,
        bound,
        getReferenceName(expression, name, environment)
          ?? (expansion.isSubstituted && definition != nil
            ? definition!.name
            : getKeyName(name)),
        expansion.expanding,
        definition
      )
    }
  }
  let isUnrolled =
    isProperty && environment.runtime.version != .v174 && expression.kind == .forall
  var unrolled = context
  unrolled.state = unrollState
  let sets: [BoundElements]? =
    isUnrolled ? try getUnrolledElements(expression.bounds, unrolled) : nil
  if isUnrolled, let sets {
    var expanded: [ExpandedExpression] = []
    _ = try forEachBoundElement(expression.bounds, sets, scope) { boundScope in
      expanded.append(
        contentsOf: try expand(
          expression.body!,
          boundScope,
          describeRange(getSubstitutedOccurrence(expression.body!) ?? expression.body!)
        )
      )
      return false
    }
    if expanded.isEmpty { throw createTautologyError() }
    return expanded
  }
  return getLeaf()
}
