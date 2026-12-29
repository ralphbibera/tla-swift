/// tla-ts src/resolve.ts, lines 548-714

func getBinder(
  _ expression: Expression
) -> (names: [String], body: Expression, sets: [Expression])? {
  switch expression.kind {
  case .forall, .exists, .functionConstruction:
    return (
      names: getBoundNames(expression.bounds),
      body: expression.body!,
      sets: getBoundSets(expression.bounds)
    )
  case .setMap:
    return (
      names: getBoundNames(expression.bounds),
      body: expression.expression!,
      sets: getBoundSets(expression.bounds)
    )
  case .setFilter:
    return (
      names: getPatternNames(expression.bound!.pattern),
      body: expression.predicate!,
      sets: [expression.bound!.set]
    )
  case .choose:
    return (
      names: getPatternNames(expression.pattern!),
      body: expression.body!,
      sets: expression.set != nil ? [expression.set!] : []
    )
  case .unboundedQuantifier, .lambda:
    return (
      names: expression.kind == .lambda ? expression.params : expression.names!,
      body: expression.body!,
      sets: []
    )
  default:
    return nil
  }
}

// SANY parses `a /\ b /\ c` as `(a /\ b) /\ c`, so an infix junction has two operands.
func getJunctionOperands(_ expression: Expression) -> [Expression] {
  let operands = expression.operands
  let end = getItem(expression.prefixEnds, operands.count - 3)
  guard expression.isBulleted != true, let range = expression.location.range, let end else {
    return operands
  }
  let location = Point(
    line: expression.location.line, column: expression.location.column,
    range: withRangeEnd(range, end))
  let copy = expression.copy(location: location)
  copy.operands = Array(operands.dropLast())
  copy.prefixEnds = expression.prefixEnds.map { Array($0.dropLast()) }
  return [copy, operands[operands.count - 1]]
}

func getOperands(_ expression: Expression) -> [Expression]? {
  switch expression.kind {
  case .apply:
    return expression.args
  case .and, .or:
    return getJunctionOperands(expression)
  case .ifThenElse:
    return [expression.condition!, expression.consequent!, expression.alternative!]
  case .tuple, .setEnumeration:
    return expression.elements
  case .record, .recordSet:
    return expression.fields.map { $0.value }
  case .functionApplication:
    if expression.args.count == 1 {
      return [expression.function!, expression.args[0]]
    }
    let tuple = Expression(kind: .tuple, location: expression.location)
    tuple.elements = expression.args
    return [expression.function!, tuple]
  case .fieldAccess:
    let string = Expression(kind: .string, location: expression.location)
    string.stringValue = expression.field!
    return [expression.record!, string]
  case .prime, .unchanged, .enabled, .always, .eventually, .selection:
    return [expression.expression!]
  case .boxAction, .angleAction:
    return [expression.action!, expression.`subscript`!]
  case .weakFairness, .strongFairness:
    return [expression.`subscript`!, expression.action!]
  case .functionSet:
    return [expression.domain!, expression.range!]
  case .product:
    return expression.factors
  case .except:
    return [expression.function!]
  default:
    return nil
  }
}

func isReference(_ expression: Expression) -> Bool {
  expression.kind == .identifier || expression.kind == .apply || expression.kind == .subexpression
}

func isInScopeOfDeclaration(_ assumeProve: AssumeProve, _ clause: Int) -> Bool {
  assumeProve.assumptions.prefix(clause).contains { assumption in
    if case .newSymbol = assumption { return true }
    return false
  }
}

func findLabel(_ expression: Expression, _ name: String) -> Expression? {
  if expression.kind == .label { return expression.name == name ? expression : nil }
  if expression.kind == .lambda || expression.kind == .selection { return nil }
  if expression.kind == .letIn { return findLabel(expression.body!, name) }
  if hasNoOperands(expression) { return nil }
  if expression.kind == .functionApplication && isEmptyExpression(expression) {
    return findLabel(expression.function!, name)
  }
  let children = getChildren(expression)
  for child in children.prefix(generatedArgumentCounts.get(expression) ?? children.count) {
    if let found = findLabel(child, name) { return found }
  }
  return nil
}

func findAssumeProveLabel(_ assumeProve: AssumeProve, _ name: String) -> AssumeProveItem? {
  let clauses = assumeProve.assumptions + [.expression(assumeProve.conclusion)]
  for (index, clause) in clauses.enumerated() {
    if let found = findClauseLabel(
      clause, name, isInScopeOfDeclaration(assumeProve, index))
    {
      return found
    }
  }
  return nil
}

func findClauseLabel(
  _ clause: AssumeProveItem, _ name: String, _ isForbidden: Bool
) -> AssumeProveItem? {
  if isForbidden { return nil }
  switch clause {
  case .assumeProve(let inner):
    if let label = inner.label {
      return label.name == name ? clause : nil
    }
    return findAssumeProveLabel(inner, name)
  case .newSymbol(let symbol):
    return symbol.set.flatMap { findLabel($0, name) }.map { .expression($0) }
  case .expression(let expression):
    return findLabel(expression, name).map { .expression($0) }
  }
}

func getLabelBody(_ expression: Expression) -> Expression {
  expression.kind == .label ? getLabelBody(expression.body!) : expression
}

func getSelectedBody(_ expression: Expression) -> Expression {
  expression.kind == .letIn && expression.location.range == nil
    ? getSelectedBody(expression.body!)
    : getLabelBody(expression)
}

func getOperandName(_ operand: SelectorOperand) -> String {
  switch operand {
  case .number(let number):
    return "argument selector \(number)"
  case .openTuple:
    return "<<"
  case .closeTuple:
    return ">>"
  }
}
