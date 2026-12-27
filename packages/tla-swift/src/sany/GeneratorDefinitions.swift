import Foundation

private func sourceRange(_ location: SyntaxSourceLocation) -> SourceRange? {
  guard let range = location.range else { return nil }
  return SourceRange(
    module: range.module,
    start: SourcePosition(line: range.start.line, column: range.start.column),
    end: SourcePosition(line: range.end.line, column: range.end.column))
}

private func sourceRange(_ range: SyntaxSourceRange) -> SourceRange {
  SourceRange(
    module: range.module,
    start: SourcePosition(line: range.start.line, column: range.start.column),
    end: SourcePosition(line: range.end.line, column: range.end.column))
}

private func expressionSpan(_ file: SourceFile, _ expression: SyntaxExpression) -> TokenSpan {
  getExpressionSpan(file, sourceRange(expression.location))
}

func getDefinitionSpan(_ file: SourceFile, _ definition: SyntaxDefinition) -> TokenSpan {
  let span = getUnitSpan(file, definition.location)
  if definition.isLocal && !isToken(file, span.start, "LOCAL")
    && isToken(file, span.start - 1, "LOCAL")
  {
    return TokenSpan(start: span.start - 1, end: span.end)
  }
  return span
}

func getDefinitionSpan(_ file: SourceFile, _ instance: SyntaxInstance) -> TokenSpan {
  let span = getUnitSpan(file, instance.location)
  if instance.isLocal && !isToken(file, span.start, "LOCAL")
    && isToken(file, span.start - 1, "LOCAL")
  {
    return TokenSpan(start: span.start - 1, end: span.end)
  }
  return span
}

func getOperatorSpan(_ file: SourceFile, start: Int, arity: Int) -> TokenSpan {
  if arity == 0 { return TokenSpan(start: start, end: start) }
  if isToken(file, start, "_") {
    return TokenSpan(start: start, end: isToken(file, start + 2, "_") ? start + 2 : start + 1)
  }
  if isToken(file, start + 1, "(") {
    return TokenSpan(start: start, end: getMatchingIndex(file, start + 1))
  }
  return TokenSpan(start: start, end: isToken(file, start + 1, "_") ? start + 1 : start)
}

private func getDeclarationSpan(_ file: SourceFile, _ declaration: SyntaxDeclaration) -> TokenSpan {
  let unit = getUnitSpan(file, declaration.location)
  return getOperatorSpan(file, start: unit.start, arity: declaration.arity)
}

private func getParams(
  _ generation: ModuleGeneration,
  params: [SyntaxOperatorParam],
  span: TokenSpan,
  isAdded: Bool
) -> [FormalParamNode] {
  let file = generation.file!
  var cursor = span.start
  return params.map { param in
    let index: Int
    if let location = param.location {
      let point = SourcePosition(line: location.range?.start.line ?? location.line,
        column: location.range?.start.column ?? location.column)
      index = getTokenIndex(file, point)
    } else {
      index = findNameOrKeyword(file, cursor, param.name)
    }
    let paramSpan = getOperatorSpan(file, start: index, arity: param.arity)
    cursor = paramSpan.end + 1
    let isPrefix = param.arity == 1 && isToken(file, index + 1, "_")
    let name = isPrefix
      ? (file.tokens[index].spelling ?? file.tokens[index].text)
      : Operators.canonical(param.name)
    return createFormalParam(
      generation, name: name, arity: param.arity,
      location: getSpanLocation(file, paramSpan), isAdded: isAdded)
  }
}

private func pushDefinition(
  _ node: AnyDefNode, optional definitions: inout [AnyDefNode]?, into module: inout ModuleNode
) {
  if definitions != nil {
    definitions!.append(node)
  } else {
    switch node {
    case .opDef(let value): module.definitions.append(.symbol(.opDef(value)))
    case .thmOrAssumpDef(let value):
      module.definitions.append(.symbol(.thmOrAssumpDef(value)))
    }
  }
}

func processOperator(
  _ generation: ModuleGeneration,
  _ definition: SyntaxDefinition,
  _ definitions: inout [AnyDefNode]?
) {
  let file = generation.file!
  let span = getDefinitionSpan(file, definition)
  let location = getSpanLocation(file, span)
  let name = Operators.canonical(definition.name)
  let paramsSpan = TokenSpan(
    start: definition.isLocal ? span.start + 1 : span.start, end: span.end)
  var existing: SymbolNode? = nil
  let generated = withContext(generation, SanyContext()) {
    let params = getParams(
      generation, params: definition.params, span: paramsSpan, isAdded: true)
    existing = resolveSymbol(generation.contexts, name: name)
    if case .opDef(let existingNode)? = existing,
      existingNode.inRecursive, !existingNode.isDefined
    {
      let isMatching =
        existingNode.params?.count == params.count && (params.last?.arity ?? 0) == 0
      if existingNode.letInLevel != generation.curLevel {
        generation.addError(
          messageLocation(location),
          "Recursive operator \(name) defined at wrong LET/IN level.")
      } else {
        if !isMatching {
          generation.addError(
            messageLocation(location),
            "Definition of \(existingNode.name) has different arity than its RECURSIVE declaration.")
        }
        existingNode.params = params
      }
    } else if existing != nil {
      generation.addError(
        messageLocation(location), "Operator \(name) already defined or declared.")
    }
    pushLabelScope(generation)
    return (params, generateExpression(generation, definition.body))
  }
  let labels = popLabels(generation)
  let params = generated.0
  let preComments = getPreComments(file, span.start)
  if case .opDef(let existingNode)? = existing,
    existingNode.inRecursive, !existingNode.isDefined,
    existingNode.letInLevel == generation.curLevel
  {
    existingNode.weights = params.map { _ in 0 }
    existingNode.maxLevels = params.map { _ in TEMPORAL_LEVEL }
    existingNode.isLeibnizArg = params.map { _ in true }
    existingNode.labels = labels
    endOpDefNode(
      generation, existingNode, body: generated.1, location: location,
      preComments: preComments, isLocal: definition.isLocal)
    generation.currentModule.definitions.append(.symbol(.opDef(existingNode)))
    pushDefinition(.opDef(existingNode), optional: &definitions, into: &generation.currentModule)
    return
  }
  let node = createOpDef(generation, name: name, location: location, params: params) { node in
    node.body = generated.1
    node.isLocal = definition.isLocal
    node.preComments = preComments
    node.labels = labels
  }
  addSymbol(generation, .opDef(node))
  setRecursionFields(generation, node)
  generation.currentModule.definitions.append(.symbol(.opDef(node)))
  if definitions != nil { definitions!.append(.opDef(node)) }
}

private func endOpDefNode(
  _ generation: ModuleGeneration,
  _ node: OpDefNode,
  body: ExprNode,
  location: SanyLocation,
  preComments: [String],
  isLocal: Bool
) {
  node.isDefined = true
  node.body = body
  node.location = location
  node.preComments = preComments
  node.isLocal = isLocal
  if node.inRecursive {
    generation.recursion.unresolvedCount[generation.curLevel] -= 1
    generation.recursion.unresolvedSum -= 1
  }
}

func processFunction(
  _ generation: ModuleGeneration,
  _ definition: SyntaxDefinition,
  _ definitions: inout [AnyDefNode]?
) {
  let file = generation.file!
  let span = getDefinitionSpan(file, definition)
  let location = getSpanLocation(file, span)
  let context = SanyContext()
  let nameIndex = definition.isLocal ? span.start + 1 : span.start
  let bounds = withContext(generation, context) {
    generateBounds(generation, definition.bounds, searchStart: nameIndex + 1)
  }
  let existing = withContext(generation, context) {
    resolveSymbol(generation.contexts, name: definition.name)
  }
  let recursionParam = withContext(generation, context) {
    createFormalParam(
      generation, name: definition.name, arity: 0, location: location,
      isAdded: existing == nil)
  }
  let node = applyBuiltin(
    generation, name: "$NonRecursiveFcnSpec", operands: [], location: location,
    binding: OpApplBinding(
      unbounded: [recursionParam], bounded: bounds.bounded, tupleOrs: bounds.tupleOrs,
      ranges: bounds.ranges))
  let isPendingRecursive: Bool = {
    if case .opDef(let node)? = existing { return node.inRecursive && !node.isDefined }
    return false
  }()
  let isRecursive = isPendingRecursive
    && (existing.flatMap { symbol -> OpDefNode? in
      if case .opDef(let node) = symbol { return node }
      return nil
    }?.letInLevel == generation.curLevel)
  if isRecursive {
    if let existing, getSymbolArity(existing) != 0 {
      generation.addError(
        messageLocation(location),
        "Function \(existing.name) has operator arguments in its RECURSIVE declaration.")
    }
  } else if isPendingRecursive {
    generation.addError(
      messageLocation(location),
      "Recursive function \(definition.name) defined at wrong LET/IN level.")
  } else if existing != nil {
    generation.addError(
      messageLocation(location),
      "Function name `\(definition.name)' already defined or declared.")
  }
  let preComments = getPreComments(file, span.start)
  let definitionNode: OpDefNode?
  if existing == nil {
    definitionNode = createOpDef(
      generation, name: definition.name, location: location, params: []) { node in
        node.isLocal = definition.isLocal
        node.preComments = preComments
      }
  } else if case .opDef(let existingNode)? = existing, isRecursive || !isPendingRecursive {
    definitionNode = existingNode
  } else {
    definitionNode = nil
  }
  definitionNode?.body = .opAppl(node)
  if isRecursive, case .opDef(let existingNode)? = existing, existingNode.arity == 0 {
    endOpDefNode(
      generation, existingNode, body: .opAppl(node), location: location,
      preComments: preComments, isLocal: definition.isLocal)
  } else if existing == nil, let definitionNode {
    addSymbol(generation, .opDef(definitionNode))
    setRecursionFields(generation, definitionNode)
  }
  if let definitionNode {
    generation.currentModule.definitions.append(.symbol(.opDef(definitionNode)))
    if definitions != nil { definitions!.append(.opDef(definitionNode)) }
  }
  generation.functions.insert((name: definition.name, node: node), at: 0)
  pushLabelScope(generation)
  let generateBody = { () -> ExprNode in
    generateWithParams(generation, bounds.bounded.flatMap { $0 }, definition.body)
  }
  let body =
    definitionNode == nil
    ? generateBody() : withContext(generation, context, generateBody)
  let labels = popLabels(generation)
  definitionNode?.labels = labels
  generation.functions.removeFirst()
  node.operands = [.expr(body)]
  if node.operator.name == "$NonRecursiveFcnSpec" { node.unbounded = nil }
}

func processRecursive(_ generation: ModuleGeneration, _ declarations: [SyntaxDeclaration]) {
  let recursion = generation.recursion
  if recursion.unresolvedSum == 0 { generation.recursion.sectionCount += 1 }
  if generation.recursion.unresolvedCount.count <= generation.curLevel {
    generation.recursion.unresolvedCount.append(
      contentsOf: repeatElement(
        0, count: generation.curLevel - generation.recursion.unresolvedCount.count + 1))
  }
  generation.recursion.unresolvedCount[generation.curLevel] += declarations.count
  generation.recursion.unresolvedSum += declarations.count
  let file = generation.file!
  for declaration in declarations {
    let span = getDeclarationSpan(file, declaration)
    _ = generation.getId()
    let params = (0..<declaration.arity).map { _ in
      createFormalParam(generation, name: "", arity: 0, location: nil, isAdded: false)
    }
    let node = createOpDef(
      generation, name: Operators.canonical(declaration.name),
      location: getSpanLocation(file, span), params: params) { node in
        node.isDefined = false
        node.inRecursive = true
        node.inRecursiveSection = true
        node.recursiveSection = generation.recursion.sectionCount
        node.letInLevel = generation.curLevel
      }
    addSymbol(generation, .opDef(node))
    generation.recursiveDeclarations.append(node)
    generation.currentModule.opDefsInRecursiveSection.append(node)
  }
}

func checkForUndefinedRecursiveOps(_ generation: ModuleGeneration) {
  let recursion = generation.recursion
  guard generation.curLevel < recursion.unresolvedCount.count,
    recursion.unresolvedCount[generation.curLevel] > 0
  else { return }
  for node in generation.recursiveDeclarations where
    node.letInLevel == generation.curLevel && !node.isDefined
  {
    generation.addError(
      messageLocation(node.location),
      "Symbol \(node.name) declared in RECURSIVE statement but not defined.")
  }
  generation.recursion.unresolvedSum -= generation.recursion.unresolvedCount[generation.curLevel]
}

private func processSubstitutions(
  _ generation: ModuleGeneration,
  _ instance: SyntaxInstance,
  _ instanceeContext: SanyContext,
  _ location: SanyLocation
) -> [Subst] {
  _ = generation.getId()
  let declarations = instanceeContext.table.values.compactMap { symbol -> OpDeclNode? in
    if case .opDecl(let node) = symbol { return node }
    return nil
  }
  var substs: [Subst] = []
  for declaration in declarations {
    guard let symbol = resolveSymbol(generation.contexts, name: declaration.name) else { continue }
    let isExpression =
      declaration.declKind == VARIABLE_DECL_KIND
      || (declaration.declKind == CONSTANT_DECL_KIND && declaration.arity == 0)
    if isExpression { matchArguments(generation, operator: symbol, operands: [], location: location) }
    let expression: ExprOrOpArgNode =
      isExpression
      ? .expr(.opAppl(createOpAppl(generation, operator: symbol, operands: [], location: location)))
      : .opArg(createOpArg(generation, operator: symbol, location: location))
    substs.append(Subst(op: declaration, expr: expression, isImplicit: true))
  }
  func checkArity(_ target: OpDeclNode, _ substitute: ExprOrOpArgNode) {
    let arity: Int
    if case .opArg(let arg) = substitute { arity = getSymbolArity(arg.op) } else { arity = 0 }
    let hasOperatorParam: Bool = {
      if case .opArg(let arg) = substitute, case .opDef(let definition) = arg.op {
        return (definition.params ?? []).contains { $0.arity > 0 }
      }
      return false
    }()
    let isInstance: Bool = {
      if case .opArg(let arg) = substitute, case .opDef(let definition) = arg.op {
        return definition.defKind == .moduleInstance
      }
      return false
    }()
    if arity != target.arity || hasOperatorParam || isInstance {
      let substituteLocation: SanyLocation
      switch substitute {
      case .opArg(let arg): substituteLocation = arg.location
      case .expr(.opAppl(let app)): substituteLocation = app.location
      case .expr(.numeral(let node)): substituteLocation = node.location
      case .expr(.string(let node)): substituteLocation = node.location
      case .expr(.decimal(let node)): substituteLocation = node.location
      case .expr(.letIn(let node)): substituteLocation = node.location
      case .expr(.label(let node)): substituteLocation = node.location
      case .expr(.at(let node)): substituteLocation = node.location
      case .expr(.substIn(let node)): substituteLocation = node.location
      }
      generation.addError(
        messageLocation(substituteLocation),
        "An operator must be substituted for symbol '\(target.name)', and it must have arity \(target.arity).")
    }
  }
  let file = generation.file!
  let span = getDefinitionSpan(file, instance)
  var cursor = findToken(file, span.start, span.end, "WITH") + 1
  for substitution in instance.substitutions {
    let targetIndex = findToken(file, cursor, span.end, substitution.name)
    if targetIndex != -1 {
      cursor = expressionSpan(file, substitution.expression).end + 1
    }
    let target = getContextSymbol(instanceeContext, Operators.canonical(substitution.name))
    guard case .opDecl(let targetDecl)? = target else {
      let tokenText =
        targetIndex == -1 ? substitution.name : getTokenSource(file, targetIndex)
      generation.addError(
        messageLocation(targetIndex == -1 ? location : getTokenLocation(file, targetIndex)),
        "Identifier '\(tokenText)' is not a legal target of a substitution. \nA legal target must be a declared CONSTANT or VARIABLE in the module being instantiated. \n(Also, check for warnings about multiple declarations of this same identifier.)")
      continue
    }
    let substitute: ExprOrOpArgNode =
      targetDecl.arity == 0
      ? .expr(generateExpression(generation, substitution.expression))
      : generateOperatorArgument(generation, substitution.expression, target: targetDecl)
    checkArity(targetDecl, substitute)
    if let existingIndex = substs.firstIndex(where: { $0.op.name == targetDecl.name }),
      !substs[existingIndex].isImplicit
    {
      generation.addError(
        messageLocation(getLocation(file, substitution.expression)),
        "Multiple substitutions for symbol '\(targetDecl.name)' in substitution.")
    } else if let existingIndex = substs.firstIndex(where: { $0.op.name == targetDecl.name }) {
      substs[existingIndex].expr = substitute
      substs[existingIndex].isImplicit = false
    } else {
      substs.append(Subst(op: targetDecl, expr: substitute, isImplicit: false))
    }
  }
  if generation.version != "1.7.4" {
    for subst in substs where subst.isImplicit { checkArity(subst.op, subst.expr) }
  }
  for declaration in declarations
  where !substs.contains(where: { $0.op.name == declaration.name }) {
    generation.addError(
      messageLocation(location),
      "Substitution missing for symbol \(declaration.name) declared at \(formatSanyLocation(messageLocation(declaration.location))) \nand instantiated in module \(generation.currentModule.name).")
  }
  return substs
}

private let substInError = "Substitution error, probably due to error \nin module being instantiated."

func createSubstIn(
  _ generation: ModuleGeneration,
  kind: String,
  substs: [Subst],
  body: LevelNode,
  instantiatedModule: ModuleNode,
  location: SanyLocation,
  instantiatingModule: ModuleNode? = nil
) -> SubstInNode {
  if isAbsent(body) {
    generation.addError(
      messageLocation(location),
      kind == "SubstIn"
        ? substInError
        : "Substitution error, probably due to error in module being instantiated.")
  }
  return SubstInNode(
    id: generation.getId(), isAPSubstIn: kind == "APSubstIn", substs: substs, body: body,
    instantiatingModule: instantiatingModule ?? generation.currentModule,
    instantiatedModule: instantiatedModule, location: location)
}

private func substituteBody(
  _ generation: ModuleGeneration,
  _ substs: [Subst],
  _ body: ExprNode?,
  _ instantiatedModule: ModuleNode,
  _ location: SanyLocation
) -> SubstInNode? {
  guard let body else {
    generation.addError(messageLocation(location), substInError)
    return nil
  }
  return createSubstIn(
    generation, kind: "SubstIn", substs: substs, body: .expr(.expr(body)),
    instantiatedModule: instantiatedModule, location: location)
}

private func addThmOrAssumpDef(
  _ generation: ModuleGeneration, _ node: ThmOrAssumpDefNode, params: [FormalParamNode]
) {
  addSymbol(generation, .thmOrAssumpDef(node))
  node.params = params
}

private func symbolAsAnyDef(_ symbol: SymbolNode) -> AnyDefNode? {
  switch symbol {
  case .opDef(let node): return .opDef(node)
  case .thmOrAssumpDef(let node): return .thmOrAssumpDef(node)
  default: return nil
  }
}

func processModuleDefinition(
  _ generation: ModuleGeneration,
  _ instance: SyntaxInstance,
  _ definitions: inout [AnyDefNode]?,
  _ instances: inout [InstanceNode]?
) {
  let file = generation.file!
  let span = getDefinitionSpan(file, instance)
  let location = getSpanLocation(file, span)
  let preComments = getPreComments(file, span.start)
  let name = instance.name ?? ""
  let parameterContext = SanyContext()
  let nameIndex = instance.isLocal ? span.start + 1 : span.start
  if !instance.params.isEmpty { generation.contexts.append(parameterContext) }
  let args = getParams(
    generation, params: instance.params,
    span: TokenSpan(start: nameIndex, end: span.end),
    isAdded: !instance.params.isEmpty)
  let instanceeModule = try! getModule(generation, name: instance.module)
  let instanceeContext = instanceeModule.context
  let substs = processSubstitutions(generation, instance, instanceeContext, location)
  if !instance.params.isEmpty { generation.contexts.removeLast() }
  for symbol in instanceeContext.table.values {
    guard case .opDef(let def) = symbol, !def.isLocal,
      def.defKind == .userDefined || def.defKind == .moduleInstance
    else { continue }
    let params = args + (def.params ?? [])
    let qualifiedName = "\(name)!\(def.name)"
    let node: OpDefNode
    if def.defKind == .userDefined {
      let body: ExprNode? =
        substs.isEmpty
        ? def.body
        : substituteBody(generation, substs, def.body, instanceeModule, location).map {
          .substIn($0)
        } ?? def.body
      node = createOpDef(generation, name: qualifiedName, location: location, params: params) { node in
        node.body = body
        node.isLocal = instance.isLocal
        node.source = def.source ?? def
        node.preComments = preComments
        node.labels = def.labels
      }
    } else {
      node = createOpDef(generation, name: qualifiedName, location: location, params: params) { node in
        node.defKind = .moduleInstance
        node.isLocal = instance.isLocal
        node.module = def.module
        node.source = def.source ?? def
        node.preComments = preComments
      }
    }
    addSymbol(generation, .opDef(node))
    if def.defKind == .userDefined { setRecursionFields(generation, node) }
    if definitions != nil {
      definitions!.append(.opDef(node))
    } else {
      generation.currentModule.definitions.append(.symbol(.opDef(node)))
    }
  }
  for symbol in instanceeContext.table.values {
    guard case .thmOrAssumpDef(let def) = symbol, !def.isLocal else { continue }
    let body: LevelNode
    if !substs.isEmpty {
      body = .expr(.expr(.substIn(createSubstIn(
        generation, kind: "APSubstIn", substs: substs, body: def.body,
        instantiatedModule: instanceeModule, location: location))))
    } else {
      body = def.body
    }
    let node = ThmOrAssumpDefNode(
      id: generation.getId(), name: "\(name)!\(def.name)", isTheorem: def.isTheorem,
      body: body, params: [], location: location, module: generation.currentModule)
    node.isLocal = instance.isLocal
    node.source = def.source ?? def
    node.labels = def.labels
    node.isLeibnizArg = []
    node.isLeibniz = false
    node.opLevelCond = []
    node.maxLevels = []
    node.weights = []
    node.minMaxLevel = []
    addThmOrAssumpDef(generation, node, params: args + def.params)
    if definitions != nil {
      definitions!.append(.thmOrAssumpDef(node))
    } else {
      generation.currentModule.definitions.append(.symbol(.thmOrAssumpDef(node)))
    }
  }
  let instanceNode = InstanceNode(
    id: generation.getId(), name: name, isLocal: instance.isLocal, params: args,
    module: instanceeModule, substs: substs, location: location)
  if instances != nil {
    instances!.append(instanceNode)
  } else {
    generation.currentModule.topLevel.append(.instance(instanceNode))
  }
  let moduleDefinition = createOpDef(
    generation, name: name, location: location, params: args) { node in
      node.defKind = .moduleInstance
      node.isLocal = instance.isLocal
      node.preComments = preComments
    }
  addSymbol(generation, .opDef(moduleDefinition))
  if generation.version != "1.7.4" { definitions?.append(.opDef(moduleDefinition)) }
}

func generateInstance(
  _ generation: ModuleGeneration,
  _ instance: SyntaxInstance,
  isTopLevel: Bool = true,
  stepLocation: SanyLocation? = nil
) -> InstanceNode {
  let file = generation.file!
  let span = getDefinitionSpan(file, instance)
  let location = stepLocation ?? getSpanLocation(file, span)
  let preComments = getPreComments(file, span.start)
  let instanceeModule = try! getModule(generation, name: instance.module)
  let instanceeContext = instanceeModule.context
  let substs = processSubstitutions(generation, instance, instanceeContext, location)
  let isLocal = instance.isLocal
  let isInstanceeParameterFree = isParameterFree(instanceeModule)
  for symbol in instanceeContext.table.values {
    guard case .opDef(let def) = symbol, def.defKind == .userDefined, !def.isLocal else { continue }
    func copyFrom(_ module: ModuleNode?, _ body: ExprNode?) -> OpDefNode {
      let node = createOpDef(
        generation, name: def.name, location: location, params: def.params) { node in
          node.body = body
          node.isLocal = isLocal
          node.module = module
          node.source = def.source ?? def
          node.preComments = preComments
          node.labels = def.labels
        }
      addSymbol(generation, .opDef(node))
      return node
    }
    let isOriginParameterFree = def.module == nil || isParameterFree(def.module!)
    let node: OpDefNode
    if isInstanceeParameterFree || isOriginParameterFree {
      if isLocal {
        node = copyFrom(def.module, def.body)
      } else {
        addSymbol(generation, .opDef(def))
        node = def
      }
    } else {
      let body = substituteBody(generation, substs, def.body, instanceeModule, location)
      node = copyFrom(generation.currentModule, body.map { .substIn($0) } ?? def.body)
    }
    generation.currentModule.definitions.append(.symbol(.opDef(node)))
    if node !== def { setRecursionFields(generation, node) }
  }
  for symbol in instanceeContext.table.values {
    guard case .thmOrAssumpDef(let def) = symbol, !def.isLocal else { continue }
    func copyFrom(_ module: ModuleNode, _ body: LevelNode) -> ThmOrAssumpDefNode {
      let node = ThmOrAssumpDefNode(
        id: generation.getId(), name: def.name, isTheorem: def.isTheorem, body: body,
        params: [], location: location, module: module)
      node.isLocal = isLocal
      node.source = def.source ?? def
      addThmOrAssumpDef(generation, node, params: def.params)
      return node
    }
    let node: ThmOrAssumpDefNode
    if !isInstanceeParameterFree {
      if isParameterFree(def.module) {
        if isLocal {
          node = copyFrom(generation.currentModule, def.body)
        } else {
          node = def
        }
      } else {
        node = copyFrom(
          generation.currentModule,
          .expr(.expr(.substIn(createSubstIn(
            generation, kind: "APSubstIn", substs: substs, body: def.body,
            instantiatedModule: instanceeModule, location: location)))))
      }
    } else if isLocal {
      node = copyFrom(def.module, def.body)
    } else {
      addSymbol(generation, .thmOrAssumpDef(def))
      node = def
    }
    if isTopLevel {
      generation.currentModule.definitions.append(.symbol(.thmOrAssumpDef(node)))
    }
  }
  let instanceNode = InstanceNode(
    id: generation.getId(), name: nil, isLocal: isLocal, params: [],
    module: instanceeModule, substs: substs, location: location)
  if isTopLevel { generation.currentModule.topLevel.append(.instance(instanceNode)) }
  return instanceNode
}

func createDeclaration(
  _ generation: ModuleGeneration,
  _ declaration: SyntaxDeclaration,
  declKind: Int
) -> OpDeclNode {
  let file = generation.file!
  let span = getDeclarationSpan(file, declaration)
  let node = OpDeclNode(
    id: generation.getId(), name: Operators.canonical(declaration.name),
    arity: declaration.arity, declKind: declKind,
    location: getSpanLocation(file, span), module: generation.currentModule)
  node.levelChecked = 1
  node.level = declKind == VARIABLE_DECL_KIND ? 1 : 0
  if declKind == CONSTANT_DECL_KIND {
    node.levelParams.insert(.opDecl(node))
    node.allParams.insert(.opDecl(node))
  }
  addSymbol(generation, .opDecl(node))
  return node
}

func checkRecursiveSection(
  _ generation: ModuleGeneration,
  _ location: SyntaxSourceLocation,
  _ type: String
) {
  if generation.recursion.unresolvedSum <= 0 { return }
  generation.addError(
    messageLocation(getUnitLocation(generation.file, location)),
    "\(type) may not appear within a recursive definition section.")
}
