/// tla-ts src/resolve.ts, lines 921-1047

func isLabelReported(_ location: SourceLocation, _ unit: ResolveUnit) -> Bool {
  let message: String?
  if unit.isGenerated {
    message = nil
  } else if !unit.hasLabelScope {
    message = "Label not in definition or proof step."
  } else if unit.isLabelForbidden {
    message = "Label not allowed within scope of declaration in nested ASSUME/PROVE."
  } else if unit.isInExcept {
    message = "Labels inside EXCEPT clauses are not yet implemented."
  } else {
    message = nil
  }
  guard let message, let range = location.range else { return false }
  unit.errors.push(SanyError(location: formatRange(range), message: message))
  return true
}

func checkLabel(
  _ name: String, _ params: [String], _ paramRanges: [SourceRange]?,
  _ labelLocation: SourceLocation, _ scope: LocalName?, _ unit: ResolveUnit
) {
  let range = labelLocation.range
  if range == nil || unit.isGenerated { return }
  let location = formatRange(range!)
  var legal: [String] = []
  for (index, param) in params.enumerated() {
    let isLegal = lookupLocal(scope, param)?.kind == .parameter
    let paramRange = getItem(paramRanges, index)
    if !isLegal, let paramRange {
      unit.errors.push(
        SanyError(
          location: formatRange(paramRange),
          message: "Illegal parameter \(param) of label `\(name)'."))
    }
    if isLegal { legal.append(param) }
  }
  for (index, param) in legal.enumerated() where legal.firstIndex(of: param) != index {
    unit.errors.push(
      SanyError(
        location: location,
        message: "Repeated formal parameter \(param) \nin label `\(name)'."))
  }
  for param in unit.labelParams.filter({ !legal.contains($0) }) {
    unit.errors.push(
      SanyError(
        location: location,
        message: "Label \(name) must contain formal parameter `\(param)'."))
  }
  var extra: [String] = []
  for param in legal where !unit.labelParams.contains(param) && !extra.contains(param) {
    extra.append(param)
  }
  extra.append(contentsOf: params.filter { !legal.contains($0) })
  if extra.count > 0 {
    unit.errors.push(
      SanyError(
        location: location,
        message:
          "Label \(name) declares extra parameter(s)  \(extra.map { "\($0)  " }.joined())"))
  }
  if unit.labels.has(name) {
    unit.errors.push(SanyError(location: location, message: "Duplicate label `\(name)'."))
  }
  unit.labels.add(name)
}

func checkReference(
  _ expression: Expression, _ scope: LocalName?, _ unit: ResolveUnit, _ use: SelectionUse
) -> CheckedReference? {
  if !isReference(expression) { return nil }
  if expression.kind != .subexpression
    && !(expression.kind == .identifier ? expression.name! : expression.operatorName!).contains("!")
  {
    return nil
  }
  let selectors = getSelectors(expression)
  var name = ""
  var argumentCount = 0
  var nameLength = 1
  while nameLength < selectors.count {
    let selector = selectors[nameLength - 1]
    if selector.kind != .name { return nil }
    name = nameLength == 1 ? selector.name! : "\(name)!\(selector.name!)"
    argumentCount += selector.args.count
    let goal = lookupLocal(scope, name)?.goal ?? getGoal(name, unit)
    if let goal {
      let arity = (lookupLocal(scope, name) ?? unit.bindings.get(name))?.arity ?? 0
      let range =
        (expression.kind == .identifier
          ? nil
          : getItem(expression.argumentRanges, nameLength - 1) ?? nil) ?? expression.location.range
      if use != .definition && argumentCount != arity && range != nil {
        unit.errors.push(
          SanyError(
            location: formatRange(range!),
            message:
              "The operator \(name) requires \(arity - argumentCount + selector.args.count) arguments."
          ))
        emptyExpressions.add(expression)
        return CheckedReference(node: nil)
      }
      var formals: [String] = []
      let node = checkSelection(
        expression, selectors, nameLength, goal, unit, use, &formals)
      if node == nil { emptyExpressions.add(expression) }
      if case .expression(let selected) = node {
        let args = selectors.flatMap { $0.args }
        // SANY applies a LAMBDA to a selection's arguments, or wraps a selection without them in $Nop.
        unit.goalOperands.set(expression, args.count > 0 ? args : [selected])
        if args.count > 0 {
          let lambda = Expression(kind: .lambda, location: expression.location)
          lambda.params = formals
          lambda.body = selected
          unit.goalSelections.set(expression, lambda)
        } else {
          unit.goalSelections.set(expression, selected)
        }
      }
      return CheckedReference(node: node)
    }
    nameLength += 1
  }
  return nil
}

func isInstanceName(_ name: String, _ scope: LocalName?, _ unit: ResolveUnit) -> Bool {
  let binding = lookupLocal(scope, name) ?? getModuleBinding(name, unit, nil)
  if let binding { return binding.kind == .instance }
  return findInstance(name, scope, unit) != nil
    && unit.bindings.keys().contains { $0.hasPrefix("\(name)!") }
}
