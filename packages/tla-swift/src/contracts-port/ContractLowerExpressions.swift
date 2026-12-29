/// tla-ts src/contracts/lower.ts
import Foundation

extension Lowering {
  func getBoundNames(_ outer: any ContractNode, _ scope: ContractScope) -> [String] {
    var names: [String] = []

    func visit(_ node: any ContractNode) -> Bool? {
      if node is any ContractIdentifier,
        let symbol = getValueSymbol(checker, node),
        let local = scope.locals.get(ObjectIdentifier(symbol)),
        local.moment == nil,
        local.constant == nil
      {
        if let fields = local.fields {
          names.append(contentsOf: fields.entries.map(\.value.text))
        } else if let elements = local.elements {
          names.append(contentsOf: elements.map(\.text))
        } else {
          names.append(local.text)
        }
      }
      return node.forEachChild(visit)
    }

    _ = visit(outer)
    return names
  }

  func lowerInstance(
    _ definition: ContractModuleDefinition,
    _ specFile: SpecFile,
    _ node: any ContractCallExpression,
    _ scope: ContractScope,
    _ writer: ContractWriterHandle
  ) throws -> ContractTerm {
    guard case .operator(let opDef) = definition else {
      throw TlaTypeScriptError("Call a formula of the other module", node)
    }
    let isState = opDef.lambda.parameters.map { isStateParameter($0, specFile) }
    let states = node.arguments.enumerated().compactMap { index, arg in
      index < isState.count && isState[index] ? arg : nil
    }
    let rest = node.arguments.enumerated().compactMap { index, arg in
      index < isState.count && isState[index] ? nil : arg
    }
    let moments = states.map { getReads($0, scope) }
    var atCurrent = freeze(scope) { $0.moment == .current || $0.reads != nil }
    let atCurrentLocals = ContractTerms()
    for entry in scope.locals.entries {
      let term = entry.value
      atCurrentLocals.set(
        entry.key,
        term.moment == .next
          ? writer.current
          : getStaleTerm(term, term.moment == .current || term.reads != nil))
    }
    atCurrent.locals = atCurrentLocals
    let isPrimed = states.count == 1 && moments.first == .next
    let mapping = try lower(states[0], isPrimed ? atCurrent : scope)
    let isAligned: Bool
    if states.count < 2 {
      isAligned = true
    } else if moments[0] != .next {
      isAligned = try lower(states[1], atCurrent).text == mapping.text
    } else {
      isAligned = false
    }
    guard isAligned, let mappingFields = mapping.fields else {
      throw TlaTypeScriptError(
        "Map both states of the other module in the same way, as { variable: expression }", node)
    }
    let hasBadArg = rest.contains { argument in
      getReads(argument, scope) != nil && (isPrimed || isTemporal(program, opDef))
    }
    if hasBadArg {
      throw TlaTypeScriptError(
        "Bind this value with TLA.forall first: TLA+ would read it again in a later state", node)
    }
    let callee = skipWrappers(node.expression)
    let root = (callee as? any ContractPropertyAccessExpression)?.expression
    let rootDefinition = root.flatMap { getDefinition(getValueSymbol(checker, $0))?.definition }
    let constants: OrderedMap<String, ContractTerm>
    if let rootDefinition, case .value(let valueDef) = rootDefinition, valueDef.kind == .instance {
      constants = try lowerInstanceConstants(rootDefinition, scope)
    } else {
      constants = OrderedMap<String, ContractTerm>()
    }
    let instanceName = try writer.defineInstance(
      ContractInstance(
        specFile: specFile,
        name: root?.getText() ?? specFile.moduleName,
        constants: constants,
        variables: mappingFields,
        bound: getBoundNames(states[0], scope)))
    let name = "\(instanceName)!\(definition.name)"
    let applied: ContractTerm
    if rest.isEmpty {
      applied = ContractTerm(value: atom(name))
    } else {
      applied = ContractTerm(
        value: getApplication(name, try rest.map { try lower($0, scope).value }))
    }
    return isPrimed ? ContractTerm(value: atom("\(applied.text)'")) : applied
  }

  func lowerInstanceConstants(
    _ definition: ContractModuleDefinition,
    _ scope: ContractScope
  ) throws -> OrderedMap<String, ContractTerm> {
    let call = skipWrappers(try contractGetPresent(definition.node.initializer))
    let constants: OrderedMap<String, ContractTerm>?
    if let callExpr = call as? any ContractCallExpression, callExpr.arguments.count > 1 {
      var cleared = scope
      cleared.locals = ContractTerms()
      constants = try lower(callExpr.arguments[1], cleared).fields
    } else {
      constants = nil
    }
    guard let constants else {
      throw TlaTypeScriptError(
        "Write this as TLA.INSTANCE(Module, { CONSTANT: value })", definition.node)
    }
    return constants
  }

  func applyDefinition(
    _ definition: ContractModuleDefinition,
    _ specFile: SpecFile,
    _ args: [ContractTerm],
    _ scope: ContractScope,
    _ node: any ContractNode
  ) throws -> ContractTerm {
    if case .contract = definition {
      let writer = try requireWriter(scope, node)
      guard args.count >= 2, args[0].moment == .current, args[1].moment == .next else {
        throw TlaTypeScriptError("Pass a contract the states pre and post", node)
      }
      return ContractTerm(value: atom(try writer.define(definition)))
    }
    guard case .operator(let opDef) = definition else {
      throw TlaTypeScriptError("\(definition.name) isn't a formula", node)
    }
    let parameters = opDef.lambda.parameters
    let states = args.enumerated().compactMap { index, arg in
      index < parameters.count && isStateParameter(parameters[index], specFile) ? arg : nil
    }
    let rest = args.enumerated().compactMap { index, arg in
      index < parameters.count && isStateParameter(parameters[index], specFile) ? nil : arg
    }
    let isReadingModule = states.isEmpty && readsModule(opDef)
    let moments = isReadingModule ? [scope.moduleState?.moment] : states.map(\.moment)
    if isReadingModule && scope.moduleState == nil {
      throw TlaTypeScriptError(
        "\(definition.name) reads the module's variables directly, so a formula over two states can't use it: give it a state parameter",
        node)
    }
    let isReadingLater = rest.contains { $0.reads != nil }
    let isTemporalFormula = isTemporal(program, opDef)
    if isTemporalFormula && isReadingLater {
      throw TlaTypeScriptError(
        "Bind this value with TLA.forall first: TLA+ would read it again in a later state", node)
    }
    let writer = scope.writer
    let isPrimed = moments.count == 1 && moments[0] == .next && !isReadingLater
    let isNamed =
      moments.isEmpty
      || (moments.count == 1 && (moments[0] == .current || isPrimed))
      || (moments.count == 2 && moments[0] == .current && moments[1] == .next)
    if let writer, writer.specFile.file === specFile.file, isNamed {
      let name = try writer.define(definition)
      let applied =
        rest.isEmpty
        ? ContractTerm(value: atom(name))
        : ContractTerm(value: getApplication(name, rest.map(\.value)))
      return isPrimed ? ContractTerm(value: atom("\(applied.text)'")) : applied
    }
    if isTemporalFormula {
      throw TlaTypeScriptError(
        "Pass \(definition.name) the state that the formula around it takes", node)
    }
    try enterDefinition(definition, node)
    defer { running.delete(ObjectIdentifier(definition.symbol)) }
    var bodyScope = scope
    bodyScope.locals = try bindParameters(parameters, args)
    bodyScope.moduleState =
      states.count == 1 ? states[0] : (states.isEmpty ? scope.moduleState : nil)
    let body = try contractGetPresent(opDef.lambda.body)
    return try lowerBody(body, bodyScope)
  }

  func lowerArgument(
    _ argument: any ContractSyntaxExpression,
    _ scope: ContractScope
  ) throws -> ContractTerm {
    let reads = getReads(argument, scope)
    var term: ContractTerm
    if !getType(argument).getCallSignatures().isEmpty {
      term = try formatLambda(try getCallable(argument, scope), scope)
    } else {
      term = try lower(argument, scope)
    }
    term.reads = reads
    return term
  }

  func lowerCall(
    _ node: any ContractCallExpression,
    _ scope: ContractScope
  ) throws -> ContractTerm {
    let callee = skipWrappers(node.expression)
    if let `operator` = contractGetOperatorName(program, callee) {
      return try lowerOperator(`operator`, node, scope)
    }
    if scope.kind == .formula,
      let calleeCall = callee as? any ContractCallExpression,
      contractGetOperatorName(program, calleeCall.expression) == "cdot"
    {
      let moments = try node.arguments.map { try lower($0, scope).moment }
      guard moments.count >= 2, moments[0] == .current, moments[1] == .next else {
        throw TlaTypeScriptError("Pass a composition the states pre and post", node)
      }
      return try lowerComposition(calleeCall, scope, try requireWriter(scope, node))
    }
    let symbol = getValueSymbol(checker, callee)
    let apply: (([ContractTerm]) throws -> ContractTerm)?
    if let symbol, scope.locals.has(ObjectIdentifier(symbol)) {
      apply = try lowerSymbol(symbol, callee, scope).apply
    } else {
      apply = nil
    }
    if let apply {
      return try apply(node.arguments.map { try lowerArgument($0, scope) })
    }
    if let found = getDefinition(symbol) {
      if case .value(let valueDef) = found.definition, valueDef.kind == .constant {
        let name = try lowerSymbol(found.definition.symbol, callee, scope).text
        let args = try node.arguments.map { try lower($0, scope).value }
        return ContractTerm(value: getApplication(name, args))
      }
      let parameters: [any ContractParameterDeclaration]
      if case .operator(let opDef) = found.definition {
        parameters = opDef.lambda.parameters
      } else {
        parameters = []
      }
      if let writer = scope.writer,
        writer.specFile.file !== found.specFile.file,
        parameters.contains(where: { isStateParameter($0, found.specFile) })
      {
        return try lowerInstance(found.definition, found.specFile, node, scope, writer)
      }
      let loweredArgs = try node.arguments.map { argument -> ContractTerm in
        var term = try lowerArgument(argument, scope)
        if term.moment != nil { term.reads = nil }
        return term
      }
      return try applyDefinition(found.definition, found.specFile, loweredArgs, scope, node)
    }
    if scope.kind == .formula,
      let access = callee as? any ContractPropertyAccessExpression,
      checker.isArrayLikeType(getType(access.expression)),
      let result = try lowerArrayMethod(node, access, scope)
    {
      return result
    }
    throw TlaTypeScriptError(
      "A formula \(describeImpurity(node)): tla-ts translates a formula to TLA+ and never runs it",
      node)
  }

  func lowerIndex(
    _ object: ContractTerm,
    _ index: any ContractSyntaxExpression,
    _ type: any ContractType,
    _ scope: ContractScope
  ) throws -> ContractTerm {
    let value = try lower(index, scope)
    if !checker.isArrayLikeType(type) {
      if scope.kind == .code { _ = try getKeySet(checker, type, index) }
      return value
    }
    let claim = getAnd(
      getBinary(AT_LEAST, value.value, getNumber(0)),
      getBinary(LESS, value.value, getLength(object.value)))
    try scope.onIndex?(ContractTerm(value: claim), index)
    return getPosition(value)
  }

  func lowerObject(
    _ node: any ContractObjectLiteralExpression,
    _ scope: ContractScope,
    _ skipped: OrderedSet<String>? = nil
  ) throws -> ContractTerm {
    let visible = node.properties.filter { property in
      let propName: (any ContractPropertyName)?
      if let shorthand = property as? any ContractShorthandPropertyAssignment {
        propName = shorthand.name
      } else if let assign = property as? any ContractPropertyAssignment {
        propName = assign.name
      } else {
        propName = nil
      }
      if let ident = propName as? any ContractIdentifier, skipped?.has(ident.text) == true {
        return false
      }
      return true
    }
    guard let first = visible.first else {
      throw TlaTypeScriptError("TLA+ has no empty record", node)
    }
    let rest = Array(visible.dropFirst())

    func getProperty(
      _ property: any ContractObjectLiteralElement
    ) throws -> (name: any ContractPropertyName, value: ContractTerm) {
      if let shorthand = property as? any ContractShorthandPropertyAssignment {
        let symbol = try contractGetPresent(checker.getShorthandAssignmentValueSymbol(shorthand))
        return (shorthand.name, try lowerSymbol(symbol, shorthand.name, scope))
      }
      guard let assign = property as? any ContractPropertyAssignment else {
        throw TlaTypeScriptError(
          "Write an object as { ...object, [key]: value } or { name: value }", property)
      }
      return (assign.name, try lowerArgument(assign.initializer, scope))
    }

    func getFieldName(_ name: any ContractPropertyName) throws -> String {
      guard let ident = name as? any ContractIdentifier else {
        throw TlaTypeScriptError("tla-ts needs a plain field name here", name)
      }
      if !(try isFieldName(ident.text)) {
        throw TlaTypeScriptError("TLA+ can't name a field \(ident.text): rename it", name)
      }
      return ident.text
    }

    func toEntry(_ property: any ContractObjectLiteralElement) throws -> (String, ContractTerm) {
      let field = try getProperty(property)
      return (try getFieldName(field.name), field.value)
    }

    guard let spread = first as? any ContractSpreadAssignment else {
      let fields = OrderedMap<String, ContractTerm>()
      for property in visible {
        let entry = try toEntry(property)
        fields.set(entry.0, entry.1)
      }
      return getRecord(fields)
    }
    let base = try lower(spread.expression, scope)
    if let baseFields = base.fields {
      let fields = baseFields.copy()
      for property in rest {
        let entry = try toEntry(property)
        fields.set(entry.0, entry.1)
      }
      return getRecord(fields)
    }
    let keys = OrderedSet<String>(getType(spread.expression).getProperties().map(\.name))
    let updates = try rest.map { property -> String in
      let field = try getProperty(property)
      let name = field.name
      if let computed = name as? any ContractComputedPropertyName {
        let type = getType(computed.expression)
        let options = type.isUnionType ? type.unionTypes : [type]
        let isValid = options.allSatisfy { option in
          option.isStringLiteralType
            && option.stringLiteralValue.map { keys.has($0) } == true
        }
        if !isValid {
          throw TlaTypeScriptError(
            "JavaScript adds a key that the object lacks, and EXCEPT doesn't: use TLA.except(object, key, value), or give the key a union type of the object's keys",
            name)
        }
        return "![\(try lower(computed.expression, scope).text)] = \(field.value.text)"
      }
      if !keys.has(name.getText()) {
        throw TlaTypeScriptError(
          "EXCEPT changes a field the object has, so this can't add one", name)
      }
      let key = try getConstant(.string(name.getText()), name)
      return "![\(key.text)] = \(field.value.text)"
    }
    return updates.isEmpty
      ? base
      : ContractTerm(value: atom("[\(base.text) EXCEPT \(updates.joined(separator: ", "))]"))
  }

  func lowerSymbol(
    _ symbol: any ContractSymbol,
    _ node: any ContractSyntaxExpression,
    _ scope: ContractScope
  ) throws -> ContractTerm {
    let symbolId = ObjectIdentifier(symbol)
    let local = scope.locals.get(symbolId) ?? scope.state?.get(symbolId)
    if local?.isStale == true {
      throw TlaTypeScriptError(
        "TLA+ would read \(node.getText()) again in a later state here: take the state as a parameter, (state) => …, or bind the old value with TLA.forall",
        node)
    }
    if let local { return local }
    let definition = getDefinition(symbol)?.definition
    if let definition, case .value(let valueDef) = definition {
      if valueDef.kind == .constant {
        let name = try scope.writer.map { try $0.define(definition) } ?? definition.name
        return ContractTerm(value: simple(name))
      }
      if valueDef.kind == .value {
        if let writer = scope.writer, writer.specFile.definitions.has(symbolId) {
          return ContractTerm(value: simple(try writer.define(definition)))
        }
        try enterDefinition(definition, node)
        defer { running.delete(ObjectIdentifier(definition.symbol)) }
        var cleared = scope
        cleared.locals = ContractTerms()
        return try lower(try contractGetPresent(definition.node.initializer), cleared)
      }
    }
    if definition == nil,
      let declaration = symbol.valueDeclaration as? any ContractVariableDeclaration,
      declaration.parent?.parent?.parent is any ContractSourceFile,
      let initializer = declaration.initializer,
      declaration.nodeFlags.contains(.const),
      program.sourceFiles.contains(where: { $0 === declaration.getSourceFile() })
    {
      var cleared = scope
      cleared.locals = ContractTerms()
      return try lower(initializer, cleared)
    }
    throw TlaTypeScriptError(
      "tla-ts can't read \(node.getText()) here: it knows the state, the constants, and the parameters",
      node)
  }

  func withGuard(_ scope: ContractScope, _ guardValue: ContractValue) -> ContractScope {
    guard let onIndex = scope.onIndex else { return scope }
    var updated = scope
    updated.onIndex = { claim, node in
      try onIndex(ContractTerm(value: getImplication(guardValue, claim.value)), node)
    }
    return updated
  }

  func lowerInstanceOf(
    _ node: any ContractBinaryExpression,
    _ scope: ContractScope
  ) throws -> ContractTerm {
    let targetSymbol = try contractGetPresent(getValueSymbol(checker, node.right))
    let type = checker.getDeclaredTypeOfSymbol(targetSymbol)

    func isBelow(_ derived: any ContractType) -> Bool {
      if let derivedSymbol = derived.symbol, let typeSymbol = type.symbol,
        derivedSymbol === typeSymbol
      {
        return true
      }
      return (derived.getBaseTypes() ?? []).contains(where: isBelow)
    }

    var names: [String] = []
    for file in program.sourceFiles {
      for statement in file.statements {
        if let classDecl = statement as? any ContractClassDeclaration,
          let name = classDecl.name,
          isBelow(getType(classDecl))
        {
          names.append(name.text)
        }
      }
    }
    let typeName = type.symbol?.name ?? ""
    let standard = contractStandardErrors.filter { $0 == typeName || typeName == "Error" }
    let options = try (standard + names).map {
      ContractTerm(value: try getConstant(.string($0), node))
    }
    let value = try lower(node.left, scope)
    if options.isEmpty {
      throw TlaTypeScriptError("tla-ts knows errors by their class: name an error class", node)
    }
    if let constant = value.constant {
      return ContractTerm(value: options.contains { $0.constant == constant } ? TRUE : FALSE)
    }
    if options.count == 1 { return getPlainEqual(value, options[0]) }
    let setText = options.map(\.text).joined(separator: ", ")
    return ContractTerm(value: getBinary(MEMBER, value.value, atom("{\(setText)}")))
  }

  func isNegation(_ node: any ContractSyntaxExpression) -> Bool {
    guard let prefix = skipWrappers(node) as? any ContractPrefixUnaryExpression else {
      return false
    }
    return prefix.operatorKind == .exclamationToken
  }

  func isGhostUpdate(_ node: any ContractSyntaxExpression, _ scope: ContractScope) -> Bool {
    guard let access = skipWrappers(node) as? any ContractPropertyAccessExpression else {
      return false
    }
    guard let symbol = getValueSymbol(checker, access.expression),
      let state = scope.locals.get(ObjectIdentifier(symbol))
    else {
      return false
    }
    return state.moment != nil && scope.erasedGhosts?.has(access.name.text) == true
  }

  func lowerBinary(
    _ node: any ContractBinaryExpression,
    _ scope: ContractScope
  ) throws -> ContractTerm {
    let kind = node.operatorTokenKind
    let leftType = getType(node.left)
    let rightType = getType(node.right)
    if kind == .ampersandAmpersandToken || kind == .barBarToken {
      if !isBooleanType(leftType) || !isBooleanType(rightType) {
        throw TlaTypeScriptError(
          "tla-ts needs a boolean on both sides of \(node.operatorTokenText)", node)
      }
      let left = try lower(node.left, scope)
      let isAnd = kind == .ampersandAmpersandToken
      let right = try lower(node.right, withGuard(scope, isAnd ? left.value : getNot(left.value)))
      if isAnd { return ContractTerm(value: getAnd(left.value, right.value)) }
      let isChained =
        (node.parent as? any ContractBinaryExpression).map { $0.operatorTokenKind == kind } ?? false
      if isNegation(node.left) && !isChained {
        return ContractTerm(value: getImplication(getNot(left.value), right.value))
      }
      return ContractTerm(value: getOr(left.value, right.value))
    }
    if kind == .equalsEqualsEqualsToken || kind == .exclamationEqualsEqualsToken {
      if isGhostUpdate(node.left, scope) || isGhostUpdate(node.right, scope) {
        return ContractTerm(value: TRUE)
      }
      let isEqual = getPlainEqual(try lower(node.left, scope), try lower(node.right, scope))
      if !isPrimitiveType(leftType) || !isPrimitiveType(rightType) {
        let message =
          scope.kind == .code
          ? "JavaScript compares objects by reference, which tla-ts doesn't model: compare their fields"
          : "JavaScript compares objects by reference, and TLA+ by value: write \(kind == .equalsEqualsEqualsToken ? "" : "!")TLA.eq(\(node.left.getText()), \(node.right.getText()))"
        throw TlaTypeScriptError(message, node)
      }
      return kind == .equalsEqualsEqualsToken
        ? isEqual
        : ContractTerm(value: getNot(isEqual.value))
    }
    if kind == .instanceOfKeyword && scope.kind == .formula {
      return try lowerInstanceOf(node, scope)
    }
    if kind == .asteriskAsteriskToken && scope.kind == .formula
      && isNumberType(leftType) && isNumberType(rightType)
    {
      return getGuarded(
        "^", try lower(node.left, scope).value, try lower(node.right, scope).value, 6)
    }
    let comparison = contractComparisonOperators[kind]
    let `operator` = comparison ?? contractArithmeticOperators[kind]
    guard let `operator`, isNumberType(leftType), isNumberType(rightType) else {
      let message =
        (kind == .slashToken || kind == .percentToken)
        ? "JavaScript rounds / and % differently from TLA+\(scope.kind == .code ? ", so tla-ts can't prove them" : ": write TLA.div, TLA.mod or TLA.divide")"
        : "tla-ts can't translate \(node.getText()) to TLA+"
      throw TlaTypeScriptError(message, node)
    }
    let left = try lower(node.left, scope)
    let right = try lower(node.right, scope)
    return comparison == nil
      ? ContractTerm(value: getPlainBinary(`operator`, left.value, right.value))
      : ContractTerm(value: getBinary(`operator`, left.value, right.value))
  }

  func lowerAccess(
    _ node: any ContractPropertyAccessExpression,
    _ scope: ContractScope
  ) throws -> ContractTerm {
    if let `operator` = contractGetOperatorName(program, node) {
      if `operator` == "Real" { try requireWriter(scope, node).useReals() }
      if !["Nat", "Int", "Real", "BOOLEAN", "STRING"].contains(`operator`) {
        throw TlaTypeScriptError("Call TLA.\(`operator`)", node)
      }
      return ContractTerm(value: simple(`operator`))
    }
    if isModuleAccess(node) {
      let symbol = try contractGetPresent(getValueSymbol(checker, node.name))
      if let variable = scope.moduleState?.fields?.get(symbol.name), getDefinition(symbol) == nil {
        return variable
      }
      if getDefinition(symbol) == nil,
        let declaration = symbol.valueDeclaration as? any ContractVariableDeclaration,
        !declaration.nodeFlags.contains(.const)
      {
        throw TlaTypeScriptError(
          "Read \(node.name.text) from pre or post: \(node.getText()) doesn't say which state it means",
          node)
      }
      return try lowerSymbol(symbol, node, scope)
    }
    let type = getType(node.expression)
    let object = try lower(node.expression, scope)
    if checker.isArrayLikeType(type) && node.name.text == "length" {
      if let elements = object.elements {
        return ContractTerm(value: getNumber(Int64(elements.count)))
      }
      return ContractTerm(value: getLength(object.value))
    }
    if isPrimitiveType(type) || checker.isArrayLikeType(type) {
      throw TlaTypeScriptError("tla-ts can't translate \(node.getText()) to TLA+", node)
    }
    return try getField(object, node.name.text, node)
  }

  func lowerArray(
    _ node: any ContractArrayLiteralExpression,
    _ scope: ContractScope
  ) throws -> ContractTerm {
    if !node.elements.contains(where: { $0 is any ContractSpreadElement }) {
      return getKnownTuple(try node.elements.map { try lower($0, scope) })
    }
    var joined = ContractTerm(value: simple("<<>>"))
    for element in node.elements {
      if let spread = element as? any ContractSpreadElement {
        let value = try lower(spread.expression, scope)
        joined =
          joined.text == "<<>>"
          ? value
          : ContractTerm(
            value: atom("(\(getBinary(CONCATENATION, joined.value, value.value).text))"))
      } else {
        let value = try lower(element, scope)
        joined =
          joined.text == "<<>>"
          ? ContractTerm(value: getTuple([value.value]))
          : ContractTerm(value: getApplication("Append", [joined.value, value.value]))
      }
    }
    return joined
  }

  func lower(
    _ outer: any ContractSyntaxExpression,
    _ scope: ContractScope
  ) throws -> ContractTerm {
    let node = skipWrappers(outer)
    if let evaluated = scope.evaluated?.get(ObjectIdentifier(node)) {
      return evaluated
    }
    if let number = node as? any ContractNumericLiteral {
      guard let safe = parseSafeIntegerLiteral(number.text) else {
        throw TlaTypeScriptError(
          "tla-ts reads a number literal as an integer below 2^53: write TLA.divide(a, b) or a ** b",
          node)
      }
      return ContractTerm(value: getNumber(safe))
    }
    if let stringLiteral = node as? any ContractStringLiteralLike {
      return ContractTerm(value: try getConstant(.string(stringLiteral.text), node))
    }
    if node.kind == .trueKeyword { return ContractTerm(value: TRUE) }
    if node.kind == .falseKeyword { return ContractTerm(value: FALSE) }
    if node is any ContractIdentifier {
      return try lowerSymbol(try contractGetPresent(getValueSymbol(checker, node)), node, scope)
    }
    if let prefix = node as? any ContractPrefixUnaryExpression {
      if prefix.operatorKind == .exclamationToken && isBooleanType(getType(prefix.operand)) {
        return ContractTerm(value: getNot(try lower(prefix.operand, scope).value))
      }
      if prefix.operatorKind == .minusToken && isNumberType(getType(prefix.operand)) {
        let operand = try lower(prefix.operand, scope)
        if case .int(let value) = operand.constant, value != Int64.min {
          return ContractTerm(value: getNumber(-value))
        }
        return ContractTerm(text: "-\(wrap(operand.value, ATOM))", precedence: PREFIX_MINUS)
      }
    }
    if let binary = node as? any ContractBinaryExpression, !isAssignment(binary) {
      return try lowerBinary(binary, scope)
    }
    if let conditional = node as? any ContractConditionalExpression {
      let condition = try lower(conditional.condition, scope)
      let whenTrue = try lower(conditional.whenTrue, withGuard(scope, condition.value))
      let whenFalse = try lower(conditional.whenFalse, withGuard(scope, getNot(condition.value)))
      let hasBooleanBranch: Bool
      if case .bool = whenTrue.constant {
        hasBooleanBranch = true
      } else if case .bool = whenFalse.constant {
        hasBooleanBranch = true
      } else {
        hasBooleanBranch = false
      }
      if isBooleanType(getType(conditional)) && hasBooleanBranch {
        return ContractTerm(value: getChoice(condition.value, whenTrue.value, whenFalse.value))
      }
      return ContractTerm(value: getConditional(condition.value, whenTrue.value, whenFalse.value))
    }
    if node is any ContractOptionalChain {
      throw TlaTypeScriptError("Test for undefined first: tla-ts can't follow ?.", node)
    }
    if let access = node as? any ContractPropertyAccessExpression {
      return try lowerAccess(access, scope)
    }
    if let element = node as? any ContractElementAccessExpression {
      let object = try lower(element.expression, scope)
      if let indexLiteral = element.argumentExpression as? any ContractNumericLiteral,
        let indexValue = Int(indexLiteral.text),
        let elements = object.elements,
        indexValue >= 0,
        indexValue < elements.count
      {
        return elements[indexValue]
      }
      let loweredIndex = try lowerIndex(
        object, element.argumentExpression, getType(element.expression), scope)
      return ContractTerm(value: atom("\(wrap(object.value, ATOM))[\(loweredIndex.text)]"))
    }
    if let array = node as? any ContractArrayLiteralExpression {
      return try lowerArray(array, scope)
    }
    if let object = node as? any ContractObjectLiteralExpression {
      return try lowerObject(object, scope)
    }
    if let call = node as? any ContractCallExpression {
      return try lowerCall(call, scope)
    }
    throw TlaTypeScriptError(
      scope.kind == .formula
        ? "A formula \(describeImpurity(node)): tla-ts translates a formula to TLA+ and never runs it"
        : "tla-ts can't translate \(node.getText()) to TLA+",
      node)
  }
}
