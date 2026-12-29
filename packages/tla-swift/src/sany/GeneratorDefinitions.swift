/// tla-ts src/sany/generator-definitions.ts, lines 76-721

func getParams(
  _ generation: ModuleGeneration, _ params: [OperatorParam], _ span: TokenSpan, _ isAdded: Bool
) -> [FormalParamNode] {
  var cursor = span.start
  return params.map { param in
    let index: Int
    if let location = param.location {
      index = getTokenIndex(generation.file, location)
    } else {
      index = findNameOrKeyword(generation.file, cursor, param.name)
    }
    let paramSpan = getOperatorSpan(generation.file, index, param.arity)
    cursor = paramSpan.end + 1
    let isPrefix = param.arity == 1 && isToken(generation.file, index + 1, "_")
    return createFormalParam(
      generation,
      isPrefix
        ? (getItem(generation.file.tokens, index)?.spelling ?? param.name)
        : resolveSynonym(param.name),
      param.arity,
      getSpanLocation(generation.file, paramSpan),
      isAdded)
  }
}

func getDefinitionSpan(
  _ file: SourceFile, _ location: SourceLocation, _ isLocal: Bool
) -> TokenSpan {
  let span = getUnitSpan(file, location)
  return isLocal && !isToken(file, span.start, "LOCAL") && isToken(file, span.start - 1, "LOCAL")
    ? TokenSpan(start: span.start - 1, end: span.end)
    : span
}

func processOperator(
  _ generation: ModuleGeneration, _ definition: Definition, _ definitions: DefinitionList?
) throws {
  let span = getDefinitionSpan(generation.file, definition.location, definition.isLocal)
  let location = getSpanLocation(generation.file, span)
  let name = resolveSynonym(definition.name)
  let paramsSpan = TokenSpan(
    start: definition.isLocal ? span.start + 1 : span.start, end: span.end)
  let generated = try withContext(generation, createContext()) {
    let params = getParams(generation, definition.params, paramsSpan, true)
    let existing = resolveSymbol(generation.contexts, name)
    if case .opDef(let existingDef)? = existing, existingDef.inRecursive, !existingDef.isDefined {
      // SANY checks only the last parameter's arity here, and Apalache.tla relies on it.
      let isMatching =
        existingDef.params?.count == params.count && (params.last?.arity ?? 0) == 0
      if existingDef.letInLevel != generation.curLevel {
        generation.addError(
          .location(location),
          "Recursive operator \(name) defined at wrong LET/IN level.")
      } else {
        if !isMatching {
          generation.addError(
            .location(location),
            "Definition of \(existingDef.name) has different arity than its RECURSIVE declaration.")
        }
        existingDef.params = params
      }
    } else if existing != nil {
      generation.addError(.location(location), "Operator \(name) already defined or declared.")
    }
    pushLabelScope(generation)
    return (
      params: params, body: try generateExpression(generation, definition.body), existing: existing
    )
  }
  let labels = popLabels(generation)
  let existing = generated.existing
  let params = generated.params
  let preComments = getPreComments(generation.file, span.start)
  if case .opDef(let existingDef)? = existing, existingDef.inRecursive, !existingDef.isDefined,
    existingDef.letInLevel == generation.curLevel
  {
    existingDef.weights = params.map { _ in 0 }
    existingDef.maxLevels = params.map { _ in temporalLevel }
    existingDef.isLeibnizArg = params.map { _ in true }
    existingDef.labels = labels
    endOpDefNode(
      generation, existingDef, generated.body, location, preComments, definition.isLocal)
    generation.currentModule.definitions.append(.opDef(existingDef))
    definitions?.items.append(.opDef(existingDef))
    return
  }
  let node = createOpDef(
    generation, name: name, location: location, params: params, body: generated.body,
    isLocal: definition.isLocal, preComments: preComments, labels: labels)
  addSymbol(generation, .opDef(node))
  setRecursionFields(generation, node)
  generation.currentModule.definitions.append(.opDef(node))
  definitions?.items.append(.opDef(node))
}

func endOpDefNode(
  _ generation: ModuleGeneration, _ node: OpDefNode, _ body: ExprNode, _ location: SanyLocation,
  _ preComments: [String], _ isLocal: Bool
) {
  node.isDefined = true
  node.body = body
  node.location = location
  node.preComments = preComments
  // Deviation from SANY: Generator#startOpDefNode makes a RECURSIVE operator non-LOCAL, and endOpDefNode never applies its definition's LOCAL, so the operator leaks to every extending module.
  node.isLocal = isLocal
  // Deviation from SANY: Generator#endOpDefNode throws WrongInvocationException once unresolvedSum is negative, as after an inner module's checkForUndefinedRecursiveOps subtracted the outer module's open RECURSIVE operators.
  if node.inRecursive {
    generation.recursion.setUnresolvedCount(
      generation.curLevel,
      (getItem(generation.recursion.unresolvedCount, generation.curLevel) ?? 0) - 1)
    generation.recursion.unresolvedSum -= 1
  }
}

func processFunction(
  _ generation: ModuleGeneration, _ definition: Definition, _ definitions: DefinitionList?
) throws {
  let span = getDefinitionSpan(generation.file, definition.location, definition.isLocal)
  let location = getSpanLocation(generation.file, span)
  let context = createContext()
  let nameIndex = definition.isLocal ? span.start + 1 : span.start
  let bounds = try withContext(generation, context) {
    try generateBounds(generation, definition.bounds, nameIndex + 1)
  }
  let existing = withContext(generation, context) {
    resolveSymbol(generation.contexts, definition.name)
  }
  let recursionParam = withContext(generation, context) {
    createFormalParam(generation, definition.name, 0, location, existing == nil)
  }
  let node = try applyBuiltin(
    generation, "$NonRecursiveFcnSpec", [], location,
    OpApplBinding(
      unbounded: [recursionParam], bounded: bounds.bounded, tupleOrs: bounds.tupleOrs,
      ranges: bounds.ranges))
  var pending: OpDefNode? = nil
  if case .opDef(let existingDef)? = existing, existingDef.inRecursive, !existingDef.isDefined {
    pending = existingDef
  }
  let isPendingRecursive = pending != nil
  let isRecursive = isPendingRecursive && pending?.letInLevel == generation.curLevel
  if isRecursive {
    if let pending, pending.arity != 0 {
      generation.addError(
        .location(location),
        "Function \(pending.name) has operator arguments in its RECURSIVE declaration.")
    }
  } else if isPendingRecursive {
    generation.addError(
      .location(location),
      "Recursive function \(definition.name) defined at wrong LET/IN level.")
  } else if existing != nil {
    generation.addError(
      .location(location),
      "Function name `\(definition.name)' already defined or declared.")
  }
  let preComments = getPreComments(generation.file, span.start)
  let definitionNode: OpDefNode?
  if existing == nil {
    definitionNode = createOpDef(
      generation, name: definition.name, location: location, params: [], body: .opAppl(node),
      isLocal: definition.isLocal, preComments: preComments)
  } else if case .opDef(let existingDef)? = existing, isRecursive || !isPendingRecursive {
    definitionNode = existingDef
  } else {
    definitionNode = nil
  }
  if isRecursive {
    if let pending, pending.arity == 0 {
      endOpDefNode(
        generation, pending, .opAppl(node), location, preComments, definition.isLocal)
    }
  } else if existing == nil, let definitionNode {
    addSymbol(generation, .opDef(definitionNode))
    setRecursionFields(generation, definitionNode)
  }
  if let definitionNode {
    generation.currentModule.definitions.append(.opDef(definitionNode))
    definitions?.items.append(.opDef(definitionNode))
  }
  generation.functions.insert((name: definition.name, node: node), at: 0)
  pushLabelScope(generation)
  let generateBody: () throws -> ExprNode = {
    try generateWithParams(generation, bounds.bounded.flatMap { $0 }, definition.body)
  }
  let body =
    definitionNode == nil
    ? try generateBody() : try withContext(generation, context, generateBody)
  let labels = popLabels(generation)
  if let definitionNode { definitionNode.labels = labels }
  generation.functions.removeFirst()
  node.operands = [body.asExprOrOpArgNode]
  if node.`operator`.name == "$NonRecursiveFcnSpec" { node.unbounded = nil }
}

func processRecursive(_ generation: ModuleGeneration, _ declarations: [Declaration]) {
  let recursion = generation.recursion
  if recursion.unresolvedSum == 0 { recursion.sectionCount += 1 }
  recursion.setUnresolvedCount(
    generation.curLevel,
    (getItem(recursion.unresolvedCount, generation.curLevel) ?? 0) + declarations.count)
  recursion.unresolvedSum += declarations.count
  for declaration in declarations {
    let span = getDeclarationSpan(generation.file, declaration)
    // SANY's buildParameter makes an OpDeclNode here, which takes an id.
    _ = generation.getId()
    var params: [FormalParamNode] = []
    var index = 0
    while index < declaration.arity {
      params.append(createFormalParam(generation, "", 0, nil, false))
      index += 1
    }
    let node = createOpDef(
      generation, name: resolveSynonym(declaration.name),
      location: getSpanLocation(generation.file, span), params: params, isDefined: false,
      inRecursive: true, inRecursiveSection: true, recursiveSection: recursion.sectionCount,
      letInLevel: generation.curLevel)
    addSymbol(generation, .opDef(node))
    generation.recursiveDeclarations.append(node)
    generation.currentModule.opDefsInRecursiveSection.append(node)
  }
}

func checkForUndefinedRecursiveOps(_ generation: ModuleGeneration) {
  let recursion = generation.recursion
  if (getItem(recursion.unresolvedCount, generation.curLevel) ?? 0) <= 0 { return }
  for node in generation.recursiveDeclarations.filter({
    $0.letInLevel == generation.curLevel && !$0.isDefined
  }) {
    generation.addError(
      .location(node.location),
      "Symbol \(node.name) declared in RECURSIVE statement but not defined.")
  }
  recursion.unresolvedSum -= getItem(recursion.unresolvedCount, generation.curLevel) ?? 0
}

func processSubstitutions(
  _ generation: ModuleGeneration, _ instance: Instance, _ instanceeContext: SanyContext,
  _ location: SanyLocation
) throws -> [Subst] {
  // SANY's processSubst makes a SubstInNode here, which takes an id.
  _ = generation.getId()
  let declarations = getHashtableValues(instanceeContext.table).compactMap {
    symbol -> OpDeclNode? in
    guard case .opDecl(let node) = symbol else { return nil }
    return node
  }
  var substs: [Subst] = declarations.flatMap { declaration -> [Subst] in
    guard let symbol = resolveSymbol(generation.contexts, declaration.name) else { return [] }
    let isExpression =
      declaration.declKind == variableDeclKind
      || (declaration.declKind == constantDeclKind && declaration.arity == 0)
    if isExpression { matchArguments(generation, symbol, [], location) }
    return [
      Subst(
        op: declaration,
        expr: isExpression
          ? ExprOrOpArgNode.opAppl(createOpAppl(generation, symbol, [], location))
          : ExprOrOpArgNode.opArg(createOpArg(generation, symbol, location)),
        isImplicit: true)
    ]
  }
  func checkArity(_ target: OpDeclNode, _ substitute: ExprOrOpArgNode) {
    var arity = 0
    if case .opArg(let opArg) = substitute { arity = getSymbolArity(opArg.op) }
    // Deviation from SANY: Generator#generateSubst checks only the arity of an operator it substitutes and skips OpDefNode#matchingOpArgOperand's check for an operator parameter, so TLC binds that parameter to a value.
    var hasOperatorParam = false
    if case .opArg(let opArg) = substitute, case .opDef(let def) = opArg.op {
      hasOperatorParam = (def.params ?? []).contains { $0.arity > 0 }
    }
    // Deviation from SANY: Generator#checkSubstitutionForCorrectArity accepts a module instance of the right arity, and level checking the substitute then throws a NullPointerException.
    var isInstance = false
    if case .opArg(let opArg) = substitute, case .opDef(let def) = opArg.op {
      isInstance = def.defKind == .moduleInstance
    }
    if arity != target.arity || hasOperatorParam || isInstance {
      generation.addError(
        .location(substitute.location),
        "An operator must be substituted for symbol '\(target.name)', and it must have arity \(target.arity)."
      )
    }
  }
  let span = getDefinitionSpan(generation.file, instance.location, instance.isLocal)
  var cursor = findToken(generation.file, span.start, span.end, "WITH") + 1
  for substitution in instance.substitutions {
    let targetIndex = findToken(generation.file, cursor, span.end, substitution.name)
    if targetIndex != -1 {
      cursor = getExpressionSpan(generation.file, substitution.expression).end + 1
    }
    // Deviation from SANY: Generator#generateSubst looks a target up as spelled, so it rejects `<= <- G` for a CONSTANT _ <= _.
    guard
      let targetSymbol = getContextSymbol(instanceeContext, resolveSynonym(substitution.name)),
      case .opDecl(let target) = targetSymbol
    else {
      let targetName =
        targetIndex == -1 ? substitution.name : getTokenSource(generation.file, targetIndex)
      generation.addError(
        .location(targetIndex == -1 ? location : getTokenLocation(generation.file, targetIndex)),
        "Identifier '\(targetName)' is not a legal target of a substitution. \nA legal target must be a declared CONSTANT or VARIABLE in the module being instantiated. \n(Also, check for warnings about multiple declarations of this same identifier.)"
      )
      continue
    }
    let substitute: ExprOrOpArgNode =
      target.arity == 0
      ? try generateExpression(generation, substitution.expression).asExprOrOpArgNode
      : try generateOperatorArgument(generation, substitution.expression, target)
    checkArity(target, substitute)
    if let existingIndex = substs.firstIndex(where: { $0.op.name == target.name }) {
      if !substs[existingIndex].isImplicit {
        generation.addError(
          .location(getLocation(generation.file, substitution.expression)),
          "Multiple substitutions for symbol '\(target.name)' in substitution.")
      } else {
        substs[existingIndex].expr = substitute
        substs[existingIndex].isImplicit = false
      }
    } else {
      substs.append(Subst(op: target, expr: substitute, isImplicit: false))
    }
  }
  for subst in substs.filter({ $0.isImplicit && generation.version != TlcVersion.v174 }) {
    checkArity(subst.op, subst.expr)
  }
  for declaration in declarations.filter({ declaration in
    !substs.contains(where: { $0.op.name == declaration.name })
  }) {
    generation.addError(
      .location(location),
      "Substitution missing for symbol \(declaration.name) declared at \(formatSanyLocation(declaration.location)) \nand instantiated in module \(generation.currentModule.name)."
    )
  }
  return substs
}

private let substInError =
  "Substitution error, probably due to error \nin module being instantiated."

func createSubstIn(
  _ generation: ModuleGeneration, _ kind: SubstInKind, _ substs: [Subst], _ body: LevelNode,
  _ instantiatedModule: ModuleNode, _ location: SanyLocation,
  _ instantiatingModule: ModuleNode? = nil
) -> SubstInNode {
  if isAbsent(body.asLevelOrSymbolNode) {
    generation.addError(
      .location(location),
      kind == .substIn
        ? substInError
        : "Substitution error, probably due to error in module being instantiated.")
  }
  return SubstInNode(
    fields: createLevelFields(generation.getId()), kind: kind, substs: substs, body: body,
    instantiatingModule: instantiatingModule ?? generation.currentModule,
    instantiatedModule: instantiatedModule, location: location)
}

func substituteBody(
  _ generation: ModuleGeneration, _ substs: [Subst], _ body: ExprNode?,
  _ instantiatedModule: ModuleNode, _ location: SanyLocation
) -> SubstInNode? {
  if let body {
    return createSubstIn(
      generation, .substIn, substs, body.asLevelNode, instantiatedModule, location)
  }
  generation.addError(.location(location), substInError)
  return nil
}

// SANY's ThmOrAssumpDefNode constructor calls addSymbol before it sets the node's params, so the symbol table compares arity 0.
func addThmOrAssumpDef(
  _ generation: ModuleGeneration, _ node: ThmOrAssumpDefNode, _ params: [FormalParamNode]
) {
  addSymbol(generation, .thmOrAssumpDef(node))
  node.params = params
}

func processModuleDefinition(
  _ generation: ModuleGeneration, _ instance: Instance, _ definitions: DefinitionList?,
  _ instances: InstanceList?
) throws {
  let span = getDefinitionSpan(generation.file, instance.location, instance.isLocal)
  let location = getSpanLocation(generation.file, span)
  let preComments = getPreComments(generation.file, span.start)
  let name = instance.name ?? ""
  let parameterContext = createContext()
  let nameIndex = instance.isLocal ? span.start + 1 : span.start
  if instance.params.count > 0 { generation.contexts.append(parameterContext) }
  let args = getParams(
    generation, instance.params, TokenSpan(start: nameIndex, end: span.end),
    instance.params.count > 0)
  let instanceeModule = try getModule(generation, instance.module)
  let instanceeContext = instanceeModule.context
  let substs = try processSubstitutions(generation, instance, instanceeContext, location)
  if instance.params.count > 0 { generation.contexts.removeLast() }
  for symbol in getHashtableValues(instanceeContext.table) {
    guard case .opDef(let opDef) = symbol, !opDef.isLocal,
      opDef.defKind == .userDefined || opDef.defKind == .moduleInstance
    else { continue }
    let params = args + (opDef.params ?? [])
    let qualifiedName = "\(name)!\(opDef.name)"
    let node: OpDefNode
    if opDef.defKind == .userDefined {
      let body: ExprNode? =
        substs.count > 0
        ? substituteBody(generation, substs, opDef.body, instanceeModule, location).map {
          ExprNode.substIn($0)
        }
        : opDef.body
      node = createOpDef(
        generation, name: qualifiedName, location: location, params: params, body: body,
        isLocal: instance.isLocal, source: opDef.source ?? opDef, preComments: preComments,
        labels: opDef.labels)
    } else {
      node = createOpDef(
        generation, name: qualifiedName, location: location, defKind: .moduleInstance,
        params: params, isLocal: instance.isLocal, module: opDef.module,
        source: opDef.source ?? opDef, preComments: preComments)
    }
    addSymbol(generation, .opDef(node))
    if opDef.defKind == .userDefined { setRecursionFields(generation, node) }
    if let definitions {
      definitions.items.append(.opDef(node))
    } else {
      generation.currentModule.definitions.append(.opDef(node))
    }
  }
  for symbol in getHashtableValues(instanceeContext.table) {
    guard case .thmOrAssumpDef(let thmDef) = symbol, !thmDef.isLocal else { continue }
    // SANY creates the APSubstInNode before the ThmOrAssumpDefNode that holds it.
    let body: LevelNode =
      substs.count > 0
      ? LevelNode.substIn(
        createSubstIn(
          generation, .apSubstIn, substs, thmDef.body, instanceeModule, location))
      : thmDef.body
    let node = ThmOrAssumpDefNode(
      fields: createLevelFields(generation.getId()),
      name: "\(name)!\(thmDef.name)",
      isTheorem: thmDef.isTheorem,
      body: body,
      params: [],
      isLocal: instance.isLocal,
      location: location,
      module: generation.currentModule,
      source: thmDef.source ?? thmDef,
      labels: thmDef.labels,
      isLeibnizArg: [],
      isLeibniz: false,
      opLevelCond: [],
      maxLevels: [],
      weights: [],
      minMaxLevel: [])
    addThmOrAssumpDef(generation, node, args + thmDef.params)
    if let definitions {
      definitions.items.append(.thmOrAssumpDef(node))
    } else {
      generation.currentModule.definitions.append(.thmOrAssumpDef(node))
    }
  }
  let instanceNode = InstanceNode(
    fields: createLevelFields(generation.getId()), name: name, isLocal: instance.isLocal,
    params: args, module: instanceeModule, substs: substs, location: location)
  if let instances {
    instances.items.append(instanceNode)
  } else {
    generation.currentModule.topLevel.append(.instance(instanceNode))
  }
  let moduleDefinition = createOpDef(
    generation, name: name, location: location, defKind: .moduleInstance, params: args,
    isLocal: instance.isLocal, preComments: preComments)
  addSymbol(generation, .opDef(moduleDefinition))
  if generation.version != TlcVersion.v174 {
    definitions?.items.append(.opDef(moduleDefinition))
  }
}

func reuseSymbol(_ generation: ModuleGeneration, _ symbol: SymbolNode) -> SymbolNode {
  addSymbol(generation, symbol)
  return symbol
}

func generateInstance(
  _ generation: ModuleGeneration, _ instance: Instance, _ isTopLevel: Bool = true,
  _ stepLocation: SanyLocation? = nil
) throws -> InstanceNode {
  let span = getDefinitionSpan(generation.file, instance.location, instance.isLocal)
  let location = stepLocation ?? getSpanLocation(generation.file, span)
  let preComments = getPreComments(generation.file, span.start)
  let instanceeModule = try getModule(generation, instance.module)
  let instanceeContext = instanceeModule.context
  let substs = try processSubstitutions(generation, instance, instanceeContext, location)
  let isLocal = instance.isLocal
  let isInstanceeParameterFree = isParameterFree(instanceeModule)
  for symbol in getHashtableValues(instanceeContext.table) {
    guard case .opDef(let opDef) = symbol, opDef.defKind == .userDefined, !opDef.isLocal
    else { continue }
    func copyFrom(_ module: ModuleNode?, _ body: ExprNode?) -> OpDefNode {
      let node = createOpDef(
        generation, name: opDef.name, location: location, params: opDef.params ?? [], body: body,
        isLocal: isLocal, module: module, source: opDef.source ?? opDef, preComments: preComments,
        labels: opDef.labels)
      addSymbol(generation, .opDef(node))
      return node
    }
    var isOriginParameterFree = true
    if let module = opDef.module {
      isOriginParameterFree = isParameterFree(module)
    }
    let node: OpDefNode
    if isInstanceeParameterFree || isOriginParameterFree {
      if isLocal {
        node = copyFrom(opDef.module, opDef.body)
      } else {
        _ = reuseSymbol(generation, .opDef(opDef))
        node = opDef
      }
    } else {
      node = copyFrom(
        generation.currentModule,
        substituteBody(generation, substs, opDef.body, instanceeModule, location).map {
          ExprNode.substIn($0)
        })
    }
    generation.currentModule.definitions.append(.opDef(node))
    // Deviation from SANY: Generator#generateInstance shares a parameter-free module's OpDefNode (newOdn = odn), so an INSTANCE in a recursive section raises its level everywhere.
    if node !== opDef { setRecursionFields(generation, node) }
  }
  for symbol in getHashtableValues(instanceeContext.table) {
    guard case .thmOrAssumpDef(let thmDef) = symbol, !thmDef.isLocal else { continue }
    func copyFrom(_ module: ModuleNode, _ body: LevelNode) -> ThmOrAssumpDefNode {
      let node = ThmOrAssumpDefNode(
        fields: createLevelFields(generation.getId()),
        name: thmDef.name,
        isTheorem: thmDef.isTheorem,
        body: body,
        params: [],
        isLocal: isLocal,
        location: location,
        module: module,
        source: thmDef.source ?? thmDef,
        labels: thmDef.labels,
        isLeibnizArg: thmDef.isLeibnizArg,
        isLeibniz: thmDef.isLeibniz,
        opLevelCond: thmDef.opLevelCond,
        maxLevels: thmDef.maxLevels,
        weights: thmDef.weights,
        minMaxLevel: thmDef.minMaxLevel)
      addThmOrAssumpDef(generation, node, thmDef.params)
      return node
    }
    let node: ThmOrAssumpDefNode
    if !isInstanceeParameterFree {
      if isParameterFree(thmDef.module) {
        if isLocal {
          node = copyFrom(generation.currentModule, thmDef.body)
        } else {
          node = thmDef
        }
      } else {
        node = copyFrom(
          generation.currentModule,
          .substIn(
            createSubstIn(
              generation, .apSubstIn, substs, thmDef.body, instanceeModule, location)))
      }
    } else if isLocal {
      node = copyFrom(thmDef.module, thmDef.body)
    } else {
      _ = reuseSymbol(generation, .thmOrAssumpDef(thmDef))
      node = thmDef
    }
    if isTopLevel { generation.currentModule.definitions.append(.thmOrAssumpDef(node)) }
  }
  let instanceNode = InstanceNode(
    fields: createLevelFields(generation.getId()), name: nil, isLocal: isLocal, params: [],
    module: instanceeModule, substs: substs, location: location)
  if isTopLevel { generation.currentModule.topLevel.append(.instance(instanceNode)) }
  return instanceNode
}

func getOperatorSpan(_ file: SourceFile, _ start: Int, _ arity: Int) -> TokenSpan {
  if arity == 0 { return TokenSpan(start: start, end: start) }
  if isToken(file, start, "_") {
    return TokenSpan(
      start: start, end: isToken(file, start + 2, "_") ? start + 2 : start + 1)
  }
  if isToken(file, start + 1, "(") {
    return TokenSpan(start: start, end: getMatchingIndex(file, start + 1))
  }
  return TokenSpan(start: start, end: isToken(file, start + 1, "_") ? start + 1 : start)
}

func getDeclarationSpan(_ file: SourceFile, _ declaration: Declaration) -> TokenSpan {
  getOperatorSpan(file, getUnitSpan(file, declaration.location).start, declaration.arity)
}

@discardableResult
func createDeclaration(
  _ generation: ModuleGeneration, _ declaration: Declaration, _ declKind: Int
) -> OpDeclNode {
  let span = getDeclarationSpan(generation.file, declaration)
  let node = OpDeclNode(
    fields: createLevelFields(generation.getId()),
    name: resolveSynonym(declaration.name),
    arity: declaration.arity,
    declKind: declKind,
    location: getSpanLocation(generation.file, span),
    module: generation.currentModule)
  node.fields.levelChecked = 1
  node.fields.level = declKind == variableDeclKind ? 1 : 0
  if declKind == constantDeclKind {
    node.fields.levelParams.add(.opDecl(node))
    node.fields.allParams.add(.opDecl(node))
  }
  addSymbol(generation, .opDecl(node))
  return node
}

func checkRecursiveSection(
  _ generation: ModuleGeneration, _ location: SourceLocation, _ type: String
) {
  if generation.recursion.unresolvedSum <= 0 { return }
  generation.addError(
    .location(getUnitLocation(generation.file, location)),
    "\(type) may not appear within a recursive definition section.")
}
