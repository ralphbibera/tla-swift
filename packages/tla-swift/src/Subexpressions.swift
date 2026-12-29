/// tla-ts src/subexpressions.ts, lines 68-1484

private struct FoundLabel {
  let label: Expression
  let lets: [[Definition]]
  let applications: [Expression]
}

private struct Selection {
  var params: [OperatorParam]
  var args: [Expression]
  var lets: [[Definition]]
  let location: SourceLocation
}

private struct SelectingName {
  let location: SourceLocation
  let selectorRanges: [SourceRange]?
  let argumentRanges: [SourceRange?]?
}

private func resolveDefinition(
  _ definition: Definition,
  _ resolve: (Expression, [String]) throws -> Expression,
  _ records: SubexpressionRecords
) rethrows -> Definition {
  let resolved = try mapDefinition(definition, resolve)
  let arity = records.declaredArities.get(definition)
  if let arity { records.declaredArities.set(resolved, arity) }
  return resolved
}

private func setDeclaredArities(
  _ declarations: [Declaration], _ definitions: [Definition], _ records: SubexpressionRecords
) {
  let recursive = OrderedMap<String, Definition>(
    definitions.filter { $0.isRecursive }.reversed().map { (key: $0.name, value: $0) })
  for declaration in declarations {
    let definition = recursive.get(declaration.name)
    if let definition { records.declaredArities.set(definition, declaration.arity) }
  }
}

private func getSelectorName(_ selector: Selector) -> String {
  switch selector.kind {
  case .name:
    return selector.name!
  case .operand:
    switch selector.operand! {
    case .number(let number): return "argument selector \(number)"
    case .openTuple: return "<<"
    case .closeTuple: return ">>"
    }
  case .bound:
    return "!(...)"
  case .at:
    return "@"
  case .colon:
    return ":"
  }
}

private func getExpressionArguments(
  _ `operator`: String, _ range: SourceRange?, _ args: [Expression]
) -> SelectionArguments {
  SelectionArguments(
    operatorName: `operator`, range: range, args: args, params: args.map { _ in 0 })
}

private func createError(_ message: String, _ location: SourceLocation) -> TlaSyntaxError {
  TlaSyntaxError("\(message) at line \(location.line), column \(location.column)")
}

private func findLabel(
  _ expression: Expression, _ name: String, _ lets: [[Definition]], _ applications: [Expression]
) -> FoundLabel? {
  if expression.kind == .label {
    return expression.name == name
      ? FoundLabel(label: expression, lets: lets, applications: applications) : nil
  }
  if expression.kind == .letIn {
    return findLabel(expression.body!, name, lets + [expression.definitions], applications)
  }
  if expression.kind == .lambda || expression.kind == .selection { return nil }
  let generated = generatedArgumentCounts.get(expression)
  let enclosing =
    (expression.kind == .apply && generated == nil) || expression.kind == .functionApplication
    ? applications + [expression] : applications
  for child in Array(getChildren(expression).prefix(generated ?? Int.max)) {
    let isFunction = expression.kind == .functionApplication && child === expression.function
    let found = findLabel(child, name, lets, isFunction ? applications : enclosing)
    if let found { return found }
  }
  return nil
}

private func getHiddenLocation(_ location: SourceLocation) -> SourceLocation {
  Point(line: location.line, column: location.column)
}

private func wrapLets(
  _ body: Expression, _ lets: [[Definition]], _ location: SourceLocation
) -> Expression {
  var inner = body
  for definitions in lets.reversed() {
    let wrapped = Expression(kind: .letIn, location: getHiddenLocation(location))
    wrapped.definitions = definitions
    wrapped.body = inner
    inner = wrapped
  }
  return inner
}

private func createApplication(_ selection: Selection, _ body: Expression) throws -> Expression {
  let location = selection.location
  if selection.params.isEmpty { return body }
  if selection.args.isEmpty {
    let params = selection.params.map { $0.name }
    // Deviation from SANY: Generator#selectorToNode applies an operator argument selected behind an instance or a definition's parameters to no arguments and rejects it; tla-swift selects it, after those parameters.
    let lambda = Expression(kind: .lambda, location: location)
    if body.kind == .lambda {
      lambda.params = params + body.params
      lambda.body = body.body
    } else {
      lambda.params = params
      lambda.body = body
    }
    if selection.params.contains(where: { $0.arity > 0 }) { operatorParamSelections.add(lambda) }
    return lambda
  }
  if selection.args.count != selection.params.count {
    throw createError(
      "The subexpression requires \(selection.params.count) arguments but received \(selection.args.count)",
      location)
  }
  let definition = Definition(
    kind: .operatorDef, name: selectionName, body: body, isLocal: true, isRecursive: false,
    location: location)
  definition.params = selection.params
  let application = Expression(kind: .apply, location: location)
  application.operatorName = selectionName
  application.args = selection.args
  application.resolution = localResolution
  let result = Expression(kind: .letIn, location: getHiddenLocation(location))
  result.definitions = [definition]
  result.body = application
  return result
}

// SANY expects an operator argument only of a user-defined operator, which a standard module's built-in operators stand for.
private func getCalleeParams(_ expression: Expression, _ callee: Definition?) -> [OperatorParam]? {
  callee?.kind == .operatorDef
    ? callee!.params : standardLevels.get(splitName(expression.operatorName!).last!)?.formals
}

private func getOperatorArgument(_ operand: Expression, _ arity: Int) -> Expression {
  if operand.kind != .identifier && operand.kind != .operatorReference { return operand }
  let operatorName = operand.kind == .identifier ? operand.name : operand.operatorName
  let params = (0..<arity).map(getArgumentName)
  let args: [Expression] = params.map { name in
    let argument = Expression(kind: .identifier, location: operand.location)
    argument.name = name
    argument.resolution = localResolution
    return argument
  }
  let application = Expression(kind: .apply, location: operand.location)
  application.operatorName = operatorName
  application.args = args
  if operand.kind == .identifier { application.resolution = operand.resolution }
  untracedExpressions.add(application)
  for argument in args { untracedExpressions.add(argument) }
  operandApplications.set(operand, (operandApplications.get(operand) ?? []) + [application])
  let lambda = Expression(kind: .lambda, location: operand.location)
  lambda.params = params
  lambda.body = application
  lambda.operatorName = operatorName
  return withSubstitutionFrames(lambda, substitutionFrames.get(operand) ?? [])
}

private func subexpressionGetDefinitionBody(_ definition: Definition) -> Expression {
  if definition.kind == .function { return getFunctionConstruction(definition) }
  let body = definition.body
  if body.kind != .letIn || body.location.range != nil || body.body!.kind != .identifier {
    return body
  }
  let name = body.body!.name
  let recursive = body.definitions.first { $0.name == name }
  if recursive?.kind == .function {
    let copy = body.copy()
    copy.body = getFunctionConstruction(recursive!)
    return copy
  }
  return body
}

private func applyDefinition(
  _ definition: Definition, _ selection: Selection, _ isOverride: Bool
) throws -> Expression {
  let location = selection.location
  let params =
    definition.kind == .operatorDef
    ? definition.params.enumerated().map { index, param in
      OperatorParam(name: "\(param.name)$\(selection.params.count + index)", arity: param.arity)
    } : []
  let args: [Expression] = params.map { param in
    let argument = Expression(kind: .identifier, location: location)
    argument.name = param.name
    argument.resolution = localResolution
    return argument
  }
  let reference: Expression
  if args.isEmpty {
    reference = Expression(kind: .identifier, location: location)
    reference.name = definition.name
    reference.resolution = localResolution
  } else {
    reference = Expression(kind: .apply, location: location)
    reference.operatorName = definition.name
    reference.args = args
    reference.resolution = isOverride ? nil : localResolution
  }
  var applied = selection
  applied.params = selection.params + params
  return try createApplication(applied, wrapLets(reference, selection.lets, location))
}

private func selectSubexpression(
  _ selectors: [Selector], _ lookup: Lookup, _ getStandardDefinition: Lookup,
  _ records: SubexpressionRecords, _ reference: Expression, _ isOperator: Bool
) throws -> Expression {
  let location = reference.location
  let selectingName = SelectingName(
    location: location, selectorRanges: reference.selectorRanges,
    argumentRanges: reference.argumentRanges)
  var selection = Selection(params: [], args: [], lets: [], location: selectingName.location)
  var selectorIndex = 0
  var operatorIndex = -1
  var current: Expression?
  var isFailed = false
  var generatedArguments = 0
  var nulls: [NullSelection] = []
  var applications: [SelectionArguments] = []
  var entered: [Definition] = []
  var expressionError: SanyError?
  func deferToExpression(_ range: SourceRange?, _ message: String) {
    if expressionError == nil, let range {
      expressionError = SanyError(location: formatRange(range), message: message)
    }
  }
  func checkNull(_ node: Expression?, _ message: String, _ isEmpty: Bool, _ index: Int) {
    let range = getItem(selectingName.selectorRanges, index)
    if let node, let range {
      nulls.append(
        NullSelection(
          node: node, error: SanyError(location: formatRange(range), message: message),
          isEmpty: isEmpty, applications: applications))
      if isFailed, let reported = selectionErrors.get(reference) {
        selectionErrors.set(
          reference,
          SelectionError(applications: reported.applications, nulls: nulls, error: reported.error))
      }
    }
  }

  func report(_ range: SourceRange?, _ message: String) throws {
    guard let range else { throw createError(message, location) }
    selectionErrors.set(
      reference,
      SelectionError(
        applications: applications, nulls: nulls,
        error: SanyError(location: formatRange(range), message: message)))
    generatedArgumentCounts.set(reference, generatedArguments)
    isFailed = true
  }

  func isLeftToResolver(_ selector: Selector?) -> Bool {
    let node = current?.kind == .label ? current!.body : current
    guard let node, isAssumeProve(node) else { return false }
    guard let selector else { return true }
    if selector.kind == .colon { return false }
    let clauses = getChildren(node)
    let index =
      selector.kind == .operand ? getOperandIndex(selector.operand!, clauses.count) : -1
    return isNewDeclaration(clauses.last) && (index == -1 || index == clauses.count - 1)
  }

  func findCallee(_ name: String) -> Definition? {
    selection.lets.joined().last(where: { $0.name == name }) ?? lookup(name)
  }

  func enterScopes(_ node: Expression) -> Expression {
    if node.kind != .letIn || node.location.range != nil { return node }
    selection.lets.append(node.definitions)
    return enterScopes(node.body!)
  }

  func findDefinition(_ local: [Definition]?) throws
    -> (definition: Definition, name: String, args: [Expression], earlier: Int)?
  {
    let start = getItem(selectingName.selectorRanges, selectorIndex)
    var names: [String] = []
    var args: [Expression] = []
    while selectorIndex < selectors.count {
      let selector = selectors[selectorIndex]
      if selector.kind != .name && local == nil { return nil }
      if selector.kind == .name {
        names.append(selector.name!)
        let name = names.joined(separator: "!")
        for (index, argument) in selector.args.enumerated() {
          selectionArguments.set(
            argument,
            SelectionArgument(
              operatorName: name, index: args.count + index,
              range: getItem(selectingName.selectorRanges, selectorIndex)))
        }
        args.append(contentsOf: selector.args)
        let definition =
          local != nil
          ? local!.first { getSourceName($0) == name }
          : (lookup(name)
            ?? (selectorIndex < selectors.count - 1 ? getStandardDefinition(name) : nil))
        if let definition { return (definition, name, args, args.count - selector.args.count) }
      }
      selectorIndex += 1
    }
    let end = selectingName.selectorRanges.flatMap { ranges in
      getItem(ranges, selectors.lastIndex { $0.kind == .name } ?? -1)
    }
    try report(
      start.flatMap { start in end.map { withRangeEnd(start, $0.end) } },
      "Unknown operator: `\(names.joined(separator: "!"))'.")
    return nil
  }

  func enterDefinition(_ local: [Definition]?) throws
    -> (definition: Definition, args: [Expression], isOverride: Bool)?
  {
    let found = try findDefinition(local)
    guard let found else {
      isFailed = true
      return nil
    }
    let definition = found.definition
    let arity = records.declaredArities.get(definition) ?? getArity(definition)
    let isLast = selectorIndex == selectors.count - 1
    if found.args.count != arity {
      let range = (getItem(selectingName.argumentRanges, selectorIndex) ?? nil) ?? location.range
      let message =
        "The operator \(resolveSynonym(found.name)) requires \(arity - found.earlier) arguments."
      if !isOperator || !found.args.isEmpty {
        generatedArguments += found.earlier
        applications.append(
          SelectionArguments(
            operatorName: found.name, range: getItem(selectingName.selectorRanges, selectorIndex),
            args: Array(found.args.prefix(found.earlier)), params: getParamArities(definition)))
        try report(range, message)
        return nil
      }
      deferToExpression(range, message)
    }
    generatedArguments += found.args.count
    // TLC evaluates the LAMBDA SANY makes of a whole body selected by !: as the body's Java override.
    let isOverride =
      local == nil
      // Deviation from TLC: TLC passes the arguments of an instance with parameters to the override too, which fails.
      && found.earlier == 0
      && arity > 0
      && selectorIndex == selectors.count - 2
      && selectors[selectorIndex + 1].kind == .colon
      && lookup(found.name) == nil
    if isLast || isOverride { return (definition, found.args, isOverride) }
    let range = definition.location.range
    let isUndefined =
      records.declaredArities.has(definition)
      && range?.module == location.range?.module
      && isBefore(location, definition.location)
    applications.append(
      SelectionArguments(
        operatorName: found.name, range: getItem(selectingName.selectorRanges, selectorIndex),
        args: found.args,
        params: isUndefined ? Array(repeating: 0, count: arity) : getParamArities(definition)))
    if definition.isRecursive, let range, range.module == location.range?.module,
      isBefore(location, range.end)
    {
      try report(
        getItem(selectingName.selectorRanges, selectorIndex),
        "Subexpression of  `\(found.name)' used inside the operator's definition.")
      return nil
    }
    selection.params.append(contentsOf: definition.kind == .operatorDef ? definition.params : [])
    selection.args.append(contentsOf: found.args)
    current = subexpressionGetDefinitionBody(definition)
    entered.append(definition)
    operatorIndex = selectorIndex
    selectorIndex += 1
    return nil
  }

  func followLabels() throws {
    var owner = current
    while selectorIndex < selectors.count && !isFailed {
      let selector = selectors[selectorIndex]
      if selector.kind != .name { return }
      let range = getItem(selectingName.selectorRanges, selectorIndex)
      let found = owner.flatMap { findLabel($0, selector.name!, [], []) }
      let missing = "Cannot find label `\(selector.name!)'."
      if found == nil && isLeftToResolver(selector) {
        isFailed = true
        return
      }
      guard let found else { return try report(range, missing) }
      for application in found.applications { checkNull(application, missing, true, selectorIndex) }
      let params = found.label.params
      if selector.args.count != params.count {
        let message = "Label `\(selector.name!)' used with wrong number of arguments."
        if !isOperator { return try report(range, message) }
        deferToExpression(range, message)
      }
      generatedArguments += selector.args.count
      selection.lets.append(contentsOf: found.lets)
      selection.params.append(contentsOf: params.map { OperatorParam(name: $0, arity: 0) })
      selection.args.append(contentsOf: selector.args)
      applications.append(getExpressionArguments(selector.name!, range, selector.args))
      let next = getItem(selectors, selectorIndex + 1)
      owner = found.label.body
      current = next == nil || next?.kind == .name ? found.label : found.label.body
      selectorIndex += 1
    }
  }

  func selectOperand(_ selector: Selector) throws {
    guard current != nil else { throw createError("Subexpression selection failed", location) }
    if selector.kind == .colon { return }
    let range = getItem(selectingName.selectorRanges, selectorIndex)
    let noOperands =
      "Choosing operand `\(getSelectorName(selector))' of subexpression with no operands."
    checkNull(
      current,
      "Subexpression selection failed, probably due to an error in the selected expression.",
      false, selectorIndex)
    checkNull(current, noOperands, true, selectorIndex)
    if selectionErrors.has(current!) {
      try report(range, noOperands)
      return
    }
    current = enterScopes(current!)
    if current!.kind == .label {
      current = current!.body
      // SANY checks the body of a label it passes against the selector before it.
      checkNull(
        current,
        "An unexpected null node specified by '\(getSelectorName(selectors[selectorIndex - 1]))'.\nThis is probably due to a previous error.",
        false, selectorIndex - 1)
      try selectOperand(selector)
      return
    }
    let nonexistent = "Nonexistent operand specified by `\(getSelectorName(selector))'."
    if current!.kind == .letIn {
      if selector.kind != .operand || getOperandIndex(selector.operand!, 1) != 0 {
        try report(range, "A LET/IN expression has only one operand.")
        return
      }
      selection.lets.append(current!.definitions)
      current = current!.body
      return
    }
    if current!.kind == .lambda
      && (current!.operatorName != nil || records.instanceOperators.has(current!))
    {
      try report(range, "Trying to select subexpression of an operator argument.")
      return
    }
    if current!.kind == .lambda && selector.kind != .bound && selector.kind != .at {
      // Deviation from SANY: SANY names a numbered selector here by its syntax node, N_StructOp; tla-swift names it by its number, as the CLI does.
      let name: String
      if selector.kind == .operand {
        switch selector.operand! {
        case .number(let number): name = String(number)
        case .openTuple: name = "<<"
        case .closeTuple: name = ">>"
        }
      } else {
        name = getSelectorName(selector)
      }
      try report(range, "Cannot use !\(name) to select subexpression of a LAMBDA.")
      return
    }
    if current!.kind == .lambda && selector.kind == .bound
      && selector.args.count != current!.params.count
    {
      try report(
        range,
        "Selector with \(selector.args.count) arguments used for LAMBDA expression taking \(current!.params.count) arguments."
      )
      return
    }
    let binder = getBinder(current!)
    if let binder, selector.kind == .bound || selector.kind == .at {
      if selector.kind == .bound && selector.args.count != binder.names.count {
        try report(
          range,
          "Selector with \(selector.args.count) argument(s) used for quantifier with \(binder.names.count) bound identifier(s)."
        )
        return
      }
      selection.params.append(contentsOf: binder.names.map { OperatorParam(name: $0, arity: 0) })
      if selector.kind == .bound {
        generatedArguments += selector.args.count
        selection.args.append(contentsOf: selector.args)
        applications.append(getExpressionArguments("", range, selector.args))
      }
      current =
        selections.has(current!) && binder.body.kind == .selection
        ? binder.body.expression : binder.body
      return
    }
    if current!.kind == .caseOf {
      let arms: [(condition: Expression?, body: Expression)] =
        current!.arms.map { ($0.condition, $0.body) }
        + (current!.other.map { [(nil, $0)] } ?? [])
      if selectorIndex == selectors.count - 1 {
        try report(range, "Subexpression of CASE must have form !i!j.")
        return
      }
      let arm =
        selector.kind == .operand
        ? getItem(arms, getOperandIndex(selector.operand!, arms.count)) : nil
      guard let arm else {
        try report(range, nonexistent)
        return
      }
      selectorIndex += 1
      let next = selectors[selectorIndex]
      let part = next.kind == .operand ? getOperandIndex(next.operand!, 2) : -1
      let nextRange = getItem(selectingName.selectorRanges, selectorIndex)
      if part == -1 {
        try report(
          nextRange, "Second selector for CASE subexpression must specify  one of two operands.")
        return
      }
      let chosen = part == 0 ? arm.condition : arm.body
      guard let chosen else {
        try report(nextRange, "Selecting OTHER in a CASE statement.")
        return
      }
      current = chosen
      return
    }
    if current!.kind == .except && selector.kind == .operand
      && getOperandIndex(selector.operand!, current!.updates.count + 1) > 0
    {
      try report(range, "Selecting subexpression of an EXCEPT not yet implemented.")
      return
    }
    let instanceArgumentCount =
      current!.kind == .apply
      ? current!.args.filter { records.instanceArguments.has($0) }.count : 0
    let operands =
      binder?.sets ?? getOperands(current!).map { Array($0.dropFirst(instanceArgumentCount)) }
    if operands == nil && current!.kind != .identifier {
      try report(range, "Selecting subexpression of expression that has none.")
      return
    }
    if selector.kind != .operand {
      try report(range, nonexistent)
      return
    }
    let index = getOperandIndex(selector.operand!, operands?.count ?? 0)
    let operand = getItem(operands, index)
    guard let operand else {
      try report(range, nonexistent)
      return
    }
    let arity =
      current!.kind == .apply
      ? (getItem(
        getCalleeParams(current!, findCallee(current!.operatorName!)), instanceArgumentCount + index
      )?.arity ?? 0)
      : 0
    current = arity > 0 ? getOperatorArgument(operand, arity) : operand
  }

  let first = try enterDefinition(nil)
  if isFailed { return reference }
  if let first {
    var applied = selection
    applied.args = first.args
    return try applyDefinition(first.definition, applied, first.isOverride)
  }
  try followLabels()
  while selectorIndex < selectors.count && !isFailed {
    let selector = selectors[selectorIndex]
    if selector.kind == .name {
      while current?.kind == .label { current = current!.body }
      current = current.map(enterScopes)
      if current?.kind != .letIn {
        try report(
          getItem(selectingName.selectorRanges, selectorIndex - 1),
          "A name selector here must be from a LET clause.")
        return reference
      }
      selection.lets.append(current!.definitions)
      let last = try enterDefinition(current!.definitions)
      if isFailed { return reference }
      if let last {
        var applied = selection
        applied.args = selection.args + last.args
        return try applyDefinition(last.definition, applied, last.isOverride)
      }
      try followLabels()
      continue
    }
    if selector.kind == .colon && selectors[selectorIndex - 1].kind != .name {
      try report(
        getItem(selectingName.selectorRanges, selectorIndex - 1),
        "!: should not follow an operand selector.")
      return reference
    }
    if selector.kind == .colon && getItem(selectors, selectorIndex + 1)?.kind != .name
      && (operatorIndex != selectorIndex - 1 || selectorIndex != selectors.count - 1)
    {
      try report(
        getItem(selectingName.selectorRanges, selectorIndex),
        "`!:' can be used only after a name and either at the end after an\noperator name or before an operator name."
      )
      return reference
    }
    if isLeftToResolver(selector) { return reference }
    try selectOperand(selector)
    checkNull(
      current,
      "An unexpected null node specified by '\(getSelectorName(selectors[selectorIndex]))'.\nThis is probably due to a previous error.",
      false, selectorIndex)
    selectorIndex += 1
  }
  if isFailed || isLeftToResolver(nil) { return reference }
  guard let current else { throw createError("Subexpression selection failed", location) }
  if current.kind == .lambda && !isOperator {
    try report(location.range, "Selected operator argument when expression expected.")
    return reference
  }
  let params = selection.params.count
  let args = selection.args.count
  if params != args {
    let message = "Expected \(params) arguments but found \(args)."
    if !isOperator || args > 0 {
      try report(location.range, message)
      return reference
    }
    deferToExpression(location.range, message)
  }
  let frames = entered.flatMap { definition in
    definition.kind == .operatorDef && definition.body !== current
      ? (substitutionFrames.get(definition.body) ?? []) : []
  }
  let framed =
    current.kind == .lambda
    ? withSubstitutionFrames(current.body!, frames + (substitutionFrames.get(current) ?? []))
    : withSubstitutionFrames(current, frames)
  if substitutionFrames.has(framed) {
    records.selectedDefinitions.set(
      framed, SelectedDefinition(definition: entered[0], params: selection.params.map { $0.name }))
  }
  let body: Expression
  if current.kind == .lambda {
    body = current.copy()
    body.body = wrapLets(framed, selection.lets, location)
  } else {
    body = wrapLets(framed, selection.lets, location)
  }
  func share(_ expression: Expression) -> Expression {
    let shared = Expression(
      kind: .selection,
      // SANY's $Nop, which TLC's call stack shows at the reference, wraps only a selection without parameters.
      location: selection.params.isEmpty && body.kind != .lambda
        ? location : getHiddenLocation(location))
    shared.expression = expression
    return shared
  }
  // SANY selects a LAMBDA itself rather than wrapping it in $Nop, so the selection keeps its arity.
  let selected = try createApplication(
    selection,
    body.kind != .lambda
      ? share(body)
      : {
        let copy = body.copy(location: location)
        copy.body = selections.has(current) ? body.body : share(body.body!)
        return copy
      }())
  nullSelections.set(selected, nulls)
  if let expressionError { operatorSelectionErrors.set(selected, expressionError) }
  return selected
}

private func getQualifiedSelectors(
  _ name: String, _ args: [Expression], _ counts: [Int]?, _ lookup: Lookup,
  _ getStandardDefinition: Lookup
) -> [Selector]? {
  if !name.contains("!") { return nil }
  let parts = splitName(name)
  let prefixCount =
    (parts.indices.firstIndex { index in
      let prefix = Array(parts.prefix(index + 1)).joined(separator: "!")
      return (lookup(prefix) ?? (index < parts.count - 1 ? getStandardDefinition(prefix) : nil))
        != nil
    } ?? -1) + 1
  if prefixCount == 0 || prefixCount == parts.count { return nil }
  return getNameSelectors(name, args, counts)
}

nonisolated(unsafe) private let noDefinitions = OrderedSet<ObjectIdentifier>()

private func containsReference(_ expression: Expression) -> Bool {
  expression.kind == .subexpression
    || (expression.kind == .identifier && expression.name!.contains("!"))
    || (expression.kind == .apply && expression.operatorName!.contains("!"))
    || getChildren(expression).contains(where: containsReference)
}

// SANY's SymbolTable#addSymbol never rebinds a name, so a local definition whose name is taken stays out of scope.
private func createLocalScope(_ outer: @escaping Lookup, _ isOuterBound: @escaping (String) -> Bool)
  -> (
    lookup: Lookup, isBound: (String) -> Bool, bind: (DefineItem) -> Void,
    isDefined: (String) -> Bool
  )
{
  let defined = OrderedMap<String, Definition>()
  let instanceNames = OrderedSet<String>()
  let lookup: Lookup = { name in defined.get(name) ?? outer(name) }
  let isBound = { (name: String) in instanceNames.has(name) || isOuterBound(name) }
  let bind = { (item: DefineItem) in
    switch item {
    case .instance(let instance):
      if let name = instance.name { instanceNames.add(name) }
      return
    case .definition(let definition):
      if lookup(definition.name) == nil && !isBound(definition.name) {
        defined.set(definition.name, definition)
      }
    }
  }
  return (lookup, isBound, bind, { name in defined.has(name) })
}

private func addBound(_ isBound: @escaping (String) -> Bool, _ names: [String]) -> (String) -> Bool
{
  names.isEmpty ? isBound : { name in names.contains(name) || isBound(name) }
}

private func getNewNames(_ statement: TheoremStatement) -> [String] {
  if case .assumeProve(let assumeProve) = statement {
    return assumeProve.assumptions.flatMap { assumption in
      if case .newSymbol(let symbol) = assumption { return [symbol.name] }
      return []
    }
  }
  return []
}

private func getPickedNames(_ body: StepBody) -> [String] {
  body.names + getBoundNames(body.bounds)
}

private func resolveSubexpressions(
  _ expression: Expression, _ lookup: @escaping Lookup, _ getStandardDefinition: Lookup,
  _ records: SubexpressionRecords, _ isGoal: (String) -> Bool,
  _ isBound: @escaping (String) -> Bool,
  _ isOperator: Bool = false
) throws -> Expression {
  if !containsReference(expression) { return expression }
  if expression.kind == .letIn {
    if let recursive = expression.recursive {
      setDeclaredArities(recursive, expression.definitions, records)
    }
    let scope = createLocalScope(lookup, isBound)
    for definition in try ArraySort.sort(
      expression.definitions.filter { !isInstantiated($0) }.map(DefineItem.definition)
        + (expression.instances ?? []).map(DefineItem.instance),
      { left, right in
        let leftLocation: SourceLocation
        switch left {
        case .definition(let definition): leftLocation = definition.location
        case .instance(let instance): leftLocation = instance.location
        }
        let rightLocation: SourceLocation
        switch right {
        case .definition(let definition): rightLocation = definition.location
        case .instance(let instance): rightLocation = instance.location
        }
        return compareLocations(leftLocation, rightLocation)
      })
    {
      scope.bind(definition)
    }
    for definition in expression.definitions.filter(isInstantiated) {
      scope.bind(.definition(definition))
    }
    let resolved = OrderedMap<ObjectIdentifier, Definition>()
    let local: Lookup = { name in
      let definition = scope.lookup(name)
      return definition.map { resolved.get(ObjectIdentifier($0)) ?? $0 }
    }
    func isLocalGoal(_ name: String) -> Bool { !scope.isDefined(name) && isGoal(name) }
    let definitions = try expression.definitions.map { definition in
      let result = try resolveDefinition(
        definition,
        { child, bound in
          try resolveSubexpressions(
            child, local, getStandardDefinition, records, isLocalGoal,
            addBound(scope.isBound, bound))
        },
        records)
      resolved.set(ObjectIdentifier(definition), result)
      return result
    }
    let mapped = expression.copy()
    mapped.definitions = definitions
    mapped.body = try resolveSubexpressions(
      expression.body!, local, getStandardDefinition, records, isLocalGoal, scope.isBound)
    if let instances = mapped.instances {
      let copy = mapped.copy()
      copy.instances = try instances.map { instance in
        try resolveInstance(
          instance, local, getStandardDefinition, records, isLocalGoal, scope.isBound)
      }
      return copy
    }
    return mapped
  }
  func resolveArguments(_ args: [Expression], _ params: [OperatorParam]?) throws -> [Expression] {
    try args.enumerated().map { index, argument in
      try resolveSubexpressions(
        argument, lookup, getStandardDefinition, records, isGoal, isBound,
        params != nil && getItem(params, index)?.arity != 0)
    }
  }
  func getSelectorParams(_ selectors: [Selector], _ isLast: Bool) -> [OperatorParam]? {
    let name =
      selectors.allSatisfy { $0.kind == .name }
      ? selectors.map(getSelectorName).joined(separator: "!") : nil
    let callee = name.flatMap { lookup($0) ?? (isLast ? nil : getStandardDefinition($0)) }
    return callee?.kind == .operatorDef ? callee!.params : nil
  }
  let rebuilt: Expression
  if expression.kind == .apply {
    rebuilt = expression.copy()
    rebuilt.args = try resolveArguments(
      expression.args, getCalleeParams(expression, lookup(expression.operatorName!)))
  } else if expression.kind == .subexpression {
    rebuilt = expression.copy()
    rebuilt.selectors = try expression.selectors.enumerated().map { index, selector in
      if selector.kind == .name || selector.kind == .bound {
        var copy = selector
        copy.args = try resolveArguments(
          selector.args,
          getSelectorParams(
            Array(expression.selectors.prefix(index + 1)), index == expression.selectors.count - 1))
        return copy
      }
      return selector
    }
  } else {
    rebuilt = try mapChildren(expression) { child, bound in
      try resolveSubexpressions(
        child, lookup, getStandardDefinition, records, isGoal, addBound(isBound, bound))
    }
  }
  let children = getChildren(expression)
  let mapped =
    getChildren(rebuilt).enumerated().allSatisfy { index, child in
      child === getItem(children, index)
    }
    ? expression : rebuilt
  let selectors: [Selector]?
  if mapped.kind == .subexpression {
    selectors = mapped.selectors
  } else if mapped.kind == .identifier {
    selectors = getQualifiedSelectors(mapped.name!, [], nil, lookup, getStandardDefinition)
  } else if mapped.kind == .apply {
    selectors = getQualifiedSelectors(
      mapped.operatorName!, mapped.args, mapped.argumentCounts, lookup, getStandardDefinition)
  } else {
    selectors = nil
  }
  let first = getItem(selectors, 0)
  func setGeneratedArguments(_ count: Int) {
    generatedArgumentCounts.set(expression, count)
    generatedArgumentCounts.set(mapped, count)
  }
  guard let selectors else {
    if mapped.kind == .apply && mapped.operatorName!.contains("!")
      && lookup(mapped.operatorName!) == nil
    {
      setGeneratedArguments(0)
    }
    return mapped
  }
  let nameCount = selectors.firstIndex { $0.kind != .name } ?? -1
  let names = Array(selectors.prefix(nameCount == -1 ? selectors.count : nameCount))
  let isQualified = names.indices.contains { index in
    index > 0
      && lookup(Array(names.prefix(index + 1)).map(getSelectorName).joined(separator: "!")) != nil
  }
  if first?.kind == .name && isGoal(first!.name!) && !isQualified { return mapped }
  if first?.kind == .name && getItem(selectors, 1)?.kind != .name
    && lookup(first!.name!) == nil && getStandardDefinition(first!.name!) == nil
  {
    setGeneratedArguments(0)
    return mapped
  }
  let selected = try selectSubexpression(
    selectors, lookup, getStandardDefinition, records, mapped, isOperator)
  let generated = generatedArgumentCounts.get(mapped)
  if let generated { setGeneratedArguments(generated) }
  let parenthesized = parenthesizedRanges.get(expression)
  if let parenthesized, selected !== mapped { parenthesizedRanges.set(selected, parenthesized) }
  if selected !== mapped { selections.set(selected, mapped) }
  return selected
}

private func resolveInstance(
  _ instance: Instance, _ lookup: @escaping Lookup, _ getStandardDefinition: Lookup,
  _ records: SubexpressionRecords, _ isGoal: (String) -> Bool, _ isBound: @escaping (String) -> Bool
) throws -> Instance {
  let substitutions = try instance.substitutions.map { substitution in
    var resolved = substitution
    resolved.expression = try resolveSubexpressions(
      substitution.expression, lookup, getStandardDefinition, records, isGoal, isBound, true)
    return resolved
  }
  if substitutions.enumerated().allSatisfy({ index, substitution in
    substitution.expression === instance.substitutions[index].expression
  }) {
    return instance
  }
  let resolved = Instance(
    name: instance.name, params: instance.params, module: instance.module,
    substitutions: substitutions, isLocal: instance.isLocal, location: instance.location,
    instanceRange: instance.instanceRange)
  resolved.definitionRange = instance.definitionRange
  resolved.head = instance.head
  records.instanceReferences.set(resolved, records.instanceReferences.get(instance) ?? instance)
  return resolved
}

func resolveInstanceSubexpressions(
  _ instance: Instance, _ lookup: @escaping Lookup, _ records: SubexpressionRecords
) throws -> Instance {
  try resolveInstance(instance, lookup, { _ in nil }, records, { _ in false }, { _ in false })
}

func createModuleSubexpressions(
  _ module: Module, _ expand: ((Expression, Lookup) throws -> Expression)?,
  _ getAvailable: @escaping Lookup, _ getStandardDefinition: @escaping Lookup,
  _ records: SubexpressionRecords, _ isBoundBefore: @escaping (String, SourceLocation) -> Bool
) throws -> (
  getAssumeProve: (String) -> Expression?,
  getDefinitionsBefore: (SourceLocation) throws -> Lookup,
  resolve: (OrderedSet<ObjectIdentifier>) throws -> Module
) {
  func createLookup(_ definitions: [Definition]) -> Lookup {
    let byName = OrderedMap<String, Definition>(
      definitions.reversed().map { (key: $0.name, value: $0) })
    return { name in
      let definition = byName.get(name)
      return definition.flatMap { !isBoundBefore(name, $0.location) ? $0 : nil }
    }
  }
  let goals = OrderedSet<String>(
    module.theorems.flatMap { theorem -> [String] in
      if let name = theorem.name, case .assumeProve = theorem.statement,
        !isBoundBefore(name, theorem.location)
      {
        return [name]
      }
      return []
    })
  let clauses = module.theorems.flatMap { theorem -> [Definition] in
    let statement = theorem.statement
    guard let name = theorem.name, case .assumeProve(let assumeProve) = statement else { return [] }
    return [
      Definition(
        kind: .operatorDef, name: name, body: getAssumeProveExpression(assumeProve), isLocal: true,
        isRecursive: false, location: theorem.location)
    ]
  }
  let own = OrderedSet<ObjectIdentifier>((module.definitions + clauses).map(ObjectIdentifier.init))
  let declarations = getRecursiveDeclarations(module)
  setDeclaredArities(declarations, module.definitions, records)
  let recursive = OrderedMap<String, SourceLocation>()
  for declaration in declarations { recursive.set(declaration.name, declaration.location) }
  func isDeclaredBefore(_ definition: Definition, _ location: SourceLocation) -> Bool {
    let declared = recursive.get(definition.name)
    return isBefore(definition.location, location)
      || (definition.isRecursive && declared != nil && isBefore(declared!, location))
  }
  let resolvedDefinitions = OrderedMap<ObjectIdentifier, Definition>()
  func getVisibleLookup(_ lookup: @escaping Lookup, _ location: SourceLocation) -> Lookup {
    { name in
      let definition = lookup(name)
      guard let definition,
        !(own.has(ObjectIdentifier(definition)) && !isDeclaredBefore(definition, location))
      else { return nil }
      return resolvedDefinitions.get(ObjectIdentifier(definition)) ?? definition
    }
  }
  func getExpanded(_ expression: Expression, _ lookup: @escaping Lookup) throws -> Expression {
    try expand.map { try $0(expression, lookup) } ?? expression
  }
  let ordered = try ArraySort.sort(
    module.definitions.map { (definition: $0, isClause: false) }
      + clauses.map { (definition: $0, isClause: true) },
    { left, right in compareLocations(left.definition.location, right.definition.location) })
  let getOwnDefinition = createLookup(module.definitions)
  let getModuleDefinition = createLookup(ordered.map { $0.definition })
  let proofLookup: Lookup = { name in
    // SANY's Generator#selectorToNode stops at a theorem's name, so no name it prefixes is reachable.
    if name.contains("!") && goals.has(splitName(name)[0]) { return nil }
    let definition = getOwnDefinition(name) ?? getAvailable(name)
    return definition?.kind == .operatorDef && getAssumeProveBody(definition!.body) != nil
      ? nil : definition
  }
  let definitionLookup: Lookup = { name in getModuleDefinition(name) ?? getAvailable(name) }
  func resolve(_ expression: Expression, _ location: SourceLocation, _ bound: [String]) throws
    -> Expression
  {
    try resolveSubexpressions(
      expression, getVisibleLookup(definitionLookup, location), getStandardDefinition, records,
      { _ in false }, addBound({ name in isBoundBefore(name, location) }, bound))
  }
  func createProofResolver(_ lookup: @escaping Lookup, _ isBound: @escaping (String) -> Bool) -> (
    lookup: Lookup,
    isBound: (String) -> Bool,
    isProofGoal: (String) -> Bool,
    resolveBound: (Expression, [String]) throws -> Expression,
    resolveInProof: (Expression) throws -> Expression,
    resolveFacts: ([Fact], AnyObject) throws -> [Fact],
    resolveDefs: ([Fact]) throws -> [Fact],
    resolveStatement: (TheoremStatement) throws -> TheoremStatement,
    resolveStep: (StepBody) throws -> StepBody,
    resolveProof: (Proof?) throws -> Proof?
  ) {
    func isProofGoal(_ name: String) -> Bool { goals.has(name) || lookup(name) == nil }
    func resolveBound(_ expression: Expression, _ bound: [String]) throws -> Expression {
      try resolveSubexpressions(
        expression, lookup, getStandardDefinition, records, isProofGoal, addBound(isBound, bound))
    }
    func resolveInProof(_ expression: Expression) throws -> Expression {
      try resolveBound(expression, [])
    }
    func resolveFacts(_ facts: [Fact], _ owner: AnyObject) throws -> [Fact] {
      let resolved = try facts.map { fact -> Fact in
        switch fact {
        case .moduleFact: return fact
        case .expression(let expression): return .expression(try resolveInProof(expression))
        }
      }
      factReferences.set(owner, facts)
      return resolved
    }
    func resolveDefs(_ defs: [Fact]) throws -> [Fact] {
      try defs.map { def in
        switch def {
        case .moduleFact: return def
        case .expression(let expression):
          return .expression(
            try resolveSubexpressions(
              expression, lookup, getStandardDefinition, records, isProofGoal, isBound, true))
        }
      }
    }
    func resolveBounds(_ bounds: [Bound]) throws -> [Bound] {
      try bounds.map { bound in
        Bound(pattern: bound.pattern, set: try resolveInProof(bound.set))
      }
    }
    func resolveStatement(_ statement: TheoremStatement) throws -> TheoremStatement {
      let assumeProve: AssumeProve
      switch statement {
      case .expression(let expression): return .expression(try resolveInProof(expression))
      case .assumeProve(let value): assumeProve = value
      }
      var names: [String] = []
      let assumptions = try assumeProve.assumptions.map { assumption -> AssumeProveItem in
        let input: TheoremStatement
        switch assumption {
        case .expression(let expression): input = .expression(expression)
        case .assumeProve(let value): input = .assumeProve(value)
        case .newSymbol(let symbol):
          let resolved = NewSymbol(
            name: symbol.name, arity: symbol.arity, level: symbol.level,
            set: try symbol.set.map { try resolveBound($0, names) }, nameRange: symbol.nameRange,
            location: symbol.location)
          names = names + [symbol.name]
          return .newSymbol(resolved)
        }
        switch try createProofResolver(lookup, addBound(isBound, names)).resolveStatement(input) {
        case .expression(let expression): return .expression(expression)
        case .assumeProve(let value): return .assumeProve(value)
        }
      }
      return .assumeProve(
        AssumeProve(
          label: assumeProve.label, isBoxed: assumeProve.isBoxed,
          isProveBoxed: assumeProve.isProveBoxed,
          assumptions: assumptions, conclusion: try resolveBound(assumeProve.conclusion, names),
          location: assumeProve.location))
    }
    func resolveStep(_ body: StepBody) throws -> StepBody {
      let resolved = StepBody(kind: body.kind)
      resolved.useOrHide = body.useOrHide
      resolved.instance = body.instance
      resolved.definitions = body.definitions
      resolved.expression = body.expression
      resolved.names = body.names
      resolved.nameRanges = body.nameRanges
      resolved.bounds = body.bounds
      resolved.expressions = body.expressions
      resolved.body = body.body
      resolved.isSuffices = body.isSuffices
      resolved.statement = body.statement
      switch body.kind {
      case .useOrHide:
        let use = body.useOrHide!
        let copy = UseOrHide(
          kind: use.kind, isOnly: use.isOnly, facts: use.facts, defs: use.defs,
          keyword: use.keyword,
          location: use.location)
        copy.defErrors = use.defErrors
        copy.facts = try resolveFacts(use.facts, copy)
        copy.defs = try resolveDefs(use.defs)
        resolved.useOrHide = copy
        return resolved
      case .instance:
        let instance = try resolveInstance(
          body.instance!, lookup, getStandardDefinition, records, isProofGoal, isBound)
        resolved.instance = instance
        return instance === body.instance ? body : resolved
      case .define:
        let scope = createLocalScope(lookup, isBound)
        let local = createProofResolver(scope.lookup, scope.isBound)
        resolved.definitions = try body.definitions.map { definition in
          let result: DefineItem
          switch definition {
          case .instance(let instance):
            result = .instance(
              try resolveInstance(
                instance, local.lookup, getStandardDefinition, records, local.isProofGoal,
                local.isBound))
          case .definition(let definition):
            result = .definition(try resolveDefinition(definition, local.resolveBound, records))
          }
          scope.bind(result)
          return result
        }
        return resolved
      case .have, .caseOf:
        resolved.expression = try resolveInProof(body.expression!)
        return resolved
      case .witness:
        resolved.expressions = try body.expressions.map(resolveInProof)
        return resolved
      case .take:
        resolved.bounds = try resolveBounds(body.bounds)
        return resolved
      case .pick:
        resolved.bounds = try resolveBounds(body.bounds)
        resolved.body = try resolveBound(body.body!, getPickedNames(body))
        return resolved
      case .assertion:
        resolved.statement = try resolveStatement(body.statement!)
        return resolved
      default:
        return body
      }
    }
    func resolveProof(_ proof: Proof?) throws -> Proof? {
      if let proof, proof.kind == .by {
        let resolved = Proof(kind: proof.kind, location: proof.location)
        resolved.keyword = proof.keyword
        resolved.isOnly = proof.isOnly
        resolved.facts = try resolveFacts(proof.facts, resolved)
        resolved.defs = try resolveDefs(proof.defs)
        resolved.defErrors = proof.defErrors
        resolved.level = proof.level
        resolved.steps = proof.steps
        return resolved
      }
      guard let proof, proof.kind == .steps else { return proof }
      let statements = OrderedMap<String, Definition>()
      var resolver = createProofResolver({ name in statements.get(name) ?? lookup(name) }, isBound)
      let resolved = Proof(kind: proof.kind, location: proof.location)
      resolved.keyword = proof.keyword
      resolved.isOnly = proof.isOnly
      resolved.facts = proof.facts
      resolved.defs = proof.defs
      resolved.defErrors = proof.defErrors
      resolved.level = proof.level
      resolved.steps = try proof.steps.map { step in
        let body = try resolver.resolveStep(step.body)
        if let name = step.name, body.kind == .assertion, !body.isSuffices,
          case .expression(let statement) = body.statement!, !containsReference(statement)
        {
          statements.set(
            name,
            Definition(
              kind: .operatorDef, name: name, body: statement, isLocal: true, isRecursive: false,
              location: step.location))
        }
        let proofResolver =
          body.kind == .assertion && !body.isSuffices
          ? createProofResolver(
            resolver.lookup, addBound(resolver.isBound, getNewNames(body.statement!)))
          : resolver
        let resolved = ProofStep(
          name: step.name, token: step.token, body: body, head: step.head,
          statement: step.statement,
          proof: try proofResolver.resolveProof(step.proof), location: step.location)
        if resolved.body.kind == .define {
          let scope = createLocalScope(resolver.lookup, resolver.isBound)
          for definition in resolved.body.definitions { scope.bind(definition) }
          resolver = createProofResolver(scope.lookup, scope.isBound)
        }
        let names =
          body.kind == .take || body.kind == .pick
          ? getPickedNames(body)
          : (body.kind == .assertion && body.isSuffices ? getNewNames(body.statement!) : [])
        if !names.isEmpty {
          resolver = createProofResolver(resolver.lookup, addBound(resolver.isBound, names))
        }
        return resolved
      }
      return resolved
    }
    return (
      lookup, isBound, isProofGoal, resolveBound, resolveInProof, resolveFacts, resolveDefs,
      resolveStatement, resolveStep, resolveProof
    )
  }
  func createModuleProofResolver(_ location: SourceLocation, _ bound: [String]) -> (
    lookup: Lookup,
    isBound: (String) -> Bool,
    isProofGoal: (String) -> Bool,
    resolveBound: (Expression, [String]) throws -> Expression,
    resolveInProof: (Expression) throws -> Expression,
    resolveFacts: ([Fact], AnyObject) throws -> [Fact],
    resolveDefs: ([Fact]) throws -> [Fact],
    resolveStatement: (TheoremStatement) throws -> TheoremStatement,
    resolveStep: (StepBody) throws -> StepBody,
    resolveProof: (Proof?) throws -> Proof?
  ) {
    createProofResolver(
      getVisibleLookup(proofLookup, location),
      addBound({ name in isBoundBefore(name, location) }, bound))
  }
  func isMapped(_ expression: Expression) -> Bool {
    containsReference(expression) || (expand != nil && hasLetInstance(expression))
  }
  var resolvedCount = 0
  func resolveDefinitionsBefore(
    _ location: SourceLocation?, _ plain: OrderedSet<ObjectIdentifier> = noDefinitions
  )
    throws
  {
    while resolvedCount < ordered.count {
      let entry = ordered[resolvedCount]
      let definition = entry.definition
      if let location, !isBefore(definition.location, location) { return }
      if plain.has(ObjectIdentifier(definition))
        || !getDefinitionExpressions(definition).contains(where: isMapped)
      {
        resolvedCount += 1
        continue
      }
      resolvedDefinitions.set(
        ObjectIdentifier(definition),
        try resolveDefinition(
          definition,
          { expression, bound in
            try resolve(
              entry.isClause
                ? expression
                : getExpanded(expression, getVisibleLookup(definitionLookup, definition.location)),
              definition.location, bound)
          },
          records))
      resolvedCount += 1
    }
  }
  return (
    getAssumeProve: { name in
      let clause = clauses.first { $0.name == name }
      return clause.map { (resolvedDefinitions.get(ObjectIdentifier($0)) ?? $0).body }
    },
    getDefinitionsBefore: { location in
      try resolveDefinitionsBefore(location)
      return { name in
        let definition = getModuleDefinition(name)
        return definition.flatMap {
          isBefore($0.location, location)
            ? (resolvedDefinitions.get(ObjectIdentifier($0)) ?? $0) : nil
        }
      }
    },
    resolve: { plain in
      try resolveDefinitionsBefore(nil, plain)
      if resolvedDefinitions.size == 0
        && module.theorems.isEmpty && module.uses.isEmpty
        && !module.assumptions.contains(where: { isMapped($0.expression) })
      {
        return module
      }
      func getSharedBody(_ statement: TheoremStatement) -> Expression? {
        let definition = module.definitions.first { candidate in
          if case .expression(let expression) = statement { return candidate.body === expression }
          return false
        }
        return definition.map { (resolvedDefinitions.get(ObjectIdentifier($0)) ?? $0).body }
      }
      let assumptions = OrderedMap<ObjectIdentifier, Assumption>(
        try module.assumptions.map { assumption in
          let shared = getSharedBody(.expression(assumption.expression))
          if let shared {
            return (
              key: ObjectIdentifier(assumption),
              value: Assumption(
                name: assumption.name, expression: shared, isAxiom: assumption.isAxiom,
                location: assumption.location)
            )
          }
          return (
            key: ObjectIdentifier(assumption),
            value: isMapped(assumption.expression)
              ? Assumption(
                name: assumption.name,
                expression: try resolve(
                  getExpanded(
                    assumption.expression, getVisibleLookup(definitionLookup, assumption.location)),
                  assumption.location, []),
                isAxiom: assumption.isAxiom, location: assumption.location)
              : assumption
          )
        })
      let theorems = OrderedMap<ObjectIdentifier, Theorem>(
        try module.theorems.map { theorem in
          let resolver = createModuleProofResolver(theorem.location, [])
          let statement = theorem.statement
          let resolved: TheoremStatement
          if let shared = getSharedBody(statement) {
            resolved = .expression(shared)
          } else {
            switch statement {
            case .assumeProve: resolved = try resolver.resolveStatement(statement)
            case .expression(let expression):
              resolved = try resolver.resolveStatement(
                .expression(
                  getExpanded(expression, getVisibleLookup(proofLookup, theorem.location))))
            }
          }
          return (
            key: ObjectIdentifier(theorem),
            value: Theorem(
              name: theorem.name, statement: resolved,
              proof: try theorem.proof.flatMap { proof in
                try createModuleProofResolver(proof.location, getNewNames(statement)).resolveProof(
                  proof)
              },
              location: theorem.location)
          )
        })
      let resolved = Module(name: module.name, location: module.location)
      resolved.modules = module.modules
      resolved.extends = module.extends
      resolved.extendsRanges = module.extendsRanges
      resolved.constants = module.constants
      resolved.variables = module.variables
      resolved.instances = module.instances
      resolved.hasRecursiveLet = module.hasRecursiveLet
      resolved.recordFields = module.recordFields
      resolved.units = module.units.map { unit in
        var definition = unit.definition
        var assumption = unit.assumption
        var theorem = unit.theorem
        if unit.kind == .definition {
          definition = resolvedDefinitions.get(ObjectIdentifier(unit.definition!))
          if definition == nil { return unit }
        } else if unit.kind == .assumption {
          assumption = assumptions.get(ObjectIdentifier(unit.assumption!)) ?? unit.assumption
        } else if unit.kind == .theorem {
          theorem = theorems.get(ObjectIdentifier(unit.theorem!)) ?? unit.theorem
        } else {
          return unit
        }
        let copy = ModuleUnit(kind: unit.kind, location: unit.location)
        copy.declarations = unit.declarations
        copy.definition = definition
        copy.instance = unit.instance
        copy.assumption = assumption
        copy.theorem = theorem
        copy.use = unit.use
        copy.module = unit.module
        return copy
      }
      resolved.definitions = module.definitions.map {
        resolvedDefinitions.get(ObjectIdentifier($0)) ?? $0
      }
      resolved.assumptions = assumptions.entries.map { $0.value }
      resolved.theorems = theorems.entries.map { $0.value }
      resolved.uses = try module.uses.map { use in
        let resolver = createModuleProofResolver(use.location, [])
        let resolved = UseOrHide(
          kind: use.kind, isOnly: use.isOnly, facts: use.facts, defs: use.defs,
          keyword: use.keyword,
          location: use.location)
        resolved.defErrors = use.defErrors
        resolved.facts = try resolver.resolveFacts(use.facts, resolved)
        resolved.defs = try resolver.resolveDefs(use.defs)
        return resolved
      }
      return resolved
    }
  )
}
