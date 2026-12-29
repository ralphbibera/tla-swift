/// tla-ts src/typescript/spec/proof-recursion.ts
import Foundation

struct CycleMember {
  let definition: Definition
  let domain: String?
}

struct RecursionAxioms {
  let body: String
  let unfold: String
  let premise: String?
  let enter: String?
  let condition: Expression?
  let units: [String]
}

private struct RecursionScope {
  let bound: OrderedSet<String>
  let local: OrderedMap<String, String?>
}

private struct RecursionContext {
  let cycle: OrderedMap<String, CycleMember>
  let getName: (String) -> String
}

private func makeZeroLocation() -> Point {
  Point(line: 0, column: 0)
}

private func makeIdentifier(_ name: String) -> Expression {
  let expression = Expression(kind: .identifier, location: makeZeroLocation())
  expression.name = name
  return expression
}

private func makeTrueExpression() -> Expression {
  makeIdentifier("TRUE")
}

private func makeFalseExpression() -> Expression {
  makeIdentifier("FALSE")
}

private func makeApply(_ operatorName: String, _ args: [Expression]) -> Expression {
  if args.isEmpty {
    return makeIdentifier(operatorName)
  }
  let expression = Expression(kind: .apply, location: makeZeroLocation())
  expression.operatorName = operatorName
  expression.args = args
  return expression
}

private func getIdentifiers(_ names: [String]) -> [Expression] {
  names.map(makeIdentifier)
}

private func isConstant(_ expression: Expression, _ name: String) -> Bool {
  expression.kind == .identifier && expression.name == name
}

private func conjoin(_ conditions: [Expression]) -> Expression {
  var operands: [Expression] = []
  for condition in conditions {
    if isConstant(condition, "TRUE") { continue }
    if condition.kind == .and {
      operands.append(contentsOf: condition.operands)
    } else {
      operands.append(condition)
    }
  }
  if operands.contains(where: { isConstant($0, "FALSE") }) {
    return makeFalseExpression()
  }
  if operands.isEmpty { return makeTrueExpression() }
  if operands.count == 1 { return operands[0] }
  let expression = Expression(kind: .and, location: makeZeroLocation())
  expression.operands = operands
  return expression
}

private func implies(_ condition: Expression, _ consequent: Expression) -> Expression {
  isConstant(consequent, "TRUE") ? makeTrueExpression() : makeApply("=>", [condition, consequent])
}

private func quantify(_ bounds: [Bound], _ condition: Expression) -> Expression {
  if isConstant(condition, "TRUE") { return makeTrueExpression() }
  let expression = Expression(kind: .forall, location: makeZeroLocation())
  expression.bounds = bounds
  expression.body = condition
  return expression
}

private func recursionPatternNames(_ pattern: BoundPattern) -> [String] {
  if pattern.kind == .name {
    return pattern.name.map { [$0] } ?? []
  }
  return pattern.names
}

private func recursionBoundNames(_ bounds: [Bound]) -> [String] {
  bounds.flatMap { recursionPatternNames($0.pattern) }
}

private func recursionAddNames(_ bound: OrderedSet<String>, _ names: [String]) -> OrderedSet<String>
{
  if names.isEmpty { return bound }
  let copy = OrderedSet(bound.items)
  for name in names { copy.add(name) }
  return copy
}

private func recursionCollectReferences(
  _ expression: Expression, _ bound: OrderedSet<String>, _ found: OrderedSet<String>
) {
  func visit(_ inner: Expression) {
    recursionCollectReferences(inner, bound, found)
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
    if let operatorName = expression.operatorName, !bound.has(operatorName) {
      found.add(operatorName)
    }
    for argument in expression.args { visit(argument) }
  case .operatorReference:
    if let operatorName = expression.operatorName, !bound.has(operatorName) {
      found.add(operatorName)
    }
  case .lambda:
    if let body = expression.body {
      recursionCollectReferences(body, recursionAddNames(bound, expression.params), found)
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
    let inner = recursionAddNames(bound, expression.definitions.map(\.name))
    for definition in expression.definitions {
      recursionCollectDefinitionReferences(definition, inner, found)
    }
    if let body = expression.body {
      recursionCollectReferences(body, inner, found)
    }
  case .forall, .exists:
    visitBounds(expression.bounds)
    if let body = expression.body {
      recursionCollectReferences(
        body, recursionAddNames(bound, recursionBoundNames(expression.bounds)), found)
    }
  case .unboundedQuantifier:
    if let body = expression.body {
      recursionCollectReferences(body, recursionAddNames(bound, expression.names ?? []), found)
    }
  case .choose:
    if let set = expression.set { visit(set) }
    if let body = expression.body {
      let names = expression.pattern.map(recursionPatternNames) ?? []
      recursionCollectReferences(body, recursionAddNames(bound, names), found)
    }
  case .setEnumeration, .tuple:
    for element in expression.elements { visit(element) }
  case .setFilter:
    if let boundItem = expression.bound {
      visit(boundItem.set)
      if let predicate = expression.predicate {
        recursionCollectReferences(
          predicate, recursionAddNames(bound, recursionPatternNames(boundItem.pattern)), found)
      }
    }
  case .setMap:
    visitBounds(expression.bounds)
    if let inner = expression.expression {
      recursionCollectReferences(
        inner, recursionAddNames(bound, recursionBoundNames(expression.bounds)), found)
    }
  case .functionConstruction:
    visitBounds(expression.bounds)
    if let body = expression.body {
      recursionCollectReferences(
        body, recursionAddNames(bound, recursionBoundNames(expression.bounds)), found)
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
      recursionCollectReferences(body, recursionAddNames(bound, expression.params), found)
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

private func recursionCollectDefinitionReferences(
  _ definition: Definition, _ bound: OrderedSet<String>, _ found: OrderedSet<String>
) {
  if definition.kind == .function {
    for item in definition.bounds { recursionCollectReferences(item.set, bound, found) }
    recursionCollectReferences(
      definition.body, recursionAddNames(bound, recursionBoundNames(definition.bounds)), found)
    return
  }
  recursionCollectReferences(
    definition.body, recursionAddNames(bound, definition.params.map(\.name)), found)
}

private func recursionGetExpressionReferences(_ expression: Expression) -> OrderedSet<String> {
  let found = OrderedSet<String>()
  recursionCollectReferences(expression, OrderedSet<String>(), found)
  return found
}

private func recursionMapBounds(_ bounds: [Bound], _ transform: (Expression) -> Expression)
  -> [Bound]
{
  bounds.map { Bound(pattern: $0.pattern, set: transform($0.set)) }
}

private func recursionMapChildren(
  _ expression: Expression, _ transform: (Expression) -> Expression
) -> Expression {
  switch expression.kind {
  case .number, .decimal, .string, .exceptAt, .identifier, .operatorReference, .subexpression:
    return expression
  case .apply:
    let copy = expression.copy()
    copy.args = expression.args.map(transform)
    return copy
  case .lambda:
    let copy = expression.copy()
    copy.body = expression.body.map(transform)
    return copy
  case .and, .or:
    let copy = expression.copy()
    copy.operands = expression.operands.map(transform)
    return copy
  case .prime, .unchanged, .enabled, .always, .eventually, .selection:
    let copy = expression.copy()
    copy.expression = expression.expression.map(transform)
    return copy
  case .ifThenElse:
    let copy = expression.copy()
    copy.condition = expression.condition.map(transform)
    copy.consequent = expression.consequent.map(transform)
    copy.alternative = expression.alternative.map(transform)
    return copy
  case .caseOf:
    let copy = expression.copy()
    copy.arms = expression.arms.map {
      CaseArm(condition: transform($0.condition), body: transform($0.body), range: $0.range)
    }
    copy.other = expression.other.map(transform)
    return copy
  case .letIn:
    let copy = expression.copy()
    copy.definitions = expression.definitions.map { definition in
      let mapped = Definition(
        kind: definition.kind,
        name: definition.name,
        body: transform(definition.body),
        isLocal: definition.isLocal,
        isRecursive: definition.isRecursive,
        location: definition.location)
      mapped.sourceName = definition.sourceName
      mapped.params = definition.params
      mapped.bodyRange = definition.bodyRange
      mapped.head = definition.head
      mapped.theoremRange = definition.theoremRange
      mapped.bounds =
        definition.kind == .function
        ? recursionMapBounds(definition.bounds, transform) : definition.bounds
      mapped.isSelfReferential = definition.isSelfReferential
      mapped.statement = definition.statement
      mapped.isLetSubstitute = definition.isLetSubstitute
      mapped.standardDefinition = definition.standardDefinition
      return mapped
    }
    copy.body = expression.body.map(transform)
    return copy
  case .forall, .exists:
    let copy = expression.copy()
    copy.bounds = recursionMapBounds(expression.bounds, transform)
    copy.body = expression.body.map(transform)
    return copy
  case .unboundedQuantifier, .label:
    let copy = expression.copy()
    copy.body = expression.body.map(transform)
    return copy
  case .choose:
    let copy = expression.copy()
    copy.set = expression.set.map(transform)
    copy.body = expression.body.map(transform)
    return copy
  case .setEnumeration, .tuple:
    let copy = expression.copy()
    copy.elements = expression.elements.map(transform)
    return copy
  case .setFilter:
    let copy = expression.copy()
    if let boundItem = expression.bound {
      copy.bound = Bound(pattern: boundItem.pattern, set: transform(boundItem.set))
    }
    copy.predicate = expression.predicate.map(transform)
    return copy
  case .setMap:
    let copy = expression.copy()
    copy.bounds = recursionMapBounds(expression.bounds, transform)
    copy.expression = expression.expression.map(transform)
    return copy
  case .functionConstruction:
    let copy = expression.copy()
    copy.bounds = recursionMapBounds(expression.bounds, transform)
    copy.body = expression.body.map(transform)
    return copy
  case .functionSet:
    let copy = expression.copy()
    copy.domain = expression.domain.map(transform)
    copy.range = expression.range.map(transform)
    return copy
  case .record, .recordSet:
    let copy = expression.copy()
    copy.fields = expression.fields.map {
      RecordField(name: $0.name, value: transform($0.value), location: $0.location)
    }
    return copy
  case .except:
    let copy = expression.copy()
    copy.function = expression.function.map(transform)
    copy.updates = expression.updates.map { update in
      ExceptUpdate(
        path: update.path.map { step in
          step.kind == .index
            ? ExceptPathStep(
              kind: step.kind, name: step.name, args: step.args.map(transform),
              tupleRange: step.tupleRange)
            : step
        },
        value: transform(update.value),
        range: update.range)
    }
    return copy
  case .enabledVariable:
    let copy = expression.copy()
    copy.substitution = expression.substitution.map(transform)
    return copy
  case .functionApplication:
    let copy = expression.copy()
    copy.function = expression.function.map(transform)
    copy.args = expression.args.map(transform)
    return copy
  case .bracket:
    let copy = expression.copy()
    copy.args = expression.args.map(transform)
    return copy
  case .fieldAccess:
    let copy = expression.copy()
    copy.record = expression.record.map(transform)
    return copy
  case .product:
    let copy = expression.copy()
    copy.factors = expression.factors.map(transform)
    return copy
  case .boxAction, .angleAction:
    let copy = expression.copy()
    copy.action = expression.action.map(transform)
    copy.`subscript` = expression.`subscript`.map(transform)
    return copy
  case .weakFairness, .strongFairness:
    let copy = expression.copy()
    copy.`subscript` = expression.`subscript`.map(transform)
    copy.action = expression.action.map(transform)
    return copy
  }
}

private func recursionMapExpression(
  _ expression: Expression, _ rewrite: (Expression) -> Expression
) -> Expression {
  rewrite(recursionMapChildren(expression) { inner in recursionMapExpression(inner, rewrite) })
}

private func hasAt(_ expression: Expression) -> Bool {
  var isFound = false
  _ = recursionMapExpression(expression) { inner in
    if inner.kind == .exceptAt { isFound = true }
    return inner
  }
  return isFound
}

private func getUpdateDefinedness(_ value: Expression, _ condition: Expression) -> Expression {
  !isConstant(condition, "TRUE") && hasAt(value) ? makeFalseExpression() : condition
}

private func isCalling(
  _ names: OrderedSet<String>, _ scope: RecursionScope, _ context: RecursionContext
) -> Bool {
  names.items.contains { name in
    scope.local.has(name) || (context.cycle.has(name) && !scope.bound.has(name))
  }
}

private func isDefinitionCalling(
  _ definition: Definition, _ scope: RecursionScope, _ context: RecursionContext
) -> Bool {
  let found = OrderedSet<String>()
  recursionCollectDefinitionReferences(definition, OrderedSet<String>(), found)
  return isCalling(found, scope, context)
}

private func getCallDefinedness(
  _ operatorName: String,
  _ args: [Expression],
  _ scope: RecursionScope,
  _ context: RecursionContext
) -> Expression {
  let conditions = args.map { getDefinedness($0, scope, context) }
  if scope.local.has(operatorName) {
    if let entry = scope.local.get(operatorName), let defined = entry {
      return args.isEmpty
        ? makeFalseExpression()
        : conjoin(conditions + [makeApply(defined, args)])
    }
    return args.isEmpty ? makeTrueExpression() : makeFalseExpression()
  }
  let member = scope.bound.has(operatorName) ? nil : context.cycle.get(operatorName)
  guard let member else { return conjoin(conditions) }
  guard let domain = member.domain, member.definition.params.count == args.count else {
    return makeFalseExpression()
  }
  return conjoin(conditions + [makeApply(domain, args)])
}

private func getLetDefinedness(
  _ expression: Expression,
  _ scope: RecursionScope,
  _ context: RecursionContext
) -> Expression {
  if !(expression.instances ?? []).isEmpty || !(expression.recursive ?? []).isEmpty {
    return makeFalseExpression()
  }
  let local = scope.local.copy()
  var stated: [Definition] = []
  var conditions: [Expression] = []
  for definition in expression.definitions {
    let inner = RecursionScope(bound: scope.bound, local: local.copy())
    if !isDefinitionCalling(definition, inner, context) { continue }
    if definition.kind == .function || definition.isRecursive {
      return makeFalseExpression()
    }
    if definition.params.isEmpty {
      conditions.append(getDefinedness(definition.body, inner, context))
      local.set(definition.name, nil)
      continue
    }
    if definition.params.contains(where: { $0.arity > 0 }) {
      return makeFalseExpression()
    }
    let name = context.getName("JsDefined_\(definition.name)")
    let params = definition.params.map(\.name)
    let definedOp = Definition(
      kind: .operatorDef,
      name: name,
      body: getDefinedness(
        definition.body,
        RecursionScope(bound: recursionAddNames(scope.bound, params), local: inner.local),
        context),
      isLocal: false,
      isRecursive: false,
      location: makeZeroLocation())
    definedOp.params = definition.params
    stated.append(definedOp)
    local.set(definition.name, name)
  }
  if let body = expression.body {
    conditions.append(
      getDefinedness(body, RecursionScope(bound: scope.bound, local: local), context))
  }
  let condition = conjoin(conditions)
  if isConstant(condition, "TRUE") || isConstant(condition, "FALSE") {
    return condition
  }
  let result = Expression(kind: .letIn, location: makeZeroLocation())
  result.definitions = expression.definitions + stated
  result.body = condition
  return result
}

private func getBoundDefinedness(
  _ bounds: [Bound],
  _ body: Expression,
  _ scope: RecursionScope,
  _ context: RecursionContext
) -> Expression {
  let boundConditions = bounds.map { getDefinedness($0.set, scope, context) }
  let bodyCondition = quantify(
    bounds,
    getDefinedness(
      body,
      RecursionScope(
        bound: recursionAddNames(scope.bound, recursionBoundNames(bounds)),
        local: scope.local),
      context))
  return conjoin(boundConditions + [bodyCondition])
}

private func getDefinedness(
  _ expression: Expression,
  _ scope: RecursionScope,
  _ context: RecursionContext
) -> Expression {
  if !isCalling(recursionGetExpressionReferences(expression), scope, context) {
    return makeTrueExpression()
  }
  func visit(_ inner: Expression) -> Expression {
    getDefinedness(inner, scope, context)
  }
  switch expression.kind {
  case .identifier:
    return getCallDefinedness(expression.name ?? "", [], scope, context)
  case .apply:
    return getCallDefinedness(expression.operatorName ?? "", expression.args, scope, context)
  case .and, .or:
    return conjoin(expression.operands.map(visit))
  case .ifThenElse:
    guard let condition = expression.condition,
      let consequent = expression.consequent,
      let alternative = expression.alternative
    else { return makeFalseExpression() }
    return conjoin([
      visit(condition),
      implies(condition, visit(consequent)),
      implies(makeApply("~", [condition]), visit(alternative)),
    ])
  case .caseOf:
    let conditions = expression.arms.map(\.condition)
    var parts: [Expression] = []
    for arm in expression.arms {
      parts.append(visit(arm.condition))
      parts.append(implies(arm.condition, visit(arm.body)))
    }
    if let other = expression.other {
      let guardCondition: Expression
      if conditions.count == 1 {
        guardCondition = conditions[0]
      } else {
        let orExpression = Expression(kind: .or, location: makeZeroLocation())
        orExpression.operands = conditions
        guardCondition = orExpression
      }
      parts.append(implies(makeApply("~", [guardCondition]), visit(other)))
    } else {
      parts.append(makeTrueExpression())
    }
    return conjoin(parts)
  case .letIn:
    return getLetDefinedness(expression, scope, context)
  case .forall, .exists:
    guard let body = expression.body else { return makeFalseExpression() }
    return getBoundDefinedness(expression.bounds, body, scope, context)
  case .choose:
    guard let set = expression.set, let pattern = expression.pattern, let body = expression.body
    else { return makeFalseExpression() }
    return getBoundDefinedness([Bound(pattern: pattern, set: set)], body, scope, context)
  case .setFilter:
    guard let boundItem = expression.bound, let predicate = expression.predicate else {
      return makeFalseExpression()
    }
    return getBoundDefinedness([boundItem], predicate, scope, context)
  case .setMap:
    guard let inner = expression.expression else { return makeFalseExpression() }
    return getBoundDefinedness(expression.bounds, inner, scope, context)
  case .functionConstruction:
    guard let body = expression.body else { return makeFalseExpression() }
    return getBoundDefinedness(expression.bounds, body, scope, context)
  case .setEnumeration, .tuple:
    return conjoin(expression.elements.map(visit))
  case .functionSet:
    guard let domain = expression.domain, let range = expression.range else {
      return makeFalseExpression()
    }
    return conjoin([visit(domain), visit(range)])
  case .record, .recordSet:
    return conjoin(expression.fields.map { visit($0.value) })
  case .except:
    guard let function = expression.function else { return makeFalseExpression() }
    var parts: [Expression] = [visit(function)]
    for update in expression.updates {
      for step in update.path where step.kind == .index {
        for argument in step.args { parts.append(visit(argument)) }
      }
      parts.append(getUpdateDefinedness(update.value, visit(update.value)))
    }
    return conjoin(parts)
  case .functionApplication:
    guard let function = expression.function else { return makeFalseExpression() }
    return conjoin([visit(function)] + expression.args.map(visit))
  case .fieldAccess:
    guard let record = expression.record else { return makeFalseExpression() }
    return visit(record)
  case .product:
    return conjoin(expression.factors.map(visit))
  case .label:
    guard let body = expression.body else { return makeFalseExpression() }
    return getDefinedness(
      body,
      RecursionScope(
        bound: recursionAddNames(scope.bound, expression.params),
        local: scope.local),
      context)
  default:
    return makeFalseExpression()
  }
}

private func quoteJson(_ value: String) -> String {
  var out = "\""
  for scalar in value.unicodeScalars {
    switch scalar.value {
    case 0x22: out += "\\\""
    case 0x5c: out += "\\\\"
    case 0x08: out += "\\b"
    case 0x0c: out += "\\f"
    case 0x0a: out += "\\n"
    case 0x0d: out += "\\r"
    case 0x09: out += "\\t"
    case 0x00..<0x20:
      let hex = String(scalar.value, radix: 16)
      out += "\\u" + String(repeating: "0", count: max(0, 4 - hex.count)) + hex
    default:
      out.unicodeScalars.append(scalar)
    }
  }
  out += "\""
  return out
}

private func formatOptionalString(_ value: String?) -> String {
  value.map(quoteJson) ?? "null"
}

private func formatPatternNormalForm(_ pattern: BoundPattern) -> String {
  if pattern.kind == .name {
    return "{\"kind\":\"Name\",\"name\":\(formatOptionalString(pattern.name))}"
  }
  let names = pattern.names.map(quoteJson).joined(separator: ",")
  return "{\"kind\":\"Tuple\",\"names\":[\(names)]}"
}

private func formatBoundNormalForm(_ bound: Bound) -> String {
  "{\"pattern\":\(formatPatternNormalForm(bound.pattern)),\"set\":\(getNormalForm(bound.set))}"
}

private func formatParamsNormalForm(_ params: [OperatorParam]) -> String {
  "["
    + params.map { "{\"name\":\(quoteJson($0.name)),\"arity\":\($0.arity)}" }.joined(
      separator: ",")
    + "]"
}

private func formatDefinitionNormalForm(_ definition: Definition) -> String {
  if definition.kind == .function {
    let bounds = definition.bounds.map(formatBoundNormalForm).joined(separator: ",")
    let selfRef =
      definition.isSelfReferential.map {
        $0 ? ",\"isSelfReferential\":true" : ",\"isSelfReferential\":false"
      } ?? ""
    return
      "{\"kind\":\"Function\",\"name\":\(quoteJson(definition.name)),\"bounds\":[\(bounds)],\"body\":\(getNormalForm(definition.body)),\"isLocal\":\(definition.isLocal),\"isRecursive\":\(definition.isRecursive)\(selfRef)}"
  }
  return
    "{\"kind\":\"Operator\",\"name\":\(quoteJson(definition.name)),\"params\":\(formatParamsNormalForm(definition.params)),\"body\":\(getNormalForm(definition.body)),\"isLocal\":\(definition.isLocal),\"isRecursive\":\(definition.isRecursive)}"
}

private func formatSelectorNormalForm(_ selector: Selector) -> String {
  let args = selector.args.map(getNormalForm).joined(separator: ",")
  switch selector.kind {
  case .name:
    return "{\"kind\":\"Name\",\"name\":\(formatOptionalString(selector.name)),\"args\":[\(args)]}"
  case .bound:
    return "{\"kind\":\"Bound\",\"args\":[\(args)]}"
  case .operand:
    if case .number(let value) = selector.operand {
      return "{\"kind\":\"Operand\",\"operand\":\(value)}"
    }
    if case .openTuple = selector.operand {
      return "{\"kind\":\"Operand\",\"operand\":\"<<\"}"
    }
    return "{\"kind\":\"Operand\",\"operand\":\">>\"}"
  case .at:
    return "{\"kind\":\"At\"}"
  case .colon:
    return "{\"kind\":\"Colon\"}"
  }
}

private func getNormalForm(_ expression: Expression) -> String {
  switch expression.kind {
  case .number:
    return "{\"kind\":\"Number\",\"value\":\(expression.value)}"
  case .decimal:
    return "{\"kind\":\"Decimal\",\"text\":\(formatOptionalString(expression.text))}"
  case .string:
    return "{\"kind\":\"String\",\"value\":\(formatOptionalString(expression.stringValue))}"
  case .identifier:
    return "{\"kind\":\"Identifier\",\"name\":\(formatOptionalString(expression.name))}"
  case .apply:
    let args = expression.args.map(getNormalForm).joined(separator: ",")
    return
      "{\"kind\":\"Apply\",\"operator\":\(formatOptionalString(expression.operatorName)),\"args\":[\(args)]}"
  case .operatorReference:
    return
      "{\"kind\":\"OperatorReference\",\"operator\":\(formatOptionalString(expression.operatorName))}"
  case .lambda:
    let params = expression.params.map(quoteJson).joined(separator: ",")
    return
      "{\"kind\":\"Lambda\",\"params\":[\(params)],\"body\":\(expression.body.map(getNormalForm) ?? "null")}"
  case .and:
    let operands = expression.operands.map(getNormalForm).joined(separator: ",")
    return "{\"kind\":\"And\",\"operands\":[\(operands)]}"
  case .or:
    let operands = expression.operands.map(getNormalForm).joined(separator: ",")
    return "{\"kind\":\"Or\",\"operands\":[\(operands)]}"
  case .prime:
    return
      "{\"kind\":\"Prime\",\"expression\":\(expression.expression.map(getNormalForm) ?? "null")}"
  case .unchanged:
    return
      "{\"kind\":\"Unchanged\",\"expression\":\(expression.expression.map(getNormalForm) ?? "null")}"
  case .enabled:
    return
      "{\"kind\":\"Enabled\",\"expression\":\(expression.expression.map(getNormalForm) ?? "null")}"
  case .always:
    return
      "{\"kind\":\"Always\",\"expression\":\(expression.expression.map(getNormalForm) ?? "null")}"
  case .eventually:
    return
      "{\"kind\":\"Eventually\",\"expression\":\(expression.expression.map(getNormalForm) ?? "null")}"
  case .selection:
    return
      "{\"kind\":\"Selection\",\"expression\":\(expression.expression.map(getNormalForm) ?? "null")}"
  case .ifThenElse:
    return
      "{\"kind\":\"If\",\"condition\":\(expression.condition.map(getNormalForm) ?? "null"),\"consequent\":\(expression.consequent.map(getNormalForm) ?? "null"),\"alternative\":\(expression.alternative.map(getNormalForm) ?? "null")}"
  case .caseOf:
    let arms = expression.arms.map {
      "{\"condition\":\(getNormalForm($0.condition)),\"body\":\(getNormalForm($0.body))}"
    }.joined(separator: ",")
    let other = expression.other.map { ",\"other\":\(getNormalForm($0))" } ?? ""
    return "{\"kind\":\"Case\",\"arms\":[\(arms)]\(other)}"
  case .letIn:
    let definitions = expression.definitions.map(formatDefinitionNormalForm).joined(separator: ",")
    return
      "{\"kind\":\"Let\",\"definitions\":[\(definitions)],\"body\":\(expression.body.map(getNormalForm) ?? "null")}"
  case .forall:
    let bounds = expression.bounds.map(formatBoundNormalForm).joined(separator: ",")
    return
      "{\"kind\":\"Forall\",\"bounds\":[\(bounds)],\"body\":\(expression.body.map(getNormalForm) ?? "null")}"
  case .exists:
    let bounds = expression.bounds.map(formatBoundNormalForm).joined(separator: ",")
    return
      "{\"kind\":\"Exists\",\"bounds\":[\(bounds)],\"body\":\(expression.body.map(getNormalForm) ?? "null")}"
  case .unboundedQuantifier:
    let q = expression.quantifier == .exists ? "Exists" : "Forall"
    let names = (expression.names ?? []).map(quoteJson).joined(separator: ",")
    return
      "{\"kind\":\"UnboundedQuantifier\",\"quantifier\":\(quoteJson(q)),\"names\":[\(names)],\"body\":\(expression.body.map(getNormalForm) ?? "null")}"
  case .choose:
    let pattern = expression.pattern.map(formatPatternNormalForm) ?? "null"
    let set = expression.set.map { ",\"set\":\(getNormalForm($0))" } ?? ""
    return
      "{\"kind\":\"Choose\",\"pattern\":\(pattern)\(set),\"body\":\(expression.body.map(getNormalForm) ?? "null")}"
  case .setEnumeration:
    let elements = expression.elements.map(getNormalForm).joined(separator: ",")
    return "{\"kind\":\"SetEnumeration\",\"elements\":[\(elements)]}"
  case .tuple:
    let elements = expression.elements.map(getNormalForm).joined(separator: ",")
    return "{\"kind\":\"Tuple\",\"elements\":[\(elements)]}"
  case .setFilter:
    let bound = expression.bound.map(formatBoundNormalForm) ?? "null"
    return
      "{\"kind\":\"SetFilter\",\"bound\":\(bound),\"predicate\":\(expression.predicate.map(getNormalForm) ?? "null")}"
  case .setMap:
    let bounds = expression.bounds.map(formatBoundNormalForm).joined(separator: ",")
    return
      "{\"kind\":\"SetMap\",\"bounds\":[\(bounds)],\"expression\":\(expression.expression.map(getNormalForm) ?? "null")}"
  case .functionConstruction:
    let bounds = expression.bounds.map(formatBoundNormalForm).joined(separator: ",")
    return
      "{\"kind\":\"FunctionConstruction\",\"bounds\":[\(bounds)],\"body\":\(expression.body.map(getNormalForm) ?? "null")}"
  case .functionSet:
    return
      "{\"kind\":\"FunctionSet\",\"domain\":\(expression.domain.map(getNormalForm) ?? "null"),\"range\":\(expression.range.map(getNormalForm) ?? "null")}"
  case .record:
    let fields = expression.fields.map {
      "{\"name\":\(quoteJson($0.name)),\"value\":\(getNormalForm($0.value))}"
    }.joined(separator: ",")
    return "{\"kind\":\"Record\",\"fields\":[\(fields)]}"
  case .recordSet:
    let fields = expression.fields.map {
      "{\"name\":\(quoteJson($0.name)),\"value\":\(getNormalForm($0.value))}"
    }.joined(separator: ",")
    return "{\"kind\":\"RecordSet\",\"fields\":[\(fields)]}"
  case .except:
    let updates = expression.updates.map { update in
      let steps = update.path.map { step -> String in
        if step.kind == .field {
          return "{\"kind\":\"Field\",\"name\":\(formatOptionalString(step.name))}"
        }
        let args = step.args.map(getNormalForm).joined(separator: ",")
        return "{\"kind\":\"Index\",\"args\":[\(args)]}"
      }.joined(separator: ",")
      return "{\"path\":[\(steps)],\"value\":\(getNormalForm(update.value))}"
    }.joined(separator: ",")
    return
      "{\"kind\":\"Except\",\"function\":\(expression.function.map(getNormalForm) ?? "null"),\"updates\":[\(updates)]}"
  case .exceptAt:
    return "{\"kind\":\"ExceptAt\"}"
  case .enabledVariable:
    return
      "{\"kind\":\"EnabledVariable\",\"substitution\":\(expression.substitution.map(getNormalForm) ?? "null")}"
  case .functionApplication:
    let args = expression.args.map(getNormalForm).joined(separator: ",")
    return
      "{\"kind\":\"FunctionApplication\",\"function\":\(expression.function.map(getNormalForm) ?? "null"),\"args\":[\(args)]}"
  case .bracket:
    let args = expression.args.map(getNormalForm).joined(separator: ",")
    return "{\"kind\":\"Bracket\",\"args\":[\(args)]}"
  case .fieldAccess:
    return
      "{\"kind\":\"FieldAccess\",\"record\":\(expression.record.map(getNormalForm) ?? "null"),\"field\":\(formatOptionalString(expression.field))}"
  case .product:
    let factors = expression.factors.map(getNormalForm).joined(separator: ",")
    return "{\"kind\":\"Product\",\"factors\":[\(factors)]}"
  case .boxAction:
    return
      "{\"kind\":\"BoxAction\",\"action\":\(expression.action.map(getNormalForm) ?? "null"),\"subscript\":\(expression.`subscript`.map(getNormalForm) ?? "null")}"
  case .angleAction:
    return
      "{\"kind\":\"AngleAction\",\"action\":\(expression.action.map(getNormalForm) ?? "null"),\"subscript\":\(expression.`subscript`.map(getNormalForm) ?? "null")}"
  case .weakFairness:
    return
      "{\"kind\":\"WeakFairness\",\"subscript\":\(expression.`subscript`.map(getNormalForm) ?? "null"),\"action\":\(expression.action.map(getNormalForm) ?? "null")}"
  case .strongFairness:
    return
      "{\"kind\":\"StrongFairness\",\"subscript\":\(expression.`subscript`.map(getNormalForm) ?? "null"),\"action\":\(expression.action.map(getNormalForm) ?? "null")}"
  case .label:
    let params = expression.params.map(quoteJson).joined(separator: ",")
    return
      "{\"kind\":\"Label\",\"name\":\(formatOptionalString(expression.name)),\"params\":[\(params)],\"body\":\(expression.body.map(getNormalForm) ?? "null")}"
  case .subexpression:
    let selectors = expression.selectors.map(formatSelectorNormalForm).joined(separator: ",")
    return "{\"kind\":\"Subexpression\",\"selectors\":[\(selectors)]}"
  }
}

private func printAxiom(_ name: String, _ expression: Expression) throws -> String? {
  let definition = Definition(
    kind: .operatorDef,
    name: name,
    body: expression,
    isLocal: false,
    isRecursive: false,
    location: makeZeroLocation())
  let text = "AXIOM\n\(try printDefinition(definition))"
  let unit = try parse("---- MODULE JsAxiom ----\n\(text)\n====\n", .tlc).units.first
  guard let unit, unit.kind == .assumption, let assumption = unit.assumption else {
    return nil
  }
  return getNormalForm(assumption.expression) == getNormalForm(expression) ? text : nil
}

func printOperator(_ definition: Definition) throws -> String? {
  let text = try printDefinition(definition)
  let unit = try parse("---- MODULE JsOperator ----\n\(text)\n====\n", .tlc).units.first
  guard let unit, unit.kind == .definition,
    let parsedDefinition = unit.definition,
    parsedDefinition.kind == .operatorDef
  else {
    return nil
  }
  return getNormalForm(parsedDefinition.body) == getNormalForm(definition.body) ? text : nil
}

private func getUniversal(_ params: [String], _ body: Expression) -> Expression {
  if params.isEmpty { return body }
  let expression = Expression(kind: .unboundedQuantifier, location: makeZeroLocation())
  expression.quantifier = .forall
  expression.names = params
  expression.body = body
  return expression
}

private func cloneOperatorDefinition(
  _ definition: Definition, name: String, isRecursive: Bool
) -> Definition {
  let copy = Definition(
    kind: .operatorDef,
    name: name,
    body: definition.body,
    isLocal: definition.isLocal,
    isRecursive: isRecursive,
    location: definition.location)
  copy.sourceName = definition.sourceName
  copy.params = definition.params
  copy.bodyRange = definition.bodyRange
  copy.head = definition.head
  copy.theoremRange = definition.theoremRange
  copy.bounds = definition.bounds
  copy.isSelfReferential = definition.isSelfReferential
  copy.statement = definition.statement
  copy.isLetSubstitute = definition.isLetSubstitute
  copy.standardDefinition = definition.standardDefinition
  return copy
}

func getRecursionAxioms(
  _ name: String,
  _ cycle: OrderedMap<String, CycleMember>,
  _ getName: (String) -> String
) throws -> RecursionAxioms? {
  guard let member = cycle.get(name), let domain = member.domain else { return nil }
  let params = member.definition.params.map(\.name)
  let args = getIdentifiers(params)
  let inDomain = makeApply(domain, args)
  let bodyName = getName("JsBody_\(name)")
  guard
    let body = try printOperator(
      cloneOperatorDefinition(member.definition, name: bodyName, isRecursive: false))
  else {
    return nil
  }
  let unfoldName = getName("JsUnfold_\(name)")
  guard
    let unfold = try printAxiom(
      unfoldName,
      getUniversal(
        params,
        makeApply(
          "=>", [inDomain, makeApply("=", [makeApply(name, args), makeApply(bodyName, args)])])))
  else {
    return nil
  }
  let condition = withoutActuallyEscaping(getName) { escapingGetName in
    getDefinedness(
      member.definition.body,
      RecursionScope(bound: OrderedSet(params), local: OrderedMap<String, String?>()),
      RecursionContext(cycle: cycle, getName: escapingGetName))
  }
  let unentered = RecursionAxioms(
    body: bodyName,
    unfold: unfoldName,
    premise: nil,
    enter: nil,
    condition: nil,
    units: [body, unfold])
  if isConstant(condition, "FALSE") { return unentered }
  let premiseName = getName("JsPremise_\(name)")
  let premiseDef = Definition(
    kind: .operatorDef,
    name: premiseName,
    body: condition,
    isLocal: false,
    isRecursive: false,
    location: makeZeroLocation())
  premiseDef.params = member.definition.params
  guard let premise = try printOperator(premiseDef) else { return unentered }
  let enterName = getName("JsEnter_\(name)")
  guard
    let enter = try printAxiom(
      enterName,
      getUniversal(params, makeApply("=>", [makeApply(premiseName, args), inDomain])))
  else {
    return unentered
  }
  return RecursionAxioms(
    body: bodyName,
    unfold: unfoldName,
    premise: premiseName,
    enter: enterName,
    condition: condition,
    units: [body, unfold, premise, enter])
}
