/// tla-ts src/sany/generator-expressions.ts, lines 57-563

private let expressionKindNames: [ExpressionKind: String] = [
  .number: "Number", .decimal: "Decimal", .string: "String", .identifier: "Identifier",
  .apply: "Apply", .operatorReference: "OperatorReference", .lambda: "Lambda", .and: "And",
  .or: "Or", .prime: "Prime", .unchanged: "Unchanged", .enabled: "Enabled",
  .ifThenElse: "If", .caseOf: "Case", .letIn: "Let", .forall: "Forall", .exists: "Exists",
  .unboundedQuantifier: "UnboundedQuantifier", .choose: "Choose",
  .setEnumeration: "SetEnumeration", .setFilter: "SetFilter", .setMap: "SetMap",
  .tuple: "Tuple", .functionConstruction: "FunctionConstruction",
  .functionSet: "FunctionSet", .record: "Record", .recordSet: "RecordSet",
  .except: "Except", .exceptAt: "ExceptAt", .enabledVariable: "EnabledVariable",
  .functionApplication: "FunctionApplication", .bracket: "Bracket",
  .fieldAccess: "FieldAccess", .product: "Product", .always: "Always",
  .eventually: "Eventually", .boxAction: "BoxAction", .angleAction: "AngleAction",
  .weakFairness: "WeakFairness", .strongFairness: "StrongFairness", .label: "Label",
  .subexpression: "Subexpression", .selection: "Selection",
]

func isIdentifier(_ name: String) -> Bool {
  !name.isEmpty
    && name.unicodeScalars.allSatisfy {
      ("A"..."Z").contains($0) || ("a"..."z").contains($0) || ("0"..."9").contains($0)
        || $0 == "_"
    }
}

func isSelector(_ name: String) -> Bool {
  name != "!!" && name.contains("!")
}

func getNumeralDigits(_ text: String) -> String {
  var written = text
  if text.hasPrefix("\\") {
    var rest = Array(text.dropFirst())
    if let first = rest.first, first == "h" || first == "H" { rest[0] = "x" }
    written = "0" + String(rest)
  }
  let lower = written.lowercased()
  var radix = 10
  var digits = written
  if lower.hasPrefix("0x") {
    radix = 16
    digits = String(written.dropFirst(2))
  } else if lower.hasPrefix("0o") {
    radix = 8
    digits = String(written.dropFirst(2))
  } else if lower.hasPrefix("0b") {
    radix = 2
    digits = String(written.dropFirst(2))
  }
  var value = BigInteger(0)
  for digit in digits {
    let digitValue = Int(String(digit), radix: radix) ?? 0
    value = value.multiplied(by: radix).adding(BigInteger(digitValue))
  }
  if value == BigInteger(0) { return "0" }
  var result = ""
  let ten = BigInteger(10)
  var current = value
  while current > BigInteger(0) {
    result = String(current.remainder(dividingBy: ten).clamped) + result
    current = current.divided(by: 10)
  }
  return result
}

private let operatorArgumentKinds = OrderedSet<ExpressionKind>([
  .identifier, .subexpression, .operatorReference, .lambda,
])

func isOperatorArgument(_ argument: Expression) -> Bool {
  let items = argument.kind == .apply ? getSelectorItems(argument) : nil
  return operatorArgumentKinds.has(argument.kind)
    || (items != nil && isGeneralId(items!))
}

func locateSelectorItems(_ file: SourceFile, _ items: [SelectorItem], _ span: TokenSpan)
  -> [SelectorItem]
{
  var cursor = span.start
  return items.map { item in
    let text: String
    switch item.op {
    case .name: text = item.name
    case .null: text = "("
    case .number(let number): text = String(number)
    case .openTuple: text = "<<"
    case .closeTuple: text = ">>"
    case .colon: text = ":"
    case .at: text = "@"
    }
    let index = findToken(file, cursor, span.end, text)
    if index == -1 { return item }
    if item.op == .null {
      let close = getMatchingIndex(file, index)
      cursor = close + 1
      var result = item
      result.location = getSpanLocation(file, TokenSpan(start: index, end: close))
      return result
    }
    cursor = index + 1
    let location = getTokenLocation(file, index)
    if item.args == nil || !isToken(file, index + 1, "(") {
      var result = item
      result.location = location
      return result
    }
    let close = getMatchingIndex(file, index + 1)
    cursor = close + 1
    var result = item
    result.location = location
    result.argsLocation = getSpanLocation(file, TokenSpan(start: index + 1, end: close))
    return result
  }
}

func generateSelector(
  _ generation: ModuleGeneration, _ expression: Expression, _ expectedArity: Int,
  _ isFact: Bool, _ isDef: Bool, _ location: SanyLocation? = nil
) throws -> SelectorResult {
  let location = location ?? getLocation(generation.file, expression)
  let items = getSelectorItems(expression)
  if items == nil {
    throw TlaSyntaxError(
      "Expected a name, found \(expressionKindNames[expression.kind] ?? "")")
  }
  return try generation.selectorToNode(
    locateSelectorItems(generation.file, items!, getExpressionSpan(generation.file, expression)),
    expectedArity,
    isFact,
    isDef,
    location)
}

func generateSelectorExpression(_ generation: ModuleGeneration, _ expression: Expression) throws
  -> OpApplNode
{
  let node = try generateSelector(generation, expression, 0, false, false)
  if case .fact(.opAppl(let application)) = node { return application }
  throw TlaSyntaxError("Expected an expression")
}

func checkRecursion(_ generation: ModuleGeneration, _ node: ExprNode) throws {
  guard case .opAppl(let application) = node else { return }
  let recursive = generation.functions.first(where: { $0.name == application.operator.name })
  if let recursive {
    recursive.node.operator = .opDef(try getBuiltin(generation, "$RecursiveFcnSpec"))
  }
}

func getBoundGroups(_ bounds: [Bound]) -> [[Bound]] {
  var groups: [[Bound]] = []
  for (index, bound) in bounds.enumerated() {
    let last = groups.last
    let isSameGroup =
      hasSameSetAsPrevious(bounds, index)
      && bound.pattern.kind == .name
      && last![0].pattern.kind == .name
    if isSameGroup {
      groups[groups.count - 1].append(bound)
    } else {
      groups.append([bound])
    }
  }
  return groups
}

func generateBounds(_ generation: ModuleGeneration, _ bounds: [Bound], _ searchStart: Int) throws
  -> BoundSymbols
{
  generateBoundsWithRanges(
    generation,
    bounds,
    searchStart,
    try getBoundGroups(bounds).map { group in try generateExpression(generation, group[0].set) })
}

func generateWithParams(
  _ generation: ModuleGeneration, _ params: [FormalParamNode],
  _ expression: Expression
) throws -> ExprNode {
  let scope = generation.labelScopes.last
  scope?.params.append(params)
  let node = try generateExpression(generation, expression)
  _ = scope?.params.popLast()
  return node
}

func generateBoundApplication(
  _ generation: ModuleGeneration, _ name: String, _ bounds: [Bound], _ searchStart: Int,
  _ body: Expression, _ location: SanyLocation
) throws -> OpApplNode {
  try withContext(generation, createContext()) {
    let symbols = try generateBounds(generation, bounds, searchStart)
    let operand = try generateWithParams(generation, symbols.bounded.flatMap { $0 }, body)
    return try applyBuiltin(
      generation, name, [operand.asExprOrOpArgNode], location,
      OpApplBinding(bounded: symbols.bounded, tupleOrs: symbols.tupleOrs, ranges: symbols.ranges))
  }
}

func generateLambda(_ generation: ModuleGeneration, _ expression: Expression) throws -> OpDefNode {
  let span = getExpressionSpan(generation.file, expression)
  let nameIndexes = findNameTokens(generation.file, span.start, span.end, expression.params)
  return try withContext(generation, createContext()) {
    let params = expression.params.enumerated().map { index, name in
      createFormalParam(
        generation,
        name,
        0,
        getTokenLocation(generation.file, getItem(nameIndexes, index) ?? span.start),
        true)
    }
    let body = try generateWithParams(generation, params, expression.body!)
    return createOpDef(
      generation,
      name: "LAMBDA",
      location: getSpanLocation(generation.file, span),
      params: params,
      body: body,
      preComments: getPreComments(generation.file, span.start))
  }
}

func getOperatorArgumentName(_ file: SourceFile, _ argument: Expression) -> String {
  argument.kind == .operatorReference
    ? argument.operatorName!
    : argument.kind == .lambda && argument.body?.kind == .apply
      ? argument.body!.operatorName!
      : file.tokens[getTokenIndex(file, argument.location)].text
}

func resolveOperatorArgument(
  _ generation: ModuleGeneration, _ argument: Expression, _ location: SanyLocation
) throws -> ExprOrOpArgNode {
  let name = getOperatorArgumentName(generation.file, argument)
  let symbol = resolveSymbol(generation.contexts, resolveSynonym(name))
  if symbol != nil {
    return .opArg(createOpArg(generation, symbol!, location))
  }
  generation.addError(
    .location(location), "Could not find declaration or definition of symbol '\(name)'.")
  return .opAppl(try createNullNode(generation))
}

func generateOperatorArgument(
  _ generation: ModuleGeneration, _ argument: Expression, _ target: OpDeclNode
) throws -> ExprOrOpArgNode {
  let span = getExpressionSpan(generation.file, argument)
  let parenthesizedSpan = getParenthesizedSpan(generation.file, span)
  let location = getSpanLocation(generation.file, parenthesizedSpan)
  let isParenthesized = parenthesizedSpan.start != span.start || parenthesizedSpan.end != span.end
  if argument.kind == .lambda && !isParenthesized {
    if argument.location.range != nil && argument.operatorName == nil {
      return .opArg(
        createOpArg(generation, .opDef(try generateLambda(generation, argument)), location))
    }
    return try resolveOperatorArgument(generation, argument, location)
  }
  if isParenthesized || !isOperatorArgument(argument) {
    generation.addError(
      .location(location),
      "Arity \(target.arity) operator (not an expression) is expected \nto substitute for CONSTANT '\(target.name)'."
    )
    return .opAppl(try createNullNode(generation))
  }
  if argument.kind == .operatorReference {
    return try resolveOperatorArgument(generation, argument, location)
  }
  let node = try generateSelector(generation, argument, target.arity, false, false)
  if case .fact(.opArg(let opArg)) = node { return .opArg(opArg) }
  if case .fact(.opAppl(let application)) = node, application.nullKind != nil {
    return .opAppl(application)
  }
  throw TlaSyntaxError(
    "Expected an operator argument at line \(location.beginLine), column \(location.beginColumn)")
}

func generateArgument(
  _ generation: ModuleGeneration, _ `operator`: SymbolNode, _ index: Int, _ written: Expression,
  _ operatorLocation: SanyLocation
) throws -> ExprOrOpArgNode {
  var params: [FormalParamNode]? = nil
  if case .opDef(let definition) = `operator`,
    definition.defKind == .userDefined || definition.defKind == .moduleInstance
  {
    params = definition.params ?? []
  }
  if params != nil && params!.count <= index {
    return .opAppl(try createNullNode(generation))
  }
  let expectedArity = getItem(params, index)?.arity ?? 0
  if expectedArity == 0 {
    return try generateExpression(generation, written).asExprOrOpArgNode
  }
  let argument: Expression
  if written.kind == .exceptAt {
    let identifier = Expression(kind: .identifier, location: written.location)
    identifier.name = "@"
    argument = identifier
  } else {
    argument = written
  }
  let span = getExpressionSpan(generation.file, argument)
  let location = getSpanLocation(generation.file, span)
  let position = "\(index + 1) (counting from 1)"
  let argumentSpan = getArgumentSpan(generation.file, span)
  if argumentSpan.start != span.start || argumentSpan.end != span.end
    || !isOperatorArgument(argument)
  {
    generation.addError(
      .location(getSpanLocation(generation.file, argumentSpan)),
      "An expression appears as argument number \(position) to operator '\(`operator`.name)', in a position an operator is required."
    )
    return .opAppl(try createNullNode(generation))
  }
  if argument.kind == .identifier || argument.kind == .subexpression || argument.kind == .apply {
    let node = try generateSelector(generation, argument, expectedArity, false, false)
    if case .fact(.opArg(let opArg)) = node { return .opArg(opArg) }
    if case .fact(.opAppl(let application)) = node { return .opAppl(application) }
    throw TlaSyntaxError("Expected an operator argument at \(formatSanyLocation(location))")
  }
  if argument.kind == .lambda && argument.location.range != nil && argument.operatorName == nil {
    let lambda = try generateLambda(generation, argument)
    let arity = getSymbolArity(.opDef(lambda))
    if arity == expectedArity {
      return .opArg(createOpArg(generation, .opDef(lambda), location))
    }
    generation.addError(
      .location(operatorLocation),
      "Lambda expression with arity \(arity) used as argument \(index + 1) of operator `\(`operator`.name)', \nbut an operator of arity \(expectedArity) is required."
    )
    return .opAppl(try createNullNode(generation))
  }
  let name = getOperatorArgumentName(generation.file, argument)
  let symbol = resolveSymbol(generation.contexts, resolveSynonym(name))
  if symbol == nil {
    generation.addError(
      .location(location), "Could not find declaration or definition of symbol '\(name)'.")
    return .opAppl(try createNullNode(generation))
  }
  let arity = getSymbolArity(symbol!)
  if arity == expectedArity {
    return .opArg(createOpArg(generation, symbol!, location))
  }
  generation.addError(
    .location(operatorLocation),
    "Operator with incorrect arity passed as argument. \nOperator '\(symbol!.name)' of arity \(arity) is argument number \(position) to operator `\(formatSanyLocation(`operator`.location!))', \nbut an operator of arity \(expectedArity) was expected."
  )
  return .opAppl(try createNullNode(generation))
}

func generateJunction(_ generation: ModuleGeneration, _ expression: Expression) throws -> ExprNode {
  let location = getLocation(generation.file, expression)
  if expression.isBulleted == true {
    return .opAppl(
      try applyBuiltin(
        generation,
        expression.kind == .and ? "$ConjList" : "$DisjList",
        try expression.operands.map { try generateExpression(generation, $0).asExprOrOpArgNode },
        location))
  }
  let span = getExpressionSpan(generation.file, expression)
  let name = expression.kind == .and ? "\\land" : "\\lor"
  let first = expression.operands[0]
  let rest = Array(expression.operands.dropFirst())
  var left = try generateExpression(generation, first)
  for (index, operand) in rest.enumerated() {
    let operandSpan = getOperandSpan(generation.file, operand)
    let end = index == rest.count - 1 ? span.end : operandSpan.end
    left = .opAppl(
      try applyBuiltin(
        generation,
        name,
        [left.asExprOrOpArgNode, try generateExpression(generation, operand).asExprOrOpArgNode],
        getSpanLocation(generation.file, TokenSpan(start: span.start, end: end))))
  }
  return left
}

func generateCase(_ generation: ModuleGeneration, _ expression: Expression) throws -> OpApplNode {
  let span = getExpressionSpan(generation.file, expression)
  var arms: [OpApplNode] = try expression.arms.enumerated().map { index, arm in
    let condition = getOperandSpan(generation.file, arm.condition)
    let isLast = index == expression.arms.count - 1 && expression.other == nil
    let body = getOperandSpan(generation.file, arm.body)
    let operands: [ExprOrOpArgNode?] = [
      try generateExpression(generation, arm.condition).asExprOrOpArgNode,
      try generateExpression(generation, arm.body).asExprOrOpArgNode,
    ]
    return try applyBuiltin(
      generation,
      "$Pair",
      operands,
      getSpanLocation(
        generation.file, TokenSpan(start: condition.start, end: isLast ? span.end : body.end)))
  }
  let other = expression.other
  if let other {
    let body = getOperandSpan(generation.file, other)
    let otherIndex = findTokenBefore(generation.file, body.start, "OTHER")
    let operands: [ExprOrOpArgNode?] = [
      nil, try generateExpression(generation, other).asExprOrOpArgNode,
    ]
    arms.append(
      try applyBuiltin(
        generation,
        "$Pair",
        operands,
        getSpanLocation(generation.file, TokenSpan(start: otherIndex, end: span.end))))
  }
  return try applyBuiltin(
    generation, "$Case", arms.map { .opAppl($0) as ExprOrOpArgNode? },
    getSpanLocation(generation.file, span))
}

func findTokenBefore(_ file: SourceFile, _ index: Int, _ text: String) -> Int {
  var current = index
  while current >= 0 {
    if isToken(file, current, text) { return current }
    current -= 1
  }
  return index
}

func generateExcept(_ generation: ModuleGeneration, _ expression: Expression) throws -> OpApplNode {
  let span = getExpressionSpan(generation.file, expression)
  let location = getSpanLocation(generation.file, span)
  let operands: [ExprOrOpArgNode?] = [
    try generateExpression(generation, expression.function!).asExprOrOpArgNode
  ]
  let exceptNode = try applyBuiltin(generation, "$Except", operands, location)
  let functionSpan = getExpressionSpan(generation.file, expression.function!)
  var cursor = findToken(generation.file, functionSpan.end + 1, span.end, "EXCEPT") + 1
  for update in expression.updates {
    let bang = findToken(generation.file, cursor, span.end, "!")
    let valueSpan = getOperandSpan(generation.file, update.value)
    let specLocation = getSpanLocation(
      generation.file, TokenSpan(start: bang, end: valueSpan.end))
    var pathCursor = bang + 1
    let components: [ExprNode] = try update.path.map { step in
      if step.kind == .field {
        let nameIndex = findNameOrKeyword(generation.file, pathCursor, step.name!)
        pathCursor = nameIndex + 1
        return createString(
          generation, step.name!, getTokenLocation(generation.file, nameIndex))
      }
      let open = findToken(generation.file, pathCursor, span.end, "[")
      pathCursor = getMatchingIndex(generation.file, open) + 1
      if step.args.count == 1 { return try generateExpression(generation, step.args[0]) }
      return .opAppl(
        try applyBuiltin(
          generation,
          "$Tuple",
          try step.args.map { try generateExpression(generation, $0).asExprOrOpArgNode },
          getSpanLocation(
            generation.file, getRangeSpan(generation.file, step.tupleRange!))))
    }
    let sequence = try applyBuiltin(
      generation, "$Seq", components.map { $0.asExprOrOpArgNode }, specLocation)
    let pair = try applyBuiltin(
      generation, "$Pair", [.opAppl(sequence)], specLocation)
    generation.exceptSpecStack.append(pair)
    generation.exceptStack.append(exceptNode)
    pair.operands.append(try generateExpression(generation, update.value).asExprOrOpArgNode)
    _ = generation.exceptSpecStack.popLast()
    _ = generation.exceptStack.popLast()
    exceptNode.operands.append(.opAppl(pair))
    cursor = valueSpan.end + 1
  }
  return exceptNode
}

func findNameOrKeyword(_ file: SourceFile, _ start: Int, _ name: String) -> Int {
  var index = start
  while index < file.tokens.count {
    if file.tokens[index].text == name && file.tokens[index].kind != .string {
      return index
    }
    index += 1
  }
  return start
}

func generateRecordFields(
  _ generation: ModuleGeneration, _ `operator`: String, _ expression: Expression
) throws -> OpApplNode {
  let span = getExpressionSpan(generation.file, expression)
  var cursor = span.start + 1
  let pairs: [OpApplNode] = try expression.fields.enumerated().map { fieldIndex, field in
    let nameIndex = findNameOrKeyword(generation.file, cursor, field.name)
    let valueSpan = getOperandSpan(generation.file, field.value)
    cursor = valueSpan.end + 1
    if Array(expression.fields.prefix(fieldIndex)).contains(where: { $0.name == field.name }) {
      generation.addError(
        .location(getTokenLocation(generation.file, nameIndex)),
        "Non-unique fields in constructor.")
    }
    let operands: [ExprOrOpArgNode?] = [
      createString(
        generation, field.name, getTokenLocation(generation.file, nameIndex)
      ).asExprOrOpArgNode,
      try generateExpression(generation, field.value).asExprOrOpArgNode,
    ]
    return try applyBuiltin(
      generation,
      "$Pair",
      operands,
      getSpanLocation(generation.file, TokenSpan(start: nameIndex, end: valueSpan.end)))
  }
  let record = try applyBuiltin(
    generation, `operator`, pairs.map { .opAppl($0) as ExprOrOpArgNode? },
    getSpanLocation(generation.file, span))
  generation.currentModule.records.append(record)
  return record
}

func generateChoose(_ generation: ModuleGeneration, _ expression: Expression) throws -> OpApplNode {
  let span = getExpressionSpan(generation.file, expression)
  let location = getSpanLocation(generation.file, span)
  return try withContext(generation, createContext()) {
    let pattern = expression.pattern!
    let names = pattern.kind == .name ? [pattern.name!] : pattern.names
    if expression.set == nil {
      let indexes = findNameTokens(generation.file, span.start, span.end, names)
      let params = names.enumerated().map { index, name in
        createFormalParam(
          generation,
          name,
          0,
          getTokenLocation(
            generation.file,
            pattern.kind == .name ? span.start : (getItem(indexes, index) ?? span.start)),
          true)
      }
      let body = try generateWithParams(generation, params, expression.body!)
      return try applyBuiltin(
        generation, "$UnboundedChoose", [body.asExprOrOpArgNode], location,
        OpApplBinding(unbounded: params))
    }
    let range = try generateExpression(generation, expression.set!)
    let setSpan = getExpressionSpan(generation.file, expression.set!)
    let indexes = findNameTokens(generation.file, span.start, setSpan.start, names)
    let params = names.enumerated().map { index, name in
      createFormalParam(
        generation,
        name,
        0,
        getTokenLocation(generation.file, getItem(indexes, index) ?? span.start),
        true)
    }
    let body = try generateWithParams(generation, params, expression.body!)
    return try applyBuiltin(
      generation, "$BoundedChoose", [body.asExprOrOpArgNode], location,
      OpApplBinding(
        bounded: [params], tupleOrs: [pattern.kind == .tuple], ranges: [range]))
  }
}

func getUnresolvedOperator(_ generation: ModuleGeneration, _ expression: Expression) -> (
  index: Int, name: String, fixity: String
)? {
  if isIdentifier(expression.operatorName!) || isSelector(expression.operatorName!)
    || expression.args.count > 2
  {
    return nil
  }
  if resolveSymbol(generation.contexts, resolveSynonym(expression.operatorName!)) != nil {
    return nil
  }
  let span = getExpressionSpan(generation.file, expression)
  if generation.file.tokens[span.start].text == expression.operatorName!
    && isToken(generation.file, span.start + 1, "(")
  {
    return nil
  }
  let firstSpan = getOperandSpan(generation.file, expression.args[0])
  let isPrefix = expression.args.count == 1 && firstSpan.start != span.start
  let index = isPrefix ? span.start : firstSpan.end + 1
  let text = getTokenSource(generation.file, index)
  return (
    index: index,
    name: isPrefix && text == "-" ? "-." : text,
    fixity: isPrefix ? "prefix" : expression.args.count == 2 ? "infix" : "postfix"
  )
}
