/// tla-ts src/resolve.ts, lines 716-920

func checkSelection(
  _ reference: Expression, _ selectors: [Selector], _ nameLength: Int, _ goal: Goal,
  _ unit: ResolveUnit, _ use: SelectionUse, _ formals: inout [String]
) -> AssumeProveItem? {
  func report(_ index: Int?, _ message: String) -> AssumeProveItem? {
    let range = index.flatMap { getItem(reference.selectorRanges, $0) } ?? reference.location.range
    if let range {
      unit.errors.push(SanyError(location: formatRange(range), message: message))
    }
    return nil
  }
  let isOutOfScope = goal.isSuffices == goal.isInProof
  let statement = goal.statement
  var stateNode: AssumeProveItem
  switch statement {
  case .expression(let expression): stateNode = .expression(expression)
  case .assumeProve(let assumeProve): stateNode = .assumeProve(assumeProve)
  }
  var isGoal = true
  var isSufficesOpen = goal.isSuffices
  var params = 0
  var args = 0
  for index in nameLength..<selectors.count {
    let selector = selectors[index]
    let node = stateNode
    if selector.kind == .name {
      if selectors[index - 1].kind != .name {
        var isLet = false
        if case .expression(let expression) = node {
          isLet = getLabelBody(expression).kind == .letIn
        }
        return isLet ? node : report(index - 1, "A name selector here must be from a LET clause.")
      }
      let clauses: [AssumeProveItem]
      switch statement {
      case .assumeProve(let assumeProve):
        clauses = assumeProve.assumptions + [.expression(assumeProve.conclusion)]
      case .expression(let expression):
        clauses = [.expression(expression)]
      }
      var foundPosition = 0
      var foundLabel: AssumeProveItem? = nil
      if index == nameLength {
        for (position, clause) in clauses.enumerated() {
          let label = findClauseLabel(clause, selector.name!, false)
          if label != nil {
            foundPosition = position
            foundLabel = label
            break
          }
        }
      } else {
        switch node {
        case .expression(let expression):
          if expression.kind == .label {
            foundLabel = findLabel(expression.body!, selector.name!).map { .expression($0) }
          }
        case .assumeProve(let inner):
          foundLabel = findAssumeProveLabel(inner, selector.name!)
        case .newSymbol:
          foundLabel = nil
        }
      }
      guard let foundLabel else { return report(index, "Cannot find label `\(selector.name!)'.") }
      if index == nameLength, case .assumeProve(let assumeProve) = statement,
        isInScopeOfDeclaration(assumeProve, foundPosition), isOutOfScope
      {
        return report(
          nameLength,
          "Accessing subexpression labeled `\(selector.name!)' of ASSUME/PROVE clause \(scopeMessage)"
        )
      }
      let labelParams: [String]
      if case .expression(let expression) = foundLabel {
        labelParams = expression.params
      } else {
        labelParams = []
      }
      if selector.args.count != labelParams.count {
        return report(index, "Label `\(selector.name!)' used with wrong number of arguments.")
      }
      if case .expression = foundLabel {
        formals.append(contentsOf: labelParams)
      }
      stateNode = foundLabel
      isGoal = false
      isSufficesOpen = false
      continue
    }
    if selector.kind == .colon {
      if selectors[index - 1].kind != .name {
        return report(index - 1, "!: should not follow an operand selector.")
      }
      let next = getItem(selectors, index + 1)
      if next == nil ? index != nameLength : next?.kind != .name {
        return report(
          index,
          "`!:' can be used only after a name and either at the end after an\noperator name or before an operator name."
        )
      }
      continue
    }
    let operand: String
    if selector.kind == .operand {
      operand = getOperandName(selector.operand!)
    } else if selector.kind == .at {
      operand = "@"
    } else {
      operand = "!(...)"
    }
    func getPosition(_ count: Int) -> Int {
      selector.kind == .operand ? getOperandIndex(selector.operand!, count) : -1
    }
    let unexpectedNull =
      "An unexpected null node specified by '\(operand)'.\nThis is probably due to a previous error."
    if isSufficesOpen {
      if getPosition(1) != 0 {
        if case .assumeProve = node {
          return report(index, "Accessing non-existent subexpression of a SUFFICES")
        } else {
          return report(index, "Nonexistent operand specified by `\(operand)'.")
        }
      }
      isSufficesOpen = false
      continue
    }
    switch node {
    case .newSymbol:
      return node
    case .expression(let whole):
      let expression = getSelectedBody(whole)
      if unresolvedExpressions.has(expression) {
        return report(
          index,
          "Subexpression selection failed, probably due to an error in the selected expression.")
      }
      if expression.kind == .letIn {
        if selector.kind != .operand || getPosition(1) != 0 {
          return report(index, "A LET/IN expression has only one operand.")
        }
        stateNode = .expression(expression.body!)
        isGoal = false
        continue
      }
      if [.number, .decimal, .string].contains(expression.kind) {
        return report(index, "Selecting subexpression of expression that has none.")
      }
      if isEmptyExpression(expression) {
        return report(index, "Choosing operand `\(operand)' of subexpression with no operands.")
      }
      let binder = getBinder(expression)
      if let binder, selector.kind != .operand {
        let count = selector.kind == .bound ? selector.args.count : 0
        if selector.kind == .bound && count != binder.names.count {
          return report(
            index,
            "Selector with \(count) argument(s) used for quantifier with \(binder.names.count) bound identifier(s)."
          )
        }
        params += binder.names.count
        formals.append(contentsOf: binder.names)
        args += count
        stateNode = .expression(binder.body)
        isGoal = false
        continue
      }
      let operands =
        unit.goalOperands.get(expression)
        ?? (expression.kind == .identifier ? [] : (binder?.sets ?? getOperands(expression)))
      guard let operands else { return node }
      let isExcept = expression.kind == .except
      let position = getPosition(isExcept ? expression.updates.count + 1 : operands.count)
      if position == -1 { return report(index, "Nonexistent operand specified by `\(operand)'.") }
      if isExcept && position > 0 {
        return report(index, "Selecting subexpression of an EXCEPT not yet implemented.")
      }
      stateNode = .expression(operands[position])
      isGoal = false
      if unresolvedExpressions.has(operands[position]) { return report(index, unexpectedNull) }
      continue
    case .assumeProve(let inner):
      let clauses = inner.assumptions + [.expression(inner.conclusion)]
      let position = getPosition(clauses.count)
      if position == -1 { return report(index, "Nonexistent operand specified by `\(operand)'.") }
      if isInScopeOfDeclaration(inner, position) && (!isGoal || isOutOfScope) {
        return report(index, "Accessing ASSUME/PROVE clause \(scopeMessage)")
      }
      let clause = clauses[position]
      if case .newSymbol = clause, index != selectors.count - 1 {
        return report(index, "Selected a subexpression of a NEW clause of an ASSUME.")
      }
      stateNode = clause
      isGoal = false
      if case .expression(let expression) = clause, unresolvedExpressions.has(expression) {
        return report(index, unexpectedNull)
      }
    }
  }
  switch stateNode {
  case .assumeProve(let inner):
    if use == .fact || (use == .definition && inner.label != nil) {
      return stateNode
    }
    return report(
      nil,
      inner.label != nil
        ? "ASSUME/PROVE used where an expression is required."
        : "Selected ASSUME/PROVE instead of expression.")
  case .newSymbol:
    if use == .fact { return stateNode }
    return report(nil, "Selected a NEW declaration as an expression or operator.")
  case .expression:
    if params != args { return report(nil, "Expected \(params) arguments but found \(args).") }
    return stateNode
  }
}
