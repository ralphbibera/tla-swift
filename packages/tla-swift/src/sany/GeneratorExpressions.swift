import Foundation

private func expressionRange(_ location: SyntaxSourceLocation) -> SourceRange? {
  guard let range = location.range else { return nil }
  return SourceRange(
    module: range.module,
    start: SourcePosition(line: range.start.line, column: range.start.column),
    end: SourcePosition(line: range.end.line, column: range.end.column))
}

private func expressionSpan(_ file: SourceFile, _ expression: SyntaxExpression) -> TokenSpan {
  getExpressionSpan(file, expressionRange(expression.location))
}

private func expressionRange(_ range: SyntaxSourceRange) -> SourceRange {
  SourceRange(
    module: range.module,
    start: SourcePosition(line: range.start.line, column: range.start.column),
    end: SourcePosition(line: range.end.line, column: range.end.column))
}

private func expressionSpan(_ file: SourceFile, _ range: SyntaxSourceRange?) -> TokenSpan {
  guard let range else { return TokenSpan(start: 0, end: 0) }
  return getRangeSpan(file, expressionRange(range))
}

private func locationForSpan(_ file: SourceFile, _ span: TokenSpan) -> SanyLocation {
  getSpanLocation(file, span)
}

private func isIdentifier(_ name: String) -> Bool {
  !name.isEmpty && name.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" }
}

private func isSelector(_ name: String) -> Bool { name != "!!" && name.contains("!") }

struct BoundSymbols {
  var bounded: [[FormalParamNode]]
  var tupleOrs: [Bool]
  var ranges: [ExprNode]
}

private func decimalString(_ text: String) -> String {
  let text = text.replacingOccurrences(of: "_", with: "")
  if !text.hasPrefix("\\") { return text }
  let digits = Array(text.dropFirst())
  guard let prefix = digits.first else { return "0" }
  let rest = digits.dropFirst().map(String.init).joined()
  let radix: Int
  switch prefix {
  case "h", "H": radix = 16
  case "o", "O": radix = 8
  case "b", "B": radix = 2
  default: radix = 10
  }
  var result = "0"
  let digitValues: [Character: Int] = [
    "0": 0, "1": 1, "2": 2, "3": 3, "4": 4, "5": 5, "6": 6, "7": 7,
    "8": 8, "9": 9, "a": 10, "b": 11, "c": 12, "d": 13, "e": 14, "f": 15,
    "A": 10, "B": 11, "C": 12, "D": 13, "E": 14, "F": 15,
  ]
  for character in rest {
    let value = digitValues[character] ?? 0
    var carry = value
    var reversed = ""
    for current in result.reversed() {
      let total = (Int(String(current)) ?? 0) * radix + carry
      carry = total / 10
      reversed.append(String(total % 10))
    }
    while carry > 0 {
      reversed.append(String(carry % 10))
      carry /= 10
    }
    result = String(reversed.reversed())
  }
  return result
}

private let operatorArgumentKinds: Set<SyntaxExpressionKind> = [
  .identifier, .subexpression, .operatorReference, .lambda,
]

private func isOperatorArgument(_ argument: SyntaxExpression) -> Bool {
  if operatorArgumentKinds.contains(argument.kind) { return true }
  if argument.kind == .apply, let items = getSelectorItems(argument) {
    return isGeneralId(items)
  }
  return false
}

func generateSelector(
  _ generation: ModuleGeneration,
  _ expression: SyntaxExpression,
  expectedArity: Int = 0,
  isFact: Bool = false,
  isDef: Bool = false,
  location: SanyLocation? = nil
) -> SemanticNode {
  let file = generation.file!
  guard let items = getSelectorItems(expression) else {
    generation.addError(
      messageLocation(location ?? getLocation(file, expression)),
      "Expected a name, found \(expression.kind)")
    return .levelNode(.expr(.expr(.opAppl(createNullNode(generation)))))
  }
  let span = expressionSpan(file, expression)
  let located = locateSelectorItems(file, items, span)
  return generation.selectorToNode!(
    located, expectedArity, isFact, isDef, location ?? getLocation(file, expression))
}

private func locateSelectorItems(
  _ file: SourceFile, _ items: [SelectorItem], _ span: TokenSpan
) -> [SelectorItem] {
  var cursor = span.start
  return items.map { item in
    var result = item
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
    if index == -1 { return result }
    if item.op == .null {
      let close = getMatchingIndex(file, index)
      cursor = close + 1
      result.location = getSpanLocation(file, TokenSpan(start: index, end: close))
      return result
    }
    cursor = index + 1
    result.location = getTokenLocation(file, index)
    if item.args == nil || !isToken(file, index + 1, "(") { return result }
    let close = getMatchingIndex(file, index + 1)
    cursor = close + 1
    result.argsLocation = getSpanLocation(file, TokenSpan(start: index + 1, end: close))
    return result
  }
}

private func generateSelectorExpression(
  _ generation: ModuleGeneration, _ expression: SyntaxExpression
) -> OpApplNode {
  let node = generateSelector(generation, expression)
  guard case .levelNode(.expr(.expr(.opAppl(let application)))) = node else {
    generation.addError(
      messageLocation(getLocation(generation.file!, expression)),
      "Expected an expression")
    return createNullNode(generation)
  }
  return application
}

private func checkRecursion(_ generation: ModuleGeneration, _ node: ExprNode) {
  guard case .opAppl(let application) = node else { return }
  if let recursive = generation.functions.first(where: { $0.name == application.operator.name }),
    let builtin = generation.builtinsByName["$RecursiveFcnSpec"]
  {
    recursive.node.operator = .opDef(builtin)
  }
}

private func getBoundGroups(_ bounds: [SyntaxBound]) -> [[SyntaxBound]] {
  var groups: [[SyntaxBound]] = []
  for (index, bound) in bounds.enumerated() {
    let isSameGroup =
      hasSameSetAsPrevious(bounds, index)
      && bound.pattern.kind == .name
      && groups.last?.first?.pattern.kind == .name
    if isSameGroup {
      groups[groups.count - 1].append(bound)
    } else {
      groups.append([bound])
    }
  }
  return groups
}

func generateBounds(
  _ generation: ModuleGeneration, _ bounds: [SyntaxBound], searchStart: Int
) -> BoundSymbols {
  generateBoundsWithRanges(
    generation, bounds, searchStart: searchStart,
    ranges: getBoundGroups(bounds).map { generateExpression(generation, $0[0].set) })
}

func generateWithParams(
  _ generation: ModuleGeneration, _ params: [FormalParamNode], _ expression: SyntaxExpression
) -> ExprNode {
  if !generation.labelScopes.isEmpty {
    generation.labelScopes[generation.labelScopes.count - 1].params.append(params)
  }
  let node = generateExpression(generation, expression)
  if !generation.labelScopes.isEmpty {
    generation.labelScopes[generation.labelScopes.count - 1].params.removeLast()
  }
  return node
}

private func generateBoundApplication(
  _ generation: ModuleGeneration,
  name: String,
  bounds: [SyntaxBound],
  searchStart: Int,
  body: SyntaxExpression,
  location: SanyLocation
) -> ExprNode {
  withContext(generation, SanyContext()) {
    let symbols = generateBounds(generation, bounds, searchStart: searchStart)
    let operand = generateWithParams(generation, symbols.bounded.flatMap { $0 }, body)
    return .opAppl(
      applyBuiltin(
        generation, name: name, operands: [.expr(operand)], location: location,
        binding: OpApplBinding(
          unbounded: nil, bounded: symbols.bounded, tupleOrs: symbols.tupleOrs,
          ranges: symbols.ranges)))
  }
}

private func generateLambda(
  _ generation: ModuleGeneration, _ expression: SyntaxExpression
) -> OpDefNode {
  let file = generation.file!
  let span = expressionSpan(file, expression)
  let names = expression.params
  let nameIndexes = findNameTokens(file, span.start, span.end, names)
  return withContext(generation, SanyContext()) {
    let params = names.enumerated().map { index, name in
      createFormalParam(
        generation, name: name, arity: 0,
        location: getTokenLocation(file, index < nameIndexes.count ? nameIndexes[index] : span.start),
        isAdded: true)
    }
    let body = generateWithParams(generation, params, expression.body!)
    return createOpDef(
      generation, name: "LAMBDA", location: getSpanLocation(file, span), params: params) { node in
        node.body = body
        node.preComments = getPreComments(file, span.start)
      }
  }
}

private func getOperatorArgumentName(
  _ file: SourceFile, _ argument: SyntaxExpression
) -> String {
  if argument.kind == .operatorReference { return argument.operatorName ?? "" }
  if argument.kind == .lambda, argument.body?.kind == .apply {
    return argument.body?.operatorName ?? ""
  }
  let loc = expressionRange(argument.location)
  let point = SourcePosition(
    line: loc?.start.line ?? argument.location.line,
    column: loc?.start.column ?? argument.location.column)
  return file.tokens[getTokenIndex(file, point)].text
}

private func resolveOperatorArgument(
  _ generation: ModuleGeneration, _ argument: SyntaxExpression, _ location: SanyLocation
) -> ExprOrOpArgNode {
  let name = getOperatorArgumentName(generation.file!, argument)
  if let symbol = resolveSymbol(generation.contexts, name: Operators.canonical(name)) {
    return .opArg(createOpArg(generation, operator: symbol, location: location))
  }
  generation.addError(
    messageLocation(location), "Could not find declaration or definition of symbol '\(name)'.")
  return .expr(.opAppl(createNullNode(generation)))
}

func generateOperatorArgument(
  _ generation: ModuleGeneration,
  _ argument: SyntaxExpression,
  target: OpDeclNode
) -> ExprOrOpArgNode {
  let file = generation.file!
  let span = expressionSpan(file, argument)
  let parenthesizedSpan = getParenthesizedSpan(file, span)
  let location = locationForSpan(file, parenthesizedSpan)
  let isParenthesized = parenthesizedSpan.start != span.start || parenthesizedSpan.end != span.end
  if argument.kind == .lambda && !isParenthesized {
    if argument.location.range != nil && argument.operatorName == nil {
      return .opArg(createOpArg(generation, operator: .opDef(generateLambda(generation, argument)), location: location))
    }
    return resolveOperatorArgument(generation, argument, location)
  }
  if isParenthesized || !isOperatorArgument(argument) {
    generation.addError(
      messageLocation(location),
      "Arity \(target.arity) operator (not an expression) is expected \nto substitute for CONSTANT '\(target.name)'.")
    return .expr(.opAppl(createNullNode(generation)))
  }
  if argument.kind == .operatorReference {
    return resolveOperatorArgument(generation, argument, location)
  }
  let node = generateSelector(generation, argument, expectedArity: target.arity)
  if case .levelNode(.expr(.opArg(let arg))) = node {
    return .opArg(arg)
  }
  if case .levelNode(.expr(.expr(.opAppl(let application)))) = node {
    return .expr(.opAppl(application))
  }
  generation.addError(messageLocation(location), "Expected an operator argument")
  return .expr(.opAppl(createNullNode(generation)))
}

func generateArgument(
  _ generation: ModuleGeneration,
  operator: SymbolNode,
  index: Int,
  written: SyntaxExpression,
  operatorLocation: SanyLocation
) -> ExprOrOpArgNode {
  let params: [FormalParamNode]? = {
    if case .opDef(let definition) = `operator`,
      definition.defKind == .userDefined || definition.defKind == .moduleInstance
    {
      return definition.params ?? []
    }
    return nil
  }()
  if let params, params.count <= index {
    return .expr(.opAppl(createNullNode(generation)))
  }
  let expectedArity = params?[safe: index]?.arity ?? 0
  if expectedArity == 0 { return .expr(generateExpression(generation, written)) }
  let argument: SyntaxExpression
  if written.kind == .exceptAt {
    let reference = SyntaxExpression(kind: .identifier, location: written.location)
    reference.name = "@"
    argument = reference
  } else {
    argument = written
  }
  let file = generation.file!
  let span = expressionSpan(file, argument)
  let location = locationForSpan(file, span)
  let position = "\(index + 1) (counting from 1)"
  let argumentSpan = getArgumentSpan(file, span)
  if argumentSpan.start != span.start || argumentSpan.end != span.end
    || !isOperatorArgument(argument)
  {
    generation.addError(
      messageLocation(locationForSpan(file, argumentSpan)),
      "An expression appears as argument number \(position) to operator '\(`operator`.name)', in a position an operator is required.")
    return .expr(.opAppl(createNullNode(generation)))
  }
  if argument.kind == .identifier || argument.kind == .subexpression || argument.kind == .apply {
    let node = generateSelector(generation, argument, expectedArity: expectedArity)
    if case .levelNode(.expr(.opArg(let arg))) = node { return .opArg(arg) }
    if case .levelNode(.expr(.expr(.opAppl(let application)))) = node {
      return .expr(.opAppl(application))
    }
    generation.addError(messageLocation(location), "Expected an operator argument")
    return .expr(.opAppl(createNullNode(generation)))
  }
  if argument.kind == .lambda && argument.location.range != nil && argument.operatorName == nil {
    let lambda = generateLambda(generation, argument)
    let arity = getSymbolArity(.opDef(lambda))
    if arity == expectedArity {
      return .opArg(createOpArg(generation, operator: .opDef(lambda), location: location))
    }
    generation.addError(
      messageLocation(operatorLocation),
      "Lambda expression with arity \(arity) used as argument \(index + 1) of operator `\(`operator`.name)', \nbut an operator of arity \(expectedArity) is required.")
    return .expr(.opAppl(createNullNode(generation)))
  }
  let name = getOperatorArgumentName(file, argument)
  let symbol = resolveSymbol(generation.contexts, name: Operators.canonical(name))
  guard let symbol else {
    generation.addError(
      messageLocation(location),
      "Could not find declaration or definition of symbol '\(name)'.")
    return .expr(.opAppl(createNullNode(generation)))
  }
  let arity = getSymbolArity(symbol)
  if arity == expectedArity {
    return .opArg(createOpArg(generation, operator: symbol, location: location))
  }
  let operatorLoc: SanyLocation
  if case .opDef(let definition) = `operator` { operatorLoc = definition.location }
  else if case .opDecl(let declaration) = `operator` { operatorLoc = declaration.location }
  else if case .formalParam(let parameter) = `operator` { operatorLoc = parameter.location ?? BUILTIN_LOCATION }
  else { operatorLoc = operatorLocation }
  generation.addError(
    messageLocation(operatorLocation),
    "Operator with incorrect arity passed as argument. \nOperator '\(symbol.name)' of arity \(arity) is argument number \(position) to operator `\(formatSanyLocation(messageLocation(operatorLoc)))', \nbut an operator of arity \(expectedArity) was expected.")
  return .expr(.opAppl(createNullNode(generation)))
}

private func generateJunction(
  _ generation: ModuleGeneration, _ expression: SyntaxExpression
) -> ExprNode {
  let file = generation.file!
  let location = getLocation(file, expression)
  let operands = expression.kind == .and ? expression.operands : expression.operands
  if expression.isBulleted == true {
    return .opAppl(
      applyBuiltin(
        generation, name: expression.kind == .and ? "$ConjList" : "$DisjList",
        operands: operands.map { .expr(generateExpression(generation, $0)) },
        location: location))
  }
  let span = expressionSpan(file, expression)
  let name = expression.kind == .and ? "\\land" : "\\lor"
  var left = generateExpression(generation, operands[0])
  for index in 1..<operands.count {
    let operand = operands[index]
    let operandSpan = getOperandSpan(file, operand)
    let end = index == operands.count - 1 ? span.end : operandSpan.end
    left = .opAppl(
      applyBuiltin(
        generation, name: name,
        operands: [.expr(left), .expr(generateExpression(generation, operand))],
        location: getSpanLocation(file, TokenSpan(start: span.start, end: end))))
  }
  return left
}

private func findTokenBefore(_ file: SourceFile, _ index: Int, _ text: String) -> Int {
  if index >= 0 {
    for current in stride(from: index, through: 0, by: -1) where isToken(file, current, text) {
      return current
    }
  }
  return index
}

private func generateCase(
  _ generation: ModuleGeneration, _ expression: SyntaxExpression
) -> ExprNode {
  let file = generation.file!
  let span = expressionSpan(file, expression)
  var arms: [ExprOrOpArgNode] = []
  for (index, arm) in expression.arms.enumerated() {
    let condition = getOperandSpan(file, arm.condition)
    let isLast = index == expression.arms.count - 1 && expression.other == nil
    let body = getOperandSpan(file, arm.body)
    let operands = [
      generateExpression(generation, arm.condition),
      generateExpression(generation, arm.body),
    ]
    arms.append(
      .expr(
        .opAppl(
          applyBuiltin(
            generation, name: "$Pair", operands: operands.map { .expr($0) },
            location: getSpanLocation(
              file,
              TokenSpan(start: condition.start, end: isLast ? span.end : body.end))))))
  }
  if let other = expression.other {
    let body = getOperandSpan(file, other)
    let otherIndex = findTokenBefore(file, body.start, "OTHER")
    arms.append(
      .expr(
        .opAppl(
          applyBuiltin(
            generation, name: "$Pair", operands: [nil, .expr(generateExpression(generation, other))],
            location: getSpanLocation(file, TokenSpan(start: otherIndex, end: span.end))))))
  }
  return .opAppl(
    applyBuiltin(generation, name: "$Case", operands: arms, location: getSpanLocation(file, span)))
}

func findNameOrKeyword(_ file: SourceFile, _ start: Int, _ name: String) -> Int {
  for index in start..<file.tokens.count where file.tokens[index].text == name && file.tokens[index].kind != .string {
    return index
  }
  return start
}

private func generateExcept(
  _ generation: ModuleGeneration, _ expression: SyntaxExpression
) -> ExprNode {
  let file = generation.file!
  let span = expressionSpan(file, expression)
  let location = getSpanLocation(file, span)
  var operands: [ExprOrOpArgNode] = [.expr(generateExpression(generation, expression.function!))]
  let exceptNode = applyBuiltin(
    generation, name: "$Except", operands: operands, location: location)
  let functionSpan = expressionSpan(file, expression.function!)
  var cursor = findToken(file, functionSpan.end + 1, span.end, "EXCEPT") + 1
  for update in expression.updates {
    let bang = findToken(file, cursor, span.end, "!")
    let valueSpan = getOperandSpan(file, update.value)
    let specLocation = getSpanLocation(file, TokenSpan(start: bang, end: valueSpan.end))
    var pathCursor = bang + 1
    let components: [ExprNode] = update.path.map { step in
      if step.kind == .field {
        let nameIndex = findNameOrKeyword(file, pathCursor, step.name ?? "")
        pathCursor = nameIndex + 1
        return createString(generation, value: step.name ?? "", location: getTokenLocation(file, nameIndex))
      }
      let open = findToken(file, pathCursor, span.end, "[")
      pathCursor = getMatchingIndex(file, open) + 1
      if step.args.count == 1 { return generateExpression(generation, step.args[0]) }
      return .opAppl(
        applyBuiltin(
          generation, name: "$Tuple",
          operands: step.args.map { .expr(generateExpression(generation, $0)) },
          location: getSpanLocation(file, expressionSpan(file, step.tupleRange))))
    }
    let sequence = applyBuiltin(
      generation, name: "$Seq", operands: components.map { .expr($0) }, location: specLocation)
    let pair = applyBuiltin(
      generation, name: "$Pair", operands: [.expr(.opAppl(sequence))], location: specLocation)
    generation.exceptSpecStack.append(pair)
    generation.exceptStack.append(exceptNode)
    pair.operands.append(.some(.expr(generateExpression(generation, update.value))))
    generation.exceptSpecStack.removeLast()
    generation.exceptStack.removeLast()
    operands.append(.expr(.opAppl(pair)))
    cursor = valueSpan.end + 1
  }
  exceptNode.operands = operands.map { Optional($0) }
  return .opAppl(exceptNode)
}

private func generateRecordFields(
  _ generation: ModuleGeneration,
  operator: String,
  expression: SyntaxExpression
) -> ExprNode {
  let file = generation.file!
  let span = expressionSpan(file, expression)
  var cursor = span.start + 1
  var pairs: [ExprOrOpArgNode] = []
  for (fieldIndex, field) in expression.fields.enumerated() {
    let nameIndex = findNameOrKeyword(file, cursor, field.name)
    let valueSpan = getOperandSpan(file, field.value)
    cursor = valueSpan.end + 1
    if expression.fields.prefix(fieldIndex).contains(where: { $0.name == field.name }) {
      generation.addError(
        messageLocation(getTokenLocation(file, nameIndex)), "Non-unique fields in constructor.")
    }
    let nameNode = createString(
      generation, value: field.name, location: getTokenLocation(file, nameIndex))
    pairs.append(
      .expr(
        .opAppl(
          applyBuiltin(
            generation, name: "$Pair",
            operands: [.expr(nameNode), .expr(generateExpression(generation, field.value))],
            location: getSpanLocation(file, TokenSpan(start: nameIndex, end: valueSpan.end))))))
  }
  let record = applyBuiltin(
    generation, name: `operator`, operands: pairs, location: getSpanLocation(file, span))
  generation.currentModule.records.append(record)
  return .opAppl(record)
}

private func generateChoose(
  _ generation: ModuleGeneration, _ expression: SyntaxExpression
) -> ExprNode {
  let file = generation.file!
  let span = expressionSpan(file, expression)
  let location = getSpanLocation(file, span)
  return withContext(generation, SanyContext()) {
    let pattern = expression.pattern!
    let names = pattern.kind == .name ? [pattern.name ?? ""] : pattern.names
    if expression.set == nil {
      let indexes = findNameTokens(file, span.start, span.end, names)
      let params = names.enumerated().map { index, name in
        createFormalParam(
          generation, name: name, arity: 0,
          location: getTokenLocation(
            file, pattern.kind == .name ? span.start : (index < indexes.count ? indexes[index] : span.start)),
          isAdded: true)
      }
      let body = generateWithParams(generation, params, expression.body!)
      return .opAppl(
        applyBuiltin(
          generation, name: "$UnboundedChoose", operands: [.expr(body)], location: location,
          binding: OpApplBinding(unbounded: params)))
    }
    let range = generateExpression(generation, expression.set!)
    let setSpan = expressionSpan(file, expression.set!)
    let indexes = findNameTokens(file, span.start, setSpan.start, names)
    let params = names.enumerated().map { index, name in
      createFormalParam(
        generation, name: name, arity: 0,
        location: getTokenLocation(file, index < indexes.count ? indexes[index] : span.start),
        isAdded: true)
    }
    let body = generateWithParams(generation, params, expression.body!)
    return .opAppl(
      applyBuiltin(
        generation, name: "$BoundedChoose", operands: [.expr(body)], location: location,
        binding: OpApplBinding(
          bounded: [params], tupleOrs: [pattern.kind == .tuple], ranges: [range])))
  }
}

private func getUnresolvedOperator(
  _ generation: ModuleGeneration, _ expression: SyntaxExpression
) -> (index: Int, name: String, fixity: String)? {
  let operatorName = expression.operatorName ?? ""
  if isIdentifier(operatorName) || isSelector(operatorName) || expression.args.count > 2 {
    return nil
  }
  if resolveSymbol(generation.contexts, name: Operators.canonical(operatorName)) != nil {
    return nil
  }
  let file = generation.file!
  let span = expressionSpan(file, expression)
  if file.tokens[span.start].text == operatorName && isToken(file, span.start + 1, "(") {
    return nil
  }
  let firstSpan = getOperandSpan(file, expression.args[0])
  let isPrefix = expression.args.count == 1 && firstSpan.start != span.start
  let index = isPrefix ? span.start : firstSpan.end + 1
  let text = getTokenSource(file, index)
  return (
    index: index,
    name: isPrefix && text == "-" ? "-." : text,
    fixity: isPrefix ? "prefix" : expression.args.count == 2 ? "infix" : "postfix"
  )
}

@_optimize(none)
func generateExpression(
  _ generation: ModuleGeneration, _ expression: SyntaxExpression
) -> ExprNode {
  let file = generation.file!
  let location = getLocation(file, expression)
  let span = expressionSpan(file, expression)
  switch expression.kind {
  case .number:
    let text = expression.text ?? String(expression.value)
    return .numeral(NumeralNode(id: generation.getId(), value: decimalString(text), location: location))
  case .decimal:
    let text = expression.text ?? ""
    let parts = text.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
    let integral = parts.first ?? "0"
    let fractional = parts.count > 1 ? parts[1] : ""
    let mantissa = (integral + fractional).replacingOccurrences(of: "^0+", with: "", options: .regularExpression)
    let isLong = mantissa.count <= 19 && UInt64(mantissa) ?? UInt64.max <= UInt64(Int64.max)
    return .decimal(
      DecimalNode(
        id: generation.getId(), mantissa: mantissa.isEmpty ? "0" : mantissa,
        exponent: isLong ? String(-fractional.count) : String(fractional.count),
        integralPart: integral, fractionalPart: fractional, location: location))
  case .string:
    return createString(generation, value: expression.stringValue ?? "", location: location)
  case .identifier:
    let node = generateSelectorExpression(generation, expression)
    checkRecursion(generation, .opAppl(node))
    return .opAppl(node)
  case .apply:
    if let unresolved = getUnresolvedOperator(generation, expression) {
      generation.addError(
        messageLocation(getTokenLocation(file, unresolved.index)),
        "Could not find declaration or definition of symbol '\(unresolved.name)'.")
      generation.addError(
        messageLocation(location),
        "Couldn't resolve \(unresolved.fixity) operator symbol `\(unresolved.name)'.")
      let node = createNullNode(generation)
      node.nullKind = .absent
      return .opAppl(node)
    }
    let node = generateSelectorExpression(generation, expression)
    let opName = expression.operatorName ?? ""
    if isSelector(opName) || isIdentifier(opName) {
      checkRecursion(generation, .opAppl(node))
    }
    return .opAppl(node)
  case .bracket:
    generation.addError(
      messageLocation(getTokenLocation(file, span.start)), "Unsupported expression type `['.")
    let node = createNullNode(generation)
    node.nullKind = .absent
    return .opAppl(node)
  case .operatorReference, .lambda:
    let token = file.tokens[span.start]
    let name = expression.operatorName ?? token.text
    let symbol = resolveSymbol(generation.contexts, name: Operators.canonical(name))
    let message: String
    if token.text == "LAMBDA" {
      message = "LAMBDA expression used where an expression is required."
    } else if symbol == nil {
      message = "Could not find declaration or definition of symbol '\(expression.spelling ?? name)'."
    } else {
      message = "The operator \(Operators.canonical(name)) requires \(getSymbolArity(symbol!)) arguments."
    }
    generation.addError(messageLocation(location), message)
    let node = createNullNode(generation)
    node.nullKind = .absent
    return .opAppl(node)
  case .and, .or:
    return generateJunction(generation, expression)
  case .prime:
    return .opAppl(
      applyBuiltin(
        generation, name: "'",
        operands: [.expr(generateExpression(generation, expression.expression!))], location: location))
  case .unchanged:
    return .opAppl(
      applyBuiltin(
        generation, name: "UNCHANGED",
        operands: [.expr(generateExpression(generation, expression.expression!))], location: location))
  case .enabled:
    return .opAppl(
      applyBuiltin(
        generation, name: "ENABLED",
        operands: [.expr(generateExpression(generation, expression.expression!))], location: location))
  case .always:
    return .opAppl(
      applyBuiltin(
        generation, name: "[]",
        operands: [.expr(generateExpression(generation, expression.expression!))], location: location))
  case .eventually:
    return .opAppl(
      applyBuiltin(
        generation, name: "<>",
        operands: [.expr(generateExpression(generation, expression.expression!))], location: location))
  case .ifThenElse:
    return .opAppl(
      applyBuiltin(
        generation, name: "$IfThenElse",
        operands: [
          .expr(generateExpression(generation, expression.condition!)),
          .expr(generateExpression(generation, expression.consequent!)),
          .expr(generateExpression(generation, expression.alternative!)),
        ], location: location))
  case .caseOf:
    return generateCase(generation, expression)
  case .letIn:
    return .letIn(generation.generateLet?(expression) ?? generateLet(generation, expression))
  case .forall, .exists:
    return generateBoundApplication(
      generation,
      name: expression.kind == .forall ? "$BoundedForall" : "$BoundedExists",
      bounds: expression.bounds, searchStart: span.start, body: expression.body!, location: location)
  case .unboundedQuantifier:
    let bodySpan = expressionSpan(file, expression.body!)
    let indexes = findNameTokens(file, span.start, bodySpan.start, expression.names ?? [])
    let name: String
    if expression.isTemporal == true {
      name = expression.quantifier == .forall ? "$TemporalForall" : "$TemporalExists"
    } else {
      name = expression.quantifier == .forall ? "$UnboundedForall" : "$UnboundedExists"
    }
    return withContext(generation, SanyContext()) {
      let params = (expression.names ?? []).enumerated().map { index, paramName in
        createFormalParam(
          generation, name: paramName, arity: 0,
          location: getTokenLocation(file, index < indexes.count ? indexes[index] : span.start),
          isAdded: true)
      }
      let body = generateWithParams(generation, params, expression.body!)
      return .opAppl(
        applyBuiltin(
          generation, name: name, operands: [.expr(body)], location: location,
          binding: OpApplBinding(unbounded: params)))
    }
  case .choose:
    return generateChoose(generation, expression)
  case .setEnumeration:
    return .opAppl(
      applyBuiltin(
        generation, name: "$SetEnumerate",
        operands: expression.elements.map { .expr(generateExpression(generation, $0)) },
        location: location))
  case .tuple:
    return .opAppl(
      applyBuiltin(
        generation, name: "$Tuple",
        operands: expression.elements.map { .expr(generateExpression(generation, $0)) },
        location: location))
  case .setFilter:
    let bound = expression.bound!
    let range = generateExpression(generation, bound.set)
    return withContext(generation, SanyContext()) {
      let bounds = generateBoundsWithRanges(generation, [bound], searchStart: span.start, ranges: [range])
      let body = generateWithParams(generation, bounds.bounded.flatMap { $0 }, expression.predicate!)
      return .opAppl(
        applyBuiltin(
          generation, name: "$SubsetOf", operands: [.expr(body)], location: location,
          binding: OpApplBinding(
            bounded: bounds.bounded, tupleOrs: bounds.tupleOrs, ranges: bounds.ranges)))
    }
  case .setMap:
    return generateBoundApplication(
      generation, name: "$SetOfAll", bounds: expression.bounds,
      searchStart: expressionSpan(file, expression.expression!).end + 1,
      body: expression.expression!, location: location)
  case .functionConstruction:
    return generateBoundApplication(
      generation, name: "$FcnConstructor", bounds: expression.bounds,
      searchStart: span.start, body: expression.body!, location: location)
  case .functionSet:
    return .opAppl(
      applyBuiltin(
        generation, name: "$SetOfFcns",
        operands: [
          .expr(generateExpression(generation, expression.domain!)),
          .expr(generateExpression(generation, expression.range!)),
        ], location: location))
  case .record:
    return generateRecordFields(generation, operator: "$RcdConstructor", expression: expression)
  case .recordSet:
    return generateRecordFields(generation, operator: "$SetOfRcds", expression: expression)
  case .except:
    return generateExcept(generation, expression)
  case .enabledVariable:
    generation.addError(messageLocation(location), "Expected an expression")
    return .opAppl(createNullNode(generation))
  case .exceptAt:
    guard let except = generation.exceptStack.last, let component = generation.exceptSpecStack.last else {
      generation.addError(messageLocation(location), "@ used where its meaning is not defined.")
      return .opAppl(createNullNode(generation))
    }
    return .at(AtNode(id: generation.getId(), except: except, component: component, location: component.location))
  case .functionApplication:
    let functionNode = generateExpression(generation, expression.function!)
    if isAbsent(functionNode) { return functionNode }
    checkRecursion(generation, functionNode)
    var operatorNode: OpDefNode? = nil
    if case .opAppl(let app) = functionNode, case .opDef(let definition) = app.operator,
      definition.defKind == .userDefined
    {
      operatorNode = definition
    }
    if let body = operatorNode?.body, case .opAppl(let bodyApp) = body,
      bodyApp.operator.name == "$NonRecursiveFcnSpec" || bodyApp.operator.name == "$RecursiveFcnSpec"
    {
      let paramCount = (bodyApp.bounded ?? []).enumerated().reduce(0) { count, entry in
        count + ((bodyApp.tupleOrs?[entry.offset] ?? false) ? 1 : entry.element.count)
      }
      if expression.args.count >= 2 && paramCount != expression.args.count {
        generation.addError(
          messageLocation(location),
          "Function '\(operatorNode?.name ?? "")' is defined with \(paramCount) parameters, but is applied to \(expression.args.count) arguments.")
        return .opAppl(createNullNode(generation))
      }
    }
    let argument: ExprNode
    if expression.args.count == 1 {
      argument = generateExpression(generation, expression.args[0])
    } else {
      argument = .opAppl(
        applyBuiltin(
          generation, name: "$Tuple",
          operands: expression.args.map { .expr(generateExpression(generation, $0)) },
          location: location))
    }
    return .opAppl(
      applyBuiltin(
        generation, name: "$FcnApply", operands: [.expr(functionNode), .expr(argument)],
        location: location))
  case .fieldAccess:
    let record = generateExpression(generation, expression.record!)
    return .opAppl(
      applyBuiltin(
        generation, name: "$RcdSelect",
        operands: [
          .expr(record),
          .expr(
            createString(
              generation, value: expression.field ?? "",
              location: getTokenLocation(file, span.end))),
        ], location: location))
  case .product:
    return .opAppl(
      applyBuiltin(
        generation, name: "$CartesianProd",
        operands: expression.factors.map { .expr(generateExpression(generation, $0)) },
        location: location))
  case .boxAction, .angleAction:
    return .opAppl(
      applyBuiltin(
        generation,
        name: expression.kind == .boxAction ? "$SquareAct" : "$AngleAct",
        operands: [
          .expr(generateExpression(generation, expression.action!)),
          .expr(generateExpression(generation, expression.subscript!)),
        ], location: location))
  case .weakFairness, .strongFairness:
    return .opAppl(
      applyBuiltin(
        generation,
        name: expression.kind == .weakFairness ? "$WF" : "$SF",
        operands: [
          .expr(generateExpression(generation, expression.subscript!)),
          .expr(generateExpression(generation, expression.action!)),
        ], location: location))
  case .label:
    return .label(
      generateLabel(
        generation, name: expression.name ?? "", location: location,
        generateBody: { .expr(.expr(generateExpression(generation, expression.body!))) },
        generateParams: {
          let bodySpan = expressionSpan(file, expression.body!)
          let paramIndexes = findNameTokens(
            file, span.start + 1, bodySpan.start, expression.params)
          return expression.params.enumerated().map { index, name in
            if let symbol = resolveSymbol(generation.contexts, name: name),
              case .formalParam(let parameter) = symbol
            {
              return parameter
            }
            let paramLocation = getTokenLocation(
              file, index < paramIndexes.count ? paramIndexes[index] : span.start)
            generation.addError(
              messageLocation(paramLocation),
              "Illegal parameter \(name) of label `\(expression.name ?? "")'.")
            return createFormalParam(
              generation, name: name, arity: 0, location: paramLocation, isAdded: false)
          }
        }))
  case .subexpression:
    return .opAppl(generateSelectorExpression(generation, expression))
  case .selection:
    return generateExpression(generation, expression.expression!)
  }
}

private func generateBoundsWithRanges(
  _ generation: ModuleGeneration,
  _ bounds: [SyntaxBound],
  searchStart: Int,
  ranges: [ExprNode]
) -> BoundSymbols {
  let groups = getBoundGroups(bounds)
  var cursor = searchStart
  let file = generation.file!
  let bounded: [[FormalParamNode]] = groups.map { group in
    let setSpan = expressionSpan(file, group[0].set)
    let names = group.flatMap { bound -> [String] in
      bound.pattern.kind == .name ? [bound.pattern.name ?? ""] : bound.pattern.names
    }
    let indexes = findNameTokens(file, cursor, setSpan.start, names)
    cursor = setSpan.end + 1
    return names.enumerated().map { index, name in
      createFormalParam(
        generation, name: name, arity: 0,
        location: getTokenLocation(file, index < indexes.count ? indexes[index] : cursor),
        isAdded: true)
    }
  }
  return BoundSymbols(
    bounded: bounded,
    tupleOrs: groups.map { $0[0].pattern.kind == .tuple },
    ranges: ranges)
}

private func createNullLabel(_ generation: ModuleGeneration) -> LabelNode {
  let body = createNullNode(generation)
  return LabelNode(
    id: body.id, name: "nullLabelNode", params: [],
    body: .expr(.expr(.opAppl(body))), labels: [:], isAssumeProve: false,
    location: body.location)
}

func generateLabel(
  _ generation: ModuleGeneration,
  name: String,
  location: SanyLocation,
  generateBody: () -> LevelNode,
  generateParams: () -> [FormalParamNode] = { [] }
) -> LabelNode {
  guard !generation.labelScopes.isEmpty else {
    generation.addError(messageLocation(location), "Label not in definition or proof step.")
    return createNullLabel(generation)
  }
  let scopeIndex = generation.labelScopes.count - 1
  if generation.assumeProveState.isDeclared.count > 2 {
    let end = min(generation.assumeProveState.depth + 1, generation.assumeProveState.isDeclared.count - 1)
    if end >= 2 && generation.assumeProveState.isDeclared[2...end].contains(true) {
      generation.addError(
        messageLocation(location),
        "Label not allowed within scope of declaration in nested ASSUME/PROVE.")
      return createNullLabel(generation)
    }
  }
  if !generation.exceptStack.isEmpty && !generation.exceptSpecStack.isEmpty {
    generation.addError(
      messageLocation(location), "Labels inside EXCEPT clauses are not yet implemented.")
    return createNullLabel(generation)
  }
  pushLabelScope(generation)
  let body = generateBody()
  let labels = popLabels(generation)
  let params = generateParams()
  let label = LabelNode(
    id: generation.getId(), name: name, params: params, body: body, labels: labels,
    isAssumeProve: isAssumeProveBody(body), location: location)
  var named = Set<ObjectIdentifier>()
  for param in params {
    let id = ObjectIdentifier(param)
    if named.contains(id) {
      generation.addError(
        messageLocation(location),
        "Repeated formal parameter \(param.name) \nin label `\(label.name)'.")
    }
    named.insert(id)
  }
  for param in generation.labelScopes[scopeIndex].params.flatMap { $0 } {
    if named.remove(ObjectIdentifier(param)) == nil {
      generation.addError(
        messageLocation(location),
        "Label \(label.name) must contain formal parameter `\(param.name)'.")
    }
  }
  if !named.isEmpty {
    let extras = params.filter { named.contains(ObjectIdentifier($0)) }
      .map { "\($0.name)  " }.joined()
    generation.addError(
      messageLocation(location),
      "Label \(label.name) declares extra parameter(s)  \(extras)")
  }
  if generation.labelScopes[scopeIndex].labels[label.name] != nil {
    generation.addError(
      messageLocation(location), "Duplicate label `\(label.name)'.")
  } else {
    generation.labelScopes[scopeIndex].labels[label.name] = label
  }
  if let goal = generation.assumeProveState.goal {
    generation.labelGoals[ObjectIdentifier(label)] = LabelGoal(
      scope: goal, clause: generation.assumeProveState.goalClause)
  }
  return label
}

private func isAssumeProveBody(_ body: LevelNode) -> Bool {
  if case .assumeProve = body { return true }
  return false
}

private extension Array {
  subscript(safe index: Int) -> Element? {
    indices.contains(index) ? self[index] : nil
  }
}
