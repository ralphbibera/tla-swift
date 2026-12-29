/// tla-ts src/instances.ts, lines 61-330

func isSubstitutionDefinition(_ definition: Definition) -> Bool {
  substitutedExpressions.has(definition.body) && !substitutionFrames.has(definition.body)
}

func isCalledCopy(_ definition: Definition) -> Bool {
  definition.name.contains(keySeparator)
}

func getInstanceFrame(_ expression: Expression) -> Expression? {
  substitutionFrames.get(expression)?.first(where: { frameSubstitutions.has($0) })
}

// TLC's Action#pred for an instance's action is the SubstInNode, which SANY locates at the instance's definition.
func getActionPredicate(_ expression: Expression) -> Expression {
  getInstanceFrame(expression) ?? expression
}

func addFrames(_ expression: Expression, _ frames: [Expression]) -> Expression {
  let copy = expression.copy()
  if contextualApplications.has(expression) { contextualApplications.add(copy) }
  if untracedExpressions.has(expression) { untracedExpressions.add(copy) }
  let declaration = variableDeclarations.get(expression)
  if let declaration { variableDeclarations.set(copy, declaration) }
  substitutionFrames.set(copy, frames + (substitutionFrames.get(expression) ?? []))
  return copy
}

func withSubstitutionFrames(_ expression: Expression, _ frames: [Expression]) -> Expression {
  if frames.isEmpty { return expression }
  let copy = addFrames(expression, frames)
  copyResolution(expression, copy)
  return copy
}

func withBoundFrames(
  _ expression: Expression, _ frames: [Expression], _ boundSubstitutions: BoundSubstitutions
) -> Expression {
  let framed = withSubstitutionFrames(expression, frames)
  let owner = boundSubstitutions.lets.get(expression)
  if let owner { boundSubstitutions.lets.set(framed, owner) }
  return framed
}

// SANY selects into the instanced body, so a substitute's copy keeps the marks of the parameter it replaces, not its own.
func withReplacedFrames(_ replacement: Expression, _ expression: Expression) -> Expression {
  addFrames(replacement, (substitutionFrames.get(expression) ?? []) + [expression])
}

func mentionsName(_ expression: Expression, _ names: Set<String>) -> Bool {
  let name = getReferencedName(expression)
  return (name != nil && names.contains(name!))
    || getChildren(expression).contains { child in mentionsName(child, names) }
}

func renameLocals(
  _ expression: Expression, _ names: [String: String], _ bound: Set<String> = []
) -> Expression {
  if !mentionsName(expression, Set(names.keys)) { return expression }
  let mapped = mapChildren(expression) { child, childBound in
    renameLocals(child, names, childBound.isEmpty ? bound : bound.union(childBound))
  }
  if mapped.kind == .identifier && isLocallyResolved(mapped) && !bound.contains(mapped.name!) {
    let copy = mapped.copy()
    copy.name = names[mapped.name!] ?? mapped.name!
    return copy
  }
  if mapped.kind == .apply && isLocallyResolved(mapped) && !bound.contains(mapped.operatorName!) {
    let copy = mapped.copy()
    copy.operatorName = names[mapped.operatorName!] ?? mapped.operatorName!
    return copy
  }
  if mapped.kind == .operatorReference && !bound.contains(mapped.operatorName!) {
    let copy = mapped.copy()
    copy.operatorName = names[mapped.operatorName!] ?? mapped.operatorName!
    return copy
  }
  return mapped
}

func mapBounds(
  _ bounds: [Bound], _ map: (_ child: Expression) throws -> Expression
) rethrows -> [Bound] {
  var mapped: [Bound] = []
  for (index, bound) in bounds.enumerated() {
    mapped.append(
      Bound(
        pattern: bound.pattern,
        set: hasSameSetAsPrevious(bounds, index)
          ? mapped[index - 1].set : try map(bound.set)))
  }
  return mapped
}

func getSourceName(_ definition: Definition) -> String {
  definition.sourceName ?? definition.name
}

func withSource(_ definition: Definition, _ source: Definition) -> Definition {
  if getSourceName(source) != definition.name { definition.sourceName = getSourceName(source) }
  return definition
}

func mapDefinition(
  _ definition: Definition, _ map: (_ child: Expression, _ bound: [String]) throws -> Expression
) rethrows -> Definition {
  let mapped: Definition
  if definition.kind == .function {
    let copy = definition.copy()
    copy.bounds = try mapBounds(definition.bounds) { child in try map(child, []) }
    copy.body = try map(definition.body, getBoundNames(definition.bounds))
    mapped = copy
  } else {
    let copy = definition.copy()
    copy.body = try map(definition.body, definition.params.map { param in param.name })
    mapped = copy
  }
  let frames = substitutionFrames.get(definition.body)
  if let frames, mapped.body !== definition.body, !substitutionFrames.has(mapped.body) {
    substitutionFrames.set(mapped.body, frames)
  }
  return withSource(mapped, definition)
}

func mapChildren(
  _ expression: Expression, _ map: (_ child: Expression, _ bound: [String]) throws -> Expression
) rethrows -> Expression {
  switch expression.kind {
  case .number, .decimal, .string, .identifier, .operatorReference, .exceptAt:
    return expression
  case .apply:
    let copy = expression.copy()
    copy.args = try expression.args.map { try map($0, []) }
    return copy
  case .lambda:
    let copy = expression.copy()
    copy.body = try map(expression.body!, expression.params)
    return copy
  case .enabledVariable:
    let copy = expression.copy()
    copy.substitution = try map(expression.substitution!, [])
    return copy
  case .and, .or:
    let copy = expression.copy()
    copy.operands = try expression.operands.map { try map($0, []) }
    return copy
  case .prime, .unchanged, .enabled, .always, .eventually:
    let copy = expression.copy()
    copy.expression = try map(expression.expression!, [])
    return copy
  case .ifThenElse:
    let copy = expression.copy()
    copy.condition = try map(expression.condition!, [])
    copy.consequent = try map(expression.consequent!, [])
    copy.alternative = try map(expression.alternative!, [])
    return copy
  case .caseOf:
    let copy = expression.copy()
    copy.arms = try expression.arms.map {
      CaseArm(condition: try map($0.condition, []), body: try map($0.body, []), range: $0.range)
    }
    copy.other = expression.other != nil ? try map(expression.other!, []) : nil
    return copy
  case .letIn:
    let names = expression.definitions.map { definition in definition.name }
    let copy = expression.copy()
    copy.definitions = try expression.definitions.map { definition in
      try mapDefinition(definition) { child, bound in try map(child, names + bound) }
    }
    copy.body = try map(expression.body!, names)
    return copy
  case .forall, .exists, .functionConstruction:
    let copy = expression.copy()
    copy.bounds = try mapBounds(expression.bounds) { try map($0, []) }
    copy.body = try map(expression.body!, getBoundNames(expression.bounds))
    return copy
  case .unboundedQuantifier:
    let copy = expression.copy()
    copy.body = try map(expression.body!, expression.names!)
    return copy
  case .choose:
    let copy = expression.copy()
    copy.set = expression.set != nil ? try map(expression.set!, []) : nil
    copy.body = try map(expression.body!, getPatternNames(expression.pattern!))
    return copy
  case .setEnumeration, .tuple:
    let copy = expression.copy()
    copy.elements = try expression.elements.map { try map($0, []) }
    return copy
  case .setFilter:
    let copy = expression.copy()
    copy.bound = Bound(
      pattern: expression.bound!.pattern, set: try map(expression.bound!.set, []))
    copy.predicate = try map(
      expression.predicate!, getPatternNames(expression.bound!.pattern))
    return copy
  case .setMap:
    let copy = expression.copy()
    copy.bounds = try mapBounds(expression.bounds) { try map($0, []) }
    copy.expression = try map(expression.expression!, getBoundNames(expression.bounds))
    return copy
  case .functionSet:
    let copy = expression.copy()
    copy.domain = try map(expression.domain!, [])
    copy.range = try map(expression.range!, [])
    return copy
  case .record, .recordSet:
    let copy = expression.copy()
    copy.fields = try expression.fields.map { field in
      var changed = field
      changed.value = try map(field.value, [])
      return changed
    }
    return copy
  case .except:
    let copy = expression.copy()
    copy.function = try map(expression.function!, [])
    copy.updates = try expression.updates.map { update in
      var changed = update
      changed.path = try update.path.map { step in
        if step.kind == .index {
          var changedStep = step
          changedStep.args = try step.args.map { try map($0, []) }
          return changedStep
        }
        return step
      }
      changed.value = try map(update.value, [])
      return changed
    }
    return copy
  case .functionApplication:
    let copy = expression.copy()
    copy.function = try map(expression.function!, [])
    copy.args = try expression.args.map { try map($0, []) }
    return copy
  case .bracket:
    let copy = expression.copy()
    copy.args = try expression.args.map { try map($0, []) }
    return copy
  case .fieldAccess:
    let copy = expression.copy()
    copy.record = try map(expression.record!, [])
    return copy
  case .product:
    let copy = expression.copy()
    copy.factors = try expression.factors.map { try map($0, []) }
    return copy
  case .boxAction, .angleAction:
    let copy = expression.copy()
    copy.action = try map(expression.action!, [])
    copy.`subscript` = try map(expression.`subscript`!, [])
    return copy
  case .weakFairness, .strongFairness:
    let copy = expression.copy()
    copy.`subscript` = try map(expression.`subscript`!, [])
    copy.action = try map(expression.action!, [])
    return copy
  case .label:
    let copy = expression.copy()
    copy.body = try map(expression.body!, [])
    return copy
  case .selection:
    let copy = expression.copy()
    copy.expression = try map(expression.expression!, [])
    return copy
  case .subexpression:
    let copy = expression.copy()
    copy.selectors = try expression.selectors.map { selector in
      var changed = selector
      changed.args = try selector.args.map { try map($0, []) }
      return changed
    }
    return copy
  }
}
