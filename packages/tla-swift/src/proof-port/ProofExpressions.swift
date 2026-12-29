/// tla-ts src/typescript/spec/proof-expressions.ts
import Foundation

func proofExprGetPatternNames(_ pattern: BoundPattern) -> [String] {
  if pattern.kind == .name {
    return pattern.name.map { [$0] } ?? []
  }
  return pattern.names
}

func proofExprGetBoundNames(_ bounds: [Bound]) -> [String] {
  var names: [String] = []
  for bound in bounds {
    names.append(contentsOf: proofExprGetPatternNames(bound.pattern))
  }
  return names
}

func proofExprAddNames(_ bound: OrderedSet<String>, _ names: [String]) -> OrderedSet<String> {
  if names.isEmpty { return bound }
  let next = OrderedSet<String>(bound.items)
  for name in names { next.add(name) }
  return next
}

private func collectReferences(
  _ expression: Expression,
  _ bound: OrderedSet<String>,
  _ found: inout OrderedSet<String>
) {
  func visit(_ inner: Expression) {
    collectReferences(inner, bound, &found)
  }
  func visitBounds(_ bounds: [Bound]) {
    for item in bounds { visit(item.set) }
  }
  switch expression.kind {
  case .number, .decimal, .string, .exceptAt:
    return
  case .identifier:
    if let name = expression.name, !bound.has(name) { found.add(name) }
  case .apply:
    if let op = expression.operatorName, !bound.has(op) { found.add(op) }
    for argument in expression.args { visit(argument) }
  case .operatorReference:
    if let op = expression.operatorName, !bound.has(op) { found.add(op) }
  case .lambda:
    if let body = expression.body {
      collectReferences(body, proofExprAddNames(bound, expression.params), &found)
    }
  case .and, .or:
    for operand in expression.operands { visit(operand) }
  case .prime, .unchanged, .enabled, .always, .eventually, .selection:
    if let inner = expression.expression { visit(inner) }
  case .ifThenElse:
    if let condition = expression.condition { visit(condition) }
    if let consequent = expression.consequent { visit(consequent) }
    if let alternative = expression.alternative { visit(alternative) }
  case .caseOf:
    for arm in expression.arms {
      visit(arm.condition)
      visit(arm.body)
    }
    if let other = expression.other { visit(other) }
  case .letIn:
    let inner = proofExprAddNames(bound, expression.definitions.map(\.name))
    for definition in expression.definitions {
      proofExprCollectDefinitionReferences(definition, inner, &found)
    }
    if let body = expression.body { collectReferences(body, inner, &found) }
  case .forall, .exists:
    visitBounds(expression.bounds)
    if let body = expression.body {
      collectReferences(
        body, proofExprAddNames(bound, proofExprGetBoundNames(expression.bounds)), &found)
    }
  case .unboundedQuantifier:
    if let body = expression.body {
      collectReferences(body, proofExprAddNames(bound, expression.names ?? []), &found)
    }
  case .choose:
    if let set = expression.set { visit(set) }
    if let body = expression.body {
      let names = expression.pattern.map(proofExprGetPatternNames) ?? []
      collectReferences(body, proofExprAddNames(bound, names), &found)
    }
  case .setEnumeration, .tuple:
    for element in expression.elements { visit(element) }
  case .setFilter:
    if let filterBound = expression.bound {
      visit(filterBound.set)
      if let predicate = expression.predicate {
        collectReferences(
          predicate, proofExprAddNames(bound, proofExprGetPatternNames(filterBound.pattern)), &found
        )
      }
    }
  case .setMap:
    visitBounds(expression.bounds)
    if let inner = expression.expression {
      collectReferences(
        inner, proofExprAddNames(bound, proofExprGetBoundNames(expression.bounds)), &found)
    }
  case .functionConstruction:
    visitBounds(expression.bounds)
    if let body = expression.body {
      collectReferences(
        body, proofExprAddNames(bound, proofExprGetBoundNames(expression.bounds)), &found)
    }
  case .functionSet:
    if let domain = expression.domain { visit(domain) }
    if let range = expression.range { visit(range) }
  case .record, .recordSet:
    for field in expression.fields { visit(field.value) }
  case .except:
    if let function = expression.function { visit(function) }
    for update in expression.updates {
      for step in update.path where step.kind == .index {
        for argument in step.args { visit(argument) }
      }
      visit(update.value)
    }
  case .enabledVariable:
    if let substitution = expression.substitution { visit(substitution) }
  case .functionApplication:
    if let function = expression.function { visit(function) }
    for argument in expression.args { visit(argument) }
  case .bracket:
    for argument in expression.args { visit(argument) }
  case .fieldAccess:
    if let record = expression.record { visit(record) }
  case .product:
    for factor in expression.factors { visit(factor) }
  case .boxAction, .angleAction:
    if let action = expression.action { visit(action) }
    if let sub = expression.`subscript` { visit(sub) }
  case .weakFairness, .strongFairness:
    if let sub = expression.`subscript` { visit(sub) }
    if let action = expression.action { visit(action) }
  case .label:
    if let body = expression.body {
      collectReferences(body, proofExprAddNames(bound, expression.params), &found)
    }
  case .subexpression:
    for selector in expression.selectors {
      if selector.kind == .name, let name = selector.name { found.add(name) }
      if selector.kind == .name || selector.kind == .bound {
        for argument in selector.args { visit(argument) }
      }
    }
  }
}

func proofExprCollectDefinitionReferences(
  _ definition: Definition,
  _ bound: OrderedSet<String>,
  _ found: inout OrderedSet<String>
) {
  if definition.kind == .function {
    for item in definition.bounds { collectReferences(item.set, bound, &found) }
    collectReferences(
      definition.body, proofExprAddNames(bound, proofExprGetBoundNames(definition.bounds)), &found)
    return
  }
  collectReferences(
    definition.body, proofExprAddNames(bound, definition.params.map(\.name)), &found)
}

func proofExprCopyDefinition(
  _ definition: Definition, body: Expression, bounds: [Bound]? = nil, name: String? = nil
) -> Definition {
  let copy = Definition(
    kind: definition.kind,
    name: name ?? definition.name,
    body: body,
    isLocal: definition.isLocal,
    isRecursive: definition.isRecursive,
    location: definition.location)
  copy.sourceName = definition.sourceName
  copy.params = definition.params
  copy.bodyRange = definition.bodyRange
  copy.head = definition.head
  copy.theoremRange = definition.theoremRange
  copy.bounds = bounds ?? definition.bounds
  copy.isSelfReferential = definition.isSelfReferential
  copy.statement = definition.statement
  copy.isLetSubstitute = definition.isLetSubstitute
  copy.standardDefinition = definition.standardDefinition
  return copy
}

func proofExprMapBounds(
  _ bounds: [Bound], _ map: (Expression) throws -> Expression
) rethrows -> [Bound] {
  try bounds.map { Bound(pattern: $0.pattern, set: try map($0.set)) }
}

func proofExprMapChildren(
  _ expression: Expression,
  _ map: (Expression) throws -> Expression
) rethrows -> Expression {
  switch expression.kind {
  case .number, .decimal, .string, .exceptAt, .identifier, .operatorReference, .subexpression:
    return expression
  case .apply:
    let next = expression.copy()
    next.args = try expression.args.map(map)
    return next
  case .lambda, .unboundedQuantifier, .label:
    let next = expression.copy()
    if let body = expression.body { next.body = try map(body) }
    return next
  case .and, .or:
    let next = expression.copy()
    next.operands = try expression.operands.map(map)
    return next
  case .prime, .unchanged, .enabled, .always, .eventually, .selection:
    let next = expression.copy()
    if let inner = expression.expression { next.expression = try map(inner) }
    return next
  case .ifThenElse:
    let next = expression.copy()
    if let condition = expression.condition { next.condition = try map(condition) }
    if let consequent = expression.consequent { next.consequent = try map(consequent) }
    if let alternative = expression.alternative { next.alternative = try map(alternative) }
    return next
  case .caseOf:
    let next = expression.copy()
    next.arms = try expression.arms.map {
      CaseArm(condition: try map($0.condition), body: try map($0.body), range: $0.range)
    }
    if let other = expression.other { next.other = try map(other) }
    return next
  case .letIn:
    let next = expression.copy()
    next.definitions = try expression.definitions.map { definition in
      if definition.kind == .function {
        let bounds = try proofExprMapBounds(definition.bounds, map)
        return proofExprCopyDefinition(definition, body: try map(definition.body), bounds: bounds)
      }
      return proofExprCopyDefinition(definition, body: try map(definition.body))
    }
    if let body = expression.body { next.body = try map(body) }
    return next
  case .forall, .exists:
    let next = expression.copy()
    next.bounds = try proofExprMapBounds(expression.bounds, map)
    if let body = expression.body { next.body = try map(body) }
    return next
  case .choose:
    let next = expression.copy()
    if let set = expression.set { next.set = try map(set) }
    if let body = expression.body { next.body = try map(body) }
    return next
  case .setEnumeration, .tuple:
    let next = expression.copy()
    next.elements = try expression.elements.map(map)
    return next
  case .setFilter:
    let next = expression.copy()
    if let filterBound = expression.bound {
      next.bound = Bound(pattern: filterBound.pattern, set: try map(filterBound.set))
    }
    if let predicate = expression.predicate { next.predicate = try map(predicate) }
    return next
  case .setMap:
    let next = expression.copy()
    next.bounds = try proofExprMapBounds(expression.bounds, map)
    if let inner = expression.expression { next.expression = try map(inner) }
    return next
  case .functionConstruction:
    let next = expression.copy()
    next.bounds = try proofExprMapBounds(expression.bounds, map)
    if let body = expression.body { next.body = try map(body) }
    return next
  case .functionSet:
    let next = expression.copy()
    if let domain = expression.domain { next.domain = try map(domain) }
    if let range = expression.range { next.range = try map(range) }
    return next
  case .record, .recordSet:
    let next = expression.copy()
    next.fields = try expression.fields.map {
      RecordField(name: $0.name, value: try map($0.value), location: $0.location)
    }
    return next
  case .except:
    let next = expression.copy()
    if let function = expression.function { next.function = try map(function) }
    next.updates = try expression.updates.map { update in
      let path = try update.path.map { step -> ExceptPathStep in
        if step.kind == .index {
          var updated = step
          updated.args = try step.args.map(map)
          return updated
        }
        return step
      }
      return ExceptUpdate(path: path, value: try map(update.value), range: update.range)
    }
    return next
  case .enabledVariable:
    let next = expression.copy()
    if let substitution = expression.substitution { next.substitution = try map(substitution) }
    return next
  case .functionApplication:
    let next = expression.copy()
    if let function = expression.function { next.function = try map(function) }
    next.args = try expression.args.map(map)
    return next
  case .bracket:
    let next = expression.copy()
    next.args = try expression.args.map(map)
    return next
  case .fieldAccess:
    let next = expression.copy()
    if let record = expression.record { next.record = try map(record) }
    return next
  case .product:
    let next = expression.copy()
    next.factors = try expression.factors.map(map)
    return next
  case .boxAction, .angleAction:
    let next = expression.copy()
    if let action = expression.action { next.action = try map(action) }
    if let sub = expression.`subscript` { next.`subscript` = try map(sub) }
    return next
  case .weakFairness, .strongFairness:
    let next = expression.copy()
    if let sub = expression.`subscript` { next.`subscript` = try map(sub) }
    if let action = expression.action { next.action = try map(action) }
    return next
  }
}

func proofExprMapExpression(
  _ expression: Expression,
  _ rewrite: (Expression) throws -> Expression
) rethrows -> Expression {
  let mapped = try proofExprMapChildren(expression) { inner in
    try proofExprMapExpression(inner, rewrite)
  }
  return try rewrite(mapped)
}

func proofExprApplyOperators(
  _ expression: Expression,
  _ operators: OrderedMap<String, Expression>
) throws -> Expression {
  try proofExprMapExpression(expression) { inner in
    if inner.kind == .identifier, let name = inner.name, let replacement = operators.get(name) {
      return replacement
    }
    guard inner.kind == .apply, let opName = inner.operatorName, let op = operators.get(opName)
    else { return inner }
    if op.kind == .lambda, let body = op.body {
      let innerMap = OrderedMap<String, Expression>()
      for (index, paramName) in op.params.enumerated() where index < inner.args.count {
        innerMap.set(paramName, inner.args[index])
      }
      return try proofExprApplyOperators(body, innerMap)
    }
    if op.kind == .operatorReference, let target = op.operatorName {
      let copy = inner.copy()
      copy.operatorName = target
      return copy
    }
    if op.kind == .identifier, let target = op.name {
      let copy = inner.copy()
      copy.operatorName = target
      return copy
    }
    return inner
  }
}

func proofExprMapScoped(
  _ expression: Expression,
  _ map: (Expression, [String], Bool) throws -> Expression
) rethrows -> Expression {
  func visit(_ inner: Expression) throws -> Expression {
    try map(inner, [], false)
  }
  func bind(_ names: [String], _ inner: Expression) throws -> Expression {
    try map(inner, names, false)
  }
  switch expression.kind {
  case .lambda:
    let next = expression.copy()
    if let body = expression.body { next.body = try bind(expression.params, body) }
    return next
  case .letIn:
    let names = expression.definitions.map(\.name)
    let next = expression.copy()
    var definitions: [Definition] = []
    definitions.reserveCapacity(expression.definitions.count)
    for (index, definition) in expression.definitions.enumerated() {
      let earlier = Array(names[..<index])
      if definition.kind == .function {
        let bounds = try proofExprMapBounds(definition.bounds) { try bind(earlier, $0) }
        let bodyNames = earlier + [definition.name] + proofExprGetBoundNames(definition.bounds)
        definitions.append(
          proofExprCopyDefinition(
            definition, body: try bind(bodyNames, definition.body), bounds: bounds))
      } else {
        let bodyNames = earlier + definition.params.map(\.name)
        definitions.append(
          proofExprCopyDefinition(definition, body: try bind(bodyNames, definition.body)))
      }
    }
    next.definitions = definitions
    if let body = expression.body { next.body = try bind(names, body) }
    return next
  case .forall, .exists:
    let next = expression.copy()
    next.bounds = try proofExprMapBounds(expression.bounds, visit)
    if let body = expression.body {
      next.body = try bind(proofExprGetBoundNames(expression.bounds), body)
    }
    return next
  case .unboundedQuantifier:
    let next = expression.copy()
    if let body = expression.body { next.body = try bind(expression.names ?? [], body) }
    return next
  case .choose:
    let next = expression.copy()
    if let set = expression.set { next.set = try visit(set) }
    if let body = expression.body {
      let boundNames = expression.pattern.map(proofExprGetPatternNames) ?? []
      next.body = try bind(boundNames, body)
    }
    return next
  case .setFilter:
    let next = expression.copy()
    if let filterBound = expression.bound {
      next.bound = Bound(pattern: filterBound.pattern, set: try visit(filterBound.set))
      if let predicate = expression.predicate {
        next.predicate = try bind(proofExprGetPatternNames(filterBound.pattern), predicate)
      }
    }
    return next
  case .setMap:
    let next = expression.copy()
    next.bounds = try proofExprMapBounds(expression.bounds, visit)
    if let inner = expression.expression {
      next.expression = try bind(proofExprGetBoundNames(expression.bounds), inner)
    }
    return next
  case .functionConstruction:
    let next = expression.copy()
    next.bounds = try proofExprMapBounds(expression.bounds, visit)
    if let body = expression.body {
      next.body = try bind(proofExprGetBoundNames(expression.bounds), body)
    }
    return next
  case .except:
    let next = expression.copy()
    if let function = expression.function { next.function = try visit(function) }
    next.updates = try expression.updates.map { update in
      let path = try update.path.map { step -> ExceptPathStep in
        if step.kind == .index {
          var updated = step
          updated.args = try step.args.map(visit)
          return updated
        }
        return step
      }
      return ExceptUpdate(path: path, value: try map(update.value, [], true), range: update.range)
    }
    return next
  default:
    return try proofExprMapChildren(expression, visit)
  }
}

func proofExprRenameBound(_ expression: Expression, _ suffix: String) throws -> Expression {
  let renamed = OrderedMap<String, Expression>()
  func collect(_ inner: Expression) throws -> Expression {
    try proofExprMapScoped(inner) { child, names, _ in
      for name in names {
        let ident = Expression(kind: .identifier, location: child.location)
        ident.name = "\(name)\(suffix)"
        renamed.set(name, ident)
      }
      return try collect(child)
    }
  }
  _ = try collect(expression)
  func getName(_ name: String) -> String {
    renamed.has(name) ? "\(name)\(suffix)" : name
  }
  func renamePattern(_ pattern: BoundPattern) -> BoundPattern {
    if pattern.kind == .name {
      return BoundPattern(
        kind: .name,
        name: pattern.name.map(getName),
        names: pattern.names,
        ranges: pattern.ranges)
    }
    return BoundPattern(
      kind: .tuple,
      name: pattern.name,
      names: pattern.names.map(getName),
      ranges: pattern.ranges)
  }
  func renameBounds(_ bounds: [Bound]) -> [Bound] {
    bounds.map { Bound(pattern: renamePattern($0.pattern), set: $0.set) }
  }
  let applied = try proofExprApplyOperators(expression, renamed)
  return proofExprMapExpression(applied) { inner in
    switch inner.kind {
    case .forall, .exists, .setMap, .functionConstruction:
      let next = inner.copy()
      next.bounds = renameBounds(inner.bounds)
      return next
    case .setFilter:
      let next = inner.copy()
      if let filterBound = inner.bound {
        next.bound = Bound(pattern: renamePattern(filterBound.pattern), set: filterBound.set)
      }
      return next
    case .choose:
      let next = inner.copy()
      if let pattern = inner.pattern { next.pattern = renamePattern(pattern) }
      return next
    case .unboundedQuantifier:
      let next = inner.copy()
      next.names = inner.names?.map(getName)
      return next
    case .lambda:
      let next = inner.copy()
      next.params = inner.params.map(getName)
      return next
    case .letIn:
      let next = inner.copy()
      next.definitions = inner.definitions.map {
        proofExprCopyDefinition($0, body: $0.body, name: getName($0.name))
      }
      return next
    default:
      return inner
    }
  }
}

func proofExprGetExpressionReferences(_ expression: Expression) -> OrderedSet<String> {
  var found = OrderedSet<String>()
  collectReferences(expression, OrderedSet<String>(), &found)
  return found
}

func proofExprGetFieldNames(_ expression: Expression) throws -> OrderedSet<String> {
  let found = OrderedSet<String>()
  _ = proofExprMapExpression(expression) { inner in
    if inner.kind == .fieldAccess, let field = inner.field { found.add(field) }
    if inner.kind == .except {
      for update in inner.updates {
        for step in update.path where step.kind == .field {
          if let name = step.name { found.add(name) }
        }
      }
    }
    return inner
  }
  return found
}

func proofExprIsComparingExcept(_ expression: Expression) throws -> Bool {
  var isFound = false
  _ = proofExprMapExpression(expression) { inner in
    if inner.kind == .apply && (inner.operatorName == "=" || inner.operatorName == "#")
      && inner.args.contains(where: { $0.kind == .except })
    {
      isFound = true
    }
    return inner
  }
  return isFound
}
