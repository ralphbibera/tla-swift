/// tla-ts src/sany/generator-expressions.ts, lines 565-1036

func generateExpression(_ generation: ModuleGeneration, _ expression: Expression) throws -> ExprNode
{
  let location = getLocation(generation.file, expression)
  switch expression.kind {
  case .number:
    return .numeral(
      NumeralNode(
        fields: createLevelFields(generation.getId()),
        value: getNumeralDigits(expression.text ?? getNumberText(expression.value)),
        location: location))
  case .decimal:
    return try generateDecimal(generation, expression, location)
  case .string:
    return createString(generation, expression.stringValue!, location)
  case .identifier:
    let node = try generateSelectorExpression(generation, expression)
    try checkRecursion(generation, .opAppl(node))
    return .opAppl(node)
  case .apply:
    return try generateApply(generation, expression, location)
  case .bracket:
    generation.addError(
      .location(
        getTokenLocation(
          generation.file, getExpressionSpan(generation.file, expression).start)),
      "Unsupported expression type `['.")
    let node = try createNullNode(generation)
    node.nullKind = .absent
    return .opAppl(node)
  case .operatorReference, .lambda:
    return try generateOperatorReference(generation, expression, location)
  case .and, .or:
    return try generateJunction(generation, expression)
  case .prime:
    return .opAppl(
      try applyBuiltin(
        generation,
        "'",
        [try generateExpression(generation, expression.expression!).asExprOrOpArgNode],
        location))
  case .unchanged:
    return .opAppl(
      try applyBuiltin(
        generation,
        "UNCHANGED",
        [try generateExpression(generation, expression.expression!).asExprOrOpArgNode],
        location))
  case .enabled:
    return .opAppl(
      try applyBuiltin(
        generation,
        "ENABLED",
        [try generateExpression(generation, expression.expression!).asExprOrOpArgNode],
        location))
  case .always:
    return .opAppl(
      try applyBuiltin(
        generation,
        "[]",
        [try generateExpression(generation, expression.expression!).asExprOrOpArgNode],
        location))
  case .eventually:
    return .opAppl(
      try applyBuiltin(
        generation,
        "<>",
        [try generateExpression(generation, expression.expression!).asExprOrOpArgNode],
        location))
  case .ifThenElse:
    return try generateIf(generation, expression, location)
  case .caseOf:
    return .opAppl(try generateCase(generation, expression))
  case .letIn:
    return .letIn(try generation.generateLet(expression))
  case .forall, .exists:
    return .opAppl(
      try generateBoundApplication(
        generation,
        expression.kind == .forall ? "$BoundedForall" : "$BoundedExists",
        expression.bounds,
        getExpressionSpan(generation.file, expression).start,
        expression.body!,
        location))
  case .unboundedQuantifier:
    return try generateUnboundedQuantifier(generation, expression, location)
  case .choose:
    return .opAppl(try generateChoose(generation, expression))
  case .setEnumeration:
    var operands: [ExprOrOpArgNode?] = []
    for element in expression.elements {
      operands.append(try generateExpression(generation, element).asExprOrOpArgNode)
    }
    return .opAppl(try applyBuiltin(generation, "$SetEnumerate", operands, location))
  case .tuple:
    var operands: [ExprOrOpArgNode?] = []
    for element in expression.elements {
      operands.append(try generateExpression(generation, element).asExprOrOpArgNode)
    }
    return .opAppl(try applyBuiltin(generation, "$Tuple", operands, location))
  case .setFilter:
    return try generateSetFilter(generation, expression, location)
  case .setMap:
    return .opAppl(
      try generateBoundApplication(
        generation,
        "$SetOfAll",
        expression.bounds,
        getExpressionSpan(generation.file, expression.expression!).end + 1,
        expression.expression!,
        location))
  case .functionConstruction:
    return .opAppl(
      try generateBoundApplication(
        generation,
        "$FcnConstructor",
        expression.bounds,
        getExpressionSpan(generation.file, expression).start,
        expression.body!,
        location))
  case .functionSet:
    return try generateFunctionSet(generation, expression, location)
  case .record:
    return .opAppl(try generateRecordFields(generation, "$RcdConstructor", expression))
  case .recordSet:
    return .opAppl(try generateRecordFields(generation, "$SetOfRcds", expression))
  case .except:
    return .opAppl(try generateExcept(generation, expression))
  case .enabledVariable:
    throw TlaSyntaxError("Expected an expression")
  case .exceptAt:
    return try generateExceptAt(generation, expression, location)
  case .functionApplication:
    return try generateFunctionApplication(generation, expression, location)
  case .fieldAccess:
    return try generateFieldAccess(generation, expression, location)
  case .product:
    var operands: [ExprOrOpArgNode?] = []
    for factor in expression.factors {
      operands.append(try generateExpression(generation, factor).asExprOrOpArgNode)
    }
    return .opAppl(try applyBuiltin(generation, "$CartesianProd", operands, location))
  case .boxAction, .angleAction:
    return try generateBoxAction(generation, expression, location)
  case .weakFairness, .strongFairness:
    return try generateWeakFairness(generation, expression, location)
  case .label:
    return try generateLabelExpression(generation, expression, location)
  case .subexpression:
    return .opAppl(try generateSelectorExpression(generation, expression))
  case .selection:
    return try generateExpression(generation, expression.expression!)
  }
}

private func generateDecimal(
  _ generation: ModuleGeneration, _ expression: Expression, _ location: SanyLocation
) throws -> ExprNode {
  let parts = expression.text!.split(separator: ".", omittingEmptySubsequences: false).map(
    String.init)
  let integralPart = parts[0]
  let fractionalPart = parts[1]
  let digits = integralPart + fractionalPart
  var mantissaValue = BigInteger(0)
  for character in digits {
    mantissaValue = mantissaValue.multiplied(by: 10).adding(
      BigInteger(character.wholeNumberValue ?? 0))
  }
  let isLong = mantissaValue <= BigInteger(Int.max)
  var mantissa = digits
  while mantissa.count > 1 && mantissa.first == "0" { mantissa.removeFirst() }
  if mantissa.isEmpty { mantissa = "0" }
  return .decimal(
    DecimalNode(
      fields: createLevelFields(generation.getId()),
      mantissa: mantissa,
      exponent: isLong
        ? String(-fractionalPart.utf16.count) : String(fractionalPart.utf16.count),
      integralPart: integralPart,
      fractionalPart: fractionalPart,
      location: location))
}

private func generateApply(
  _ generation: ModuleGeneration, _ expression: Expression, _ location: SanyLocation
) throws -> ExprNode {
  if let unresolved = try getUnresolvedOperator(generation, expression) {
    generation.addError(
      .location(getTokenLocation(generation.file, unresolved.index)),
      "Could not find declaration or definition of symbol '\(unresolved.name)'.")
    generation.addError(
      .location(location),
      "Couldn't resolve \(unresolved.fixity) operator symbol `\(unresolved.name)'.")
    let node = try createNullNode(generation)
    node.nullKind = .absent
    return .opAppl(node)
  }
  let node = try generateSelectorExpression(generation, expression)
  if isSelector(expression.operatorName!) || isIdentifier(expression.operatorName!) {
    try checkRecursion(generation, .opAppl(node))
  }
  return .opAppl(node)
}

private func generateOperatorReference(
  _ generation: ModuleGeneration, _ expression: Expression, _ location: SanyLocation
) throws -> ExprNode {
  let token = generation.file.tokens[getExpressionSpan(generation.file, expression).start]
  let name = expression.operatorName ?? token.text
  // Deviation from SANY: Generator#generateExpression names its internal node kind here, where tla-ts words it as for a name.
  let symbol = resolveSymbol(generation.contexts, resolveSynonym(name))
  if token.text == "LAMBDA" {
    generation.addError(
      .location(location), "LAMBDA expression used where an expression is required.")
  } else if symbol == nil {
    generation.addError(
      .location(location),
      "Could not find declaration or definition of symbol '\(token.spelling ?? name)'.")
  } else {
    generation.addError(
      .location(location),
      "The operator \(resolveSynonym(name)) requires \(getSymbolArity(symbol!)) arguments.")
  }
  let node = try createNullNode(generation)
  node.nullKind = .absent
  return .opAppl(node)
}

private func generateIf(
  _ generation: ModuleGeneration, _ expression: Expression, _ location: SanyLocation
) throws -> ExprNode {
  return .opAppl(
    try applyBuiltin(
      generation,
      "$IfThenElse",
      [
        try generateExpression(generation, expression.condition!).asExprOrOpArgNode,
        try generateExpression(generation, expression.consequent!).asExprOrOpArgNode,
        try generateExpression(generation, expression.alternative!).asExprOrOpArgNode,
      ],
      location))
}

private func generateUnboundedQuantifier(
  _ generation: ModuleGeneration, _ expression: Expression, _ location: SanyLocation
) throws -> ExprNode {
  let span = getExpressionSpan(generation.file, expression)
  let bodySpan = getExpressionSpan(generation.file, expression.body!)
  let indexes = findNameTokens(generation.file, span.start, bodySpan.start, expression.names!)
  let name =
    expression.isTemporal == true
    ? (expression.quantifier == .forall ? "$TemporalForall" : "$TemporalExists")
    : (expression.quantifier == .forall ? "$UnboundedForall" : "$UnboundedExists")
  return try withContext(generation, createContext()) {
    var params: [FormalParamNode] = []
    for (index, paramName) in expression.names!.enumerated() {
      params.append(
        createFormalParam(
          generation,
          paramName,
          0,
          getTokenLocation(generation.file, getItem(indexes, index)!),
          true))
    }
    let body = try generateWithParams(generation, params, expression.body!)
    return .opAppl(
      try applyBuiltin(
        generation, name, [body.asExprOrOpArgNode], location,
        OpApplBinding(unbounded: params)))
  }
}

private func generateSetFilter(
  _ generation: ModuleGeneration, _ expression: Expression, _ location: SanyLocation
) throws -> ExprNode {
  let range = try generateExpression(generation, expression.bound!.set)
  let span = getExpressionSpan(generation.file, expression)
  return try withContext(generation, createContext()) {
    let bounds = generateBoundsWithRanges(
      generation, [expression.bound!], span.start, [range])
    let body = try generateWithParams(
      generation, bounds.bounded.flatMap { $0 }, expression.predicate!)
    return .opAppl(
      try applyBuiltin(
        generation, "$SubsetOf", [body.asExprOrOpArgNode], location,
        OpApplBinding(
          bounded: bounds.bounded, tupleOrs: bounds.tupleOrs, ranges: bounds.ranges)))
  }
}

private func generateFunctionSet(
  _ generation: ModuleGeneration, _ expression: Expression, _ location: SanyLocation
) throws -> ExprNode {
  return .opAppl(
    try applyBuiltin(
      generation,
      "$SetOfFcns",
      [
        try generateExpression(generation, expression.domain!).asExprOrOpArgNode,
        try generateExpression(generation, expression.range!).asExprOrOpArgNode,
      ],
      location))
}

private func generateExceptAt(
  _ generation: ModuleGeneration, _ expression: Expression, _ location: SanyLocation
) throws -> ExprNode {
  let except = generation.exceptStack.last
  let component = generation.exceptSpecStack.last
  if except == nil || component == nil {
    generation.addError(.location(location), "@ used where its meaning is not defined.")
    return .opAppl(try createNullNode(generation))
  }
  return .at(
    AtNode(
      fields: createLevelFields(generation.getId()),
      except: except!, component: component!, location: component!.location))
}

private func generateFunctionApplication(
  _ generation: ModuleGeneration, _ expression: Expression, _ location: SanyLocation
) throws -> ExprNode {
  let functionNode = try generateExpression(generation, expression.function!)
  if isAbsent(functionNode.asLevelOrSymbolNode) { return functionNode }
  try checkRecursion(generation, functionNode)
  var operatorSymbol: SymbolNode? = nil
  if case .opAppl(let application) = functionNode {
    operatorSymbol = application.operator
  }
  var body: ExprNode? = nil
  if case .opDef(let definition)? = operatorSymbol, definition.defKind == .userDefined {
    body = definition.body
  }
  if case .opAppl(let bodyAppl)? = body,
    bodyAppl.operator.name == "$NonRecursiveFcnSpec"
      || bodyAppl.operator.name == "$RecursiveFcnSpec"
  {
    var paramCount = 0
    for (index, params) in (bodyAppl.bounded ?? []).enumerated() {
      paramCount += (getItem(bodyAppl.tupleOrs, index) ?? false) ? 1 : params.count
    }
    if expression.args.count >= 2 && paramCount != expression.args.count {
      generation.addError(
        .location(location),
        "Function '\(operatorSymbol!.name)' is defined with \(paramCount) parameters, but is applied to \(expression.args.count) arguments."
      )
      return .opAppl(try createNullNode(generation))
    }
  }
  let argument: ExprOrOpArgNode
  if expression.args.count == 1 {
    argument = try generateExpression(generation, expression.args[0]).asExprOrOpArgNode
  } else {
    var operands: [ExprOrOpArgNode?] = []
    for innerArgument in expression.args {
      operands.append(try generateExpression(generation, innerArgument).asExprOrOpArgNode)
    }
    argument = .opAppl(try applyBuiltin(generation, "$Tuple", operands, location))
  }
  return .opAppl(
    try applyBuiltin(
      generation, "$FcnApply", [functionNode.asExprOrOpArgNode, argument], location))
}

private func generateFieldAccess(
  _ generation: ModuleGeneration, _ expression: Expression, _ location: SanyLocation
) throws -> ExprNode {
  let record = try generateExpression(generation, expression.record!)
  let span = getExpressionSpan(generation.file, expression)
  return .opAppl(
    try applyBuiltin(
      generation,
      "$RcdSelect",
      [
        record.asExprOrOpArgNode,
        createString(
          generation, expression.field!,
          getTokenLocation(generation.file, span.end)
        ).asExprOrOpArgNode,
      ],
      location))
}

private func generateBoxAction(
  _ generation: ModuleGeneration, _ expression: Expression, _ location: SanyLocation
) throws -> ExprNode {
  return .opAppl(
    try applyBuiltin(
      generation,
      expression.kind == .boxAction ? "$SquareAct" : "$AngleAct",
      [
        try generateExpression(generation, expression.action!).asExprOrOpArgNode,
        try generateExpression(generation, expression.`subscript`!).asExprOrOpArgNode,
      ],
      location))
}

private func generateWeakFairness(
  _ generation: ModuleGeneration, _ expression: Expression, _ location: SanyLocation
) throws -> ExprNode {
  return .opAppl(
    try applyBuiltin(
      generation,
      expression.kind == .weakFairness ? "$WF" : "$SF",
      [
        try generateExpression(generation, expression.`subscript`!).asExprOrOpArgNode,
        try generateExpression(generation, expression.action!).asExprOrOpArgNode,
      ],
      location))
}

private func generateLabelExpression(
  _ generation: ModuleGeneration, _ expression: Expression, _ location: SanyLocation
) throws -> ExprNode {
  return try generateLabel(
    generation,
    expression.name!,
    location,
    { try generateExpression(generation, expression.body!).asLevelNode },
    {
      let paramIndexes = findNameTokens(
        generation.file,
        getExpressionSpan(generation.file, expression).start + 1,
        getExpressionSpan(generation.file, expression.body!).start,
        expression.params)
      var params: [FormalParamNode] = []
      for (index, name) in expression.params.enumerated() {
        let symbol = resolveSymbol(generation.contexts, name)
        if case .formalParam(let param)? = symbol {
          params.append(param)
          continue
        }
        let paramLocation = getTokenLocation(
          generation.file, getItem(paramIndexes, index)!)
        generation.addError(
          .location(paramLocation),
          "Illegal parameter \(name) of label `\(expression.name!)'.")
        params.append(createFormalParam(generation, name, 0, paramLocation, false))
      }
      return params
    })
}

func generateBoundsWithRanges(
  _ generation: ModuleGeneration, _ bounds: [Bound], _ searchStart: Int, _ ranges: [ExprNode]
) -> BoundSymbols {
  let groups = getBoundGroups(bounds)
  var cursor = searchStart
  var bounded: [[FormalParamNode]] = []
  for group in groups {
    let setSpan = getExpressionSpan(generation.file, group[0].set)
    var names: [String] = []
    for bound in group {
      if bound.pattern.kind == .name {
        names.append(bound.pattern.name!)
      } else {
        names.append(contentsOf: bound.pattern.names)
      }
    }
    let indexes = findNameTokens(generation.file, cursor, setSpan.start, names)
    cursor = setSpan.end + 1
    var params: [FormalParamNode] = []
    for (index, name) in names.enumerated() {
      params.append(
        createFormalParam(
          generation,
          name,
          0,
          getTokenLocation(generation.file, getItem(indexes, index)!),
          true))
    }
    bounded.append(params)
  }
  var tupleOrs: [Bool] = []
  for group in groups {
    tupleOrs.append(group[0].pattern.kind == .tuple)
  }
  return BoundSymbols(bounded: bounded, tupleOrs: tupleOrs, ranges: ranges)
}

func createNullLabel(_ generation: ModuleGeneration) throws -> LabelNode {
  let body = try createNullNode(generation)
  return LabelNode(
    fields: createLevelFields(body.fields.id),
    name: "nullLabelNode",
    params: [],
    body: .opAppl(body),
    labels: OrderedMap(),
    isAssumeProve: false,
    location: body.location)
}

func generateLabel(
  _ generation: ModuleGeneration,
  _ name: String,
  _ location: SanyLocation,
  _ generateBody: () throws -> LevelNode,
  _ generateParams: () throws -> [FormalParamNode] = { [] }
) throws -> ExprNode {
  let scope = generation.labelScopes.last
  if scope == nil {
    generation.addError(.location(location), "Label not in definition or proof step.")
    return .label(try createNullLabel(generation))
  }
  if Array(
    generation.assumeProveState.isDeclared.dropFirst(2).prefix(
      max(0, generation.assumeProveState.depth - 1))
  ).contains(true) {
    generation.addError(
      .location(location),
      "Label not allowed within scope of declaration in nested ASSUME/PROVE.")
    return .label(try createNullLabel(generation))
  }
  if !generation.exceptStack.isEmpty && !generation.exceptSpecStack.isEmpty {
    generation.addError(
      .location(location), "Labels inside EXCEPT clauses are not yet implemented.")
    return .label(try createNullLabel(generation))
  }
  pushLabelScope(generation)
  let body = try generateBody()
  let labels = popLabels(generation)
  let params = try generateParams()
  var isAssumeProve = false
  if case .assumeProve = body { isAssumeProve = true }
  let label = LabelNode(
    fields: createLevelFields(generation.getId()),
    name: name,
    params: params,
    body: body,
    labels: labels,
    isAssumeProve: isAssumeProve,
    location: location)
  var named: [FormalParamNode] = []
  var namedIds = Set<ObjectIdentifier>()
  for param in params {
    if namedIds.contains(ObjectIdentifier(param)) {
      generation.addError(
        .location(location),
        "Repeated formal parameter \(param.name) \nin label `\(label.name)'.")
    }
    if !namedIds.contains(ObjectIdentifier(param)) {
      namedIds.insert(ObjectIdentifier(param))
      named.append(param)
    }
  }
  for param in scope!.params.flatMap({ $0 }) {
    let id = ObjectIdentifier(param)
    if namedIds.contains(id) {
      namedIds.remove(id)
      named.removeAll { $0 === param }
    } else {
      generation.addError(
        .location(location),
        "Label \(label.name) must contain formal parameter `\(param.name)'.")
    }
  }
  if !named.isEmpty {
    let extras = named.map { "\($0.name)  " }.joined()
    generation.addError(
      .location(location), "Label \(label.name) declares extra parameter(s)  \(extras)")
  }
  if scope!.labels.has(label.name) {
    generation.addError(.location(location), "Duplicate label `\(label.name)'.")
  } else {
    scope!.labels.set(label.name, label)
  }
  let goal = generation.assumeProveState.goal
  if let goal {
    generation.labelGoals.set(
      label, LabelGoal(scope: goal, clause: generation.assumeProveState.goalClause))
  }
  return .label(label)
}
