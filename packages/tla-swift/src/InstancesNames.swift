/// tla-ts src/instances.ts, lines 332-690

func visitAll(
  _ children: [Expression], _ visit: (_ child: Expression, _ bound: [String]) throws -> Void
) rethrows {
  for index in 0..<children.count {
    try visit(children[index], [])
  }
}

func visitBoundSets(
  _ bounds: [Bound], _ visit: (_ child: Expression, _ bound: [String]) throws -> Void
) rethrows {
  for index in 0..<bounds.count {
    try visit(bounds[index].set, [])
  }
}

func forEachChild(
  _ expression: Expression, _ visit: (_ child: Expression, _ bound: [String]) throws -> Void
) rethrows {
  switch expression.kind {
  case .number, .decimal, .string, .identifier, .operatorReference, .exceptAt:
    return
  case .apply, .bracket:
    try visitAll(expression.args, visit)
  case .lambda:
    try visit(expression.body!, expression.params)
  case .enabledVariable:
    try visit(expression.substitution!, [])
  case .and, .or:
    try visitAll(expression.operands, visit)
  case .prime, .unchanged, .enabled, .always, .eventually, .selection:
    try visit(expression.expression!, [])
  case .ifThenElse:
    try visit(expression.condition!, [])
    try visit(expression.consequent!, [])
    try visit(expression.alternative!, [])
  case .caseOf:
    for index in 0..<expression.arms.count {
      try visit(expression.arms[index].condition, [])
      try visit(expression.arms[index].body, [])
    }
    if let other = expression.other { try visit(other, []) }
  case .letIn:
    let names = expression.definitions.map { $0.name }
    for definition in expression.definitions {
      if definition.kind == .function {
        for bound in definition.bounds {
          try visit(bound.set, names)
        }
        try visit(definition.body, names + getBoundNames(definition.bounds))
      } else {
        try visit(definition.body, names + definition.params.map { $0.name })
      }
    }
    try visit(expression.body!, names)
  case .forall, .exists, .functionConstruction:
    try visitBoundSets(expression.bounds, visit)
    try visit(expression.body!, getBoundNames(expression.bounds))
  case .unboundedQuantifier:
    try visit(expression.body!, expression.names!)
  case .choose:
    if let set = expression.set { try visit(set, []) }
    try visit(expression.body!, getPatternNames(expression.pattern!))
  case .setEnumeration, .tuple:
    try visitAll(expression.elements, visit)
  case .setFilter:
    try visit(expression.bound!.set, [])
    try visit(expression.predicate!, getPatternNames(expression.bound!.pattern))
  case .setMap:
    try visitBoundSets(expression.bounds, visit)
    try visit(expression.expression!, getBoundNames(expression.bounds))
  case .functionSet:
    try visit(expression.domain!, [])
    try visit(expression.range!, [])
  case .record, .recordSet:
    for index in 0..<expression.fields.count {
      try visit(expression.fields[index].value, [])
    }
  case .except:
    try visit(expression.function!, [])
    for index in 0..<expression.updates.count {
      let update = expression.updates[index]
      for step in 0..<update.path.count {
        let component = update.path[step]
        if component.kind == .index { try visitAll(component.args, visit) }
      }
      try visit(update.value, [])
    }
  case .functionApplication:
    try visit(expression.function!, [])
    try visitAll(expression.args, visit)
  case .fieldAccess:
    try visit(expression.record!, [])
  case .product:
    try visitAll(expression.factors, visit)
  case .boxAction, .angleAction:
    try visit(expression.action!, [])
    try visit(expression.`subscript`!, [])
  case .weakFairness, .strongFairness:
    try visit(expression.`subscript`!, [])
    try visit(expression.action!, [])
  case .label:
    try visit(expression.body!, [])
  case .subexpression:
    for selector in expression.selectors {
      try visitAll(selector.args, visit)
    }
  }
}

func getSubstitutionName(_ name: String) -> String {
  "\(name)\(substitutionSuffix)"
}

func getSubstitutedOccurrence(_ expression: Expression) -> Expression? {
  let isLocal = expression.kind == .identifier && isLocallyResolved(expression)
  let substitution = substitutedExpressions.get(expression)
  let isCandidate: Bool
  if let substitution {
    isCandidate = substitution.replacement !== expression
  } else {
    isCandidate = isLocal
  }
  let occurrence =
    isCandidate ? substitutionFrames.get(expression)?.first { !frameSubstitutions.has($0) } : nil
  return occurrence?.kind == .identifier ? occurrence : nil
}

func getSubstitutedName(_ expression: Expression) -> String? {
  let occurrence = getSubstitutedOccurrence(expression)
  if let occurrence { return occurrence.name }
  return expression.kind == .identifier && isLocallyResolved(expression)
    && expression.name!.hasSuffix(substitutionSuffix)
    ? String(expression.name!.dropLast(substitutionSuffix.count))
    : nil
}

func hasSubstitutedName(_ expression: Expression, _ names: OrderedMap<String, Int>) -> Bool {
  if expression.kind == .identifier && isLocallyResolved(expression)
    && expression.name!.hasSuffix(substitutionSuffix)
    && names.has(getKeyName(String(expression.name!.dropLast(substitutionSuffix.count))))
  {
    return true
  }
  if substitutionFrames.isEmpty { return false }
  guard let frames = substitutionFrames.get(expression) else { return false }
  for frame in frames {
    if frame.kind == .identifier && !frameSubstitutions.has(frame)
      && names.has(getKeyName(frame.name!))
    {
      return true
    }
  }
  return false
}

func isVariableAlias(_ expression: Expression) -> Bool {
  expression.kind == .identifier
    || (expression.kind == .tuple && expression.elements.allSatisfy { isVariableAlias($0) })
}

func isBoundOnce(_ replacement: Expression, _ instantiation: Instantiation) -> Bool {
  if replacement.kind != .identifier {
    return !isVariableAlias(replacement) && replacement.kind != .operatorReference
      && replacement.kind != .lambda && replacement.kind != .number && replacement.kind != .string
  }
  let definition = instantiation.getOuterDefinition(replacement.name!)
  if isLocallyResolved(replacement) {
    return definition != nil && definition!.isLetSubstitute != nil && definition!.params.count == 0
      && isBoundOnce(definition!.body, instantiation)
  }
  return instantiation.isSubstitutedConstant(replacement.name!)
    || (definition?.kind == .operatorDef && definition!.params.count == 0
      && !isVariableAlias(definition!.body))
}

func getFreeNames(_ expression: Expression, _ bound: Set<String> = []) -> [String] {
  let name = getReferencedName(expression)
  var names = name == nil || bound.contains(name!) ? [] : [name!]
  forEachChild(expression) { child, childBound in
    names.append(
      contentsOf: getFreeNames(child, childBound.isEmpty ? bound : bound.union(childBound)))
  }
  return names
}

func createRenamer(_ rewrite: Rewrite) -> (_ name: String) -> String {
  var renamed: [String: String] = [:]
  return { name in
    if !rewrite.substitutedNames.contains(name) { return name }
    let fresh = renamed[name] ?? rewrite.instantiation.createName(name)
    renamed[name] = fresh
    rewrite.instantiation.originalNames.set(fresh, name)
    return fresh
  }
}

func renamePattern(_ pattern: BoundPattern, _ rename: (_ name: String) -> String) -> BoundPattern {
  pattern.kind == .name
    ? BoundPattern(kind: .name, name: rename(pattern.name!))
    : BoundPattern(kind: .tuple, names: pattern.names.map(rename))
}

func renameBounds(_ bounds: [Bound], _ rename: (_ name: String) -> String) -> [Bound] {
  bounds.map { bound in Bound(pattern: renamePattern(bound.pattern, rename), set: bound.set) }
}

func renameParams(_ definition: Definition, _ rename: (_ name: String) -> String) -> Definition {
  if definition.kind == .function {
    let copy = definition.copy()
    copy.bounds = renameBounds(definition.bounds, rename)
    return copy
  } else {
    let copy = definition.copy()
    copy.body = definition.body
    copy.params = definition.params.map { param in
      OperatorParam(name: rename(param.name), arity: param.arity)
    }
    return copy
  }
}

func renameNames(
  _ expression: Expression, _ source: Expression, _ bound: [String: String], _ rewrite: Rewrite,
  _ rename: (_ name: String) -> String
) -> Expression {
  func getBoundName(_ name: String) -> String { bound[name] ?? name }
  switch expression.kind {
  case .identifier:
    let copy = expression.copy()
    copy.name = getBoundName(expression.name!)
    return copy
  case .apply, .operatorReference:
    let copy = expression.copy()
    copy.operatorName = getBoundName(expression.operatorName!)
    return copy
  case .label:
    let copy = expression.copy()
    copy.params = expression.params.map(getBoundName)
    return copy
  case .lambda:
    let copy = expression.copy()
    copy.params = expression.params.map(rename)
    return copy
  case .letIn:
    let copy = expression.copy()
    copy.definitions = expression.definitions.map { definition in
      let renamed = renameParams(definition, rename)
      renamed.name = rename(definition.name)
      return withSource(renamed, definition)
    }
    let lets = rewrite.instantiation.boundSubstitutions.lets
    if rewrite.binding != nil, let owner = lets.get(source) { lets.set(copy, owner) }
    return copy
  case .forall, .exists, .functionConstruction, .setMap:
    let copy = expression.copy()
    copy.bounds = renameBounds(expression.bounds, rename)
    return copy
  case .unboundedQuantifier:
    let copy = expression.copy()
    copy.names = expression.names!.map(rename)
    return copy
  case .choose:
    let copy = expression.copy()
    copy.pattern = renamePattern(expression.pattern!, rename)
    return copy
  case .setFilter:
    let copy = expression.copy()
    copy.bound = Bound(
      pattern: renamePattern(expression.bound!.pattern, rename),
      set: expression.bound!.set
    )
    return copy
  default:
    return expression
  }
}
