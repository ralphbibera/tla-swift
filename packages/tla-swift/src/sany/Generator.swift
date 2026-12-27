import Foundation

struct SanySpecification {
  var root: ModuleNode
  var modules: [ModuleNode]
  var messages: [SanyMessage]
}

struct SanyParsedSource {
  var text: String
  var module: SyntaxModule
}

struct SanyGenerationOptions {
  var onAnalyze: ((String) -> Void)? = nil
  var onModule: ((ModuleNode, [SanyMessage]) -> Void)? = nil
  var version: String? = nil
}


private func createGeneratorSourceFile(name: String, source: String) -> SourceFile {
  let syntaxTokens = (try? tokenizeSyntax(source)) ?? []
  let tokens: [Token] = syntaxTokens.compactMap { token in
    let kind: TokenKind
    switch token.kind {
    case .identifier: kind = .identifier
    case .number, .decimal: kind = .number
    case .string: kind = .string
    case .step: kind = .step
    case .separator: kind = .separator
    case .moduleEnd: kind = .moduleEnd
    case .end: return nil
    case .operatorToken, .keyword: kind = .symbol
    }
    return Token(
      kind: kind, text: token.text, line: token.line, column: token.column,
      endLine: token.line, endColumn: token.endColumn)
  }
  let characters = Array(source)
  var lineOffsets = [0, 0]
  for index in 0..<characters.count {
    if characters[index] == "\n"
      || (characters[index] == "\r"
        && (index + 1 >= characters.count || characters[index + 1] != "\n"))
    {
      lineOffsets.append(index + 1)
    }
  }
  return SourceFile(name: name, source: source, tokens: tokens, lineOffsets: lineOffsets)
}

private func getKindName(_ symbol: SymbolNode) -> String {
  switch symbol {
  case .opDef, .formalParam: return "definition"
  default: return "declaration"
  }
}

private func isLocalSymbol(_ symbol: SymbolNode) -> Bool {
  switch symbol {
  case .opDef(let node): return node.isLocal
  case .thmOrAssumpDef(let node): return node.isLocal
  default: return false
  }
}

private func symbolLocation(_ symbol: SymbolNode) -> SanyMessageLocation {
  symbolMessageLocation(symbol)
}

private func canMergeSymbol(_ symbol: SymbolNode) -> Bool {
  guard isLocalSymbol(symbol) else { return true }
  switch symbol {
  case .module, .formalParam, .opDecl: return true
  default: return false
  }
}

func generateSanySpecification(
  _ sources: [SanyParsedSource],
  options: SanyGenerationOptions = SanyGenerationOptions()
) -> SanySpecification {
  var messages: [SanyMessage] = []
  let addError: (SanyMessageLocation, String) -> Void = { location, text in
    addSanyMessage(
      &messages, SanyMessage(location: location, text: text, isWarning: false))
  }
  let addWarning: (SanyMessageLocation, String) -> Void = { location, text in
    addSanyMessage(
      &messages, SanyMessage(location: location, text: text, isWarning: true))
  }
  var lastId = options.version == "1.7.4" ? -1 : 0
  let getId: () -> Int = {
    lastId += 1
    return lastId
  }
  if options.version != "1.7.4" { _ = createBuiltins(getId) }
  let builtins = createBuiltins(getId)
  _ = getId()
  var builtinsByName: [String: OpDefNode] = [:]
  for builtin in builtins { builtinsByName[builtin.name] = builtin }
  var externalModules: [String: ModuleNode] = [:]
  var assumeProveScopes: [ObjectIdentifier: AssumeProveScope] = [:]
  var labelGoals: [ObjectIdentifier: LabelGoal] = [:]
  var currentNullApplicationId = 0

  func generateModule(
    _ ast: SyntaxModule,
    _ file: SourceFile,
    _ parent: ModuleNode?,
    _ contexts: [SanyContext],
    recursion initialRecursion: Recursion? = nil
  ) -> ModuleNode {
    let currentModule = ModuleNode(
      id: getId(), name: ast.name, location: getUnitLocation(file, ast.location),
      context: getTopContext(contexts))
    parent?.definitions.append(.symbol(.module(currentModule)))
    let generation = ModuleGeneration(
      version: options.version, builtinsByName: builtinsByName, currentModule: currentModule,
      addError: addError, addWarning: addWarning, nextId: getId,
      nullApplicationId: currentNullApplicationId)
    generation.file = file
    generation.contexts = contexts
    generation.externalModules = externalModules
    generation.recursion = initialRecursion
      ?? Recursion(sectionCount: 0, unresolvedCount: [0], unresolvedSum: 0)
    generation.assumeProveScopes = assumeProveScopes
    generation.labelGoals = labelGoals
    generation.generateLet = { expression in generateLet(generation, expression) }
    generation.selectorToNode = createSelectorResolver(SelectorGenerator(
      version: options.version,
      resolveSymbol: { name in resolveSymbol(generation.contexts, name: name) },
      resolveSynonym: Operators.canonical,
      generateExpression: { expression in generateExpression(generation, expression) },
      generateArgument: { `operator`, index, argument, location in
        generateArgument(
          generation, operator: `operator`, index: index, written: argument,
          operatorLocation: location)
      },
      createOpAppl: { `operator`, operands, location in
        let node = createOpAppl(generation, operator: `operator`, operands: operands, location: location)
        matchArguments(generation, operator: `operator`, operands: operands, location: location)
        return node
      },
      createOpArg: { `operator`, location in
        createOpArg(generation, operator: `operator`, location: location)
      },
      createFormalParam: { name, arity, location in
        createFormalParam(generation, name: name, arity: arity, location: location, isAdded: false)
      },
      createLambda: { params, body, location in
        let point = SourcePosition(line: location.beginLine, column: location.beginColumn)
        let index = getTokenIndex(file, point)
        return createOpDef(generation, name: "LAMBDA", location: location, params: params) { node in
          node.body = body
          node.preComments = getPreComments(file, index)
        }
      },
      copySubstIn: { prefix, body in
        createSubstIn(
          generation, kind: "SubstIn", substs: prefix.substs, body: .expr(.expr(body)),
          instantiatedModule: prefix.instantiatedModule, location: prefix.location,
          instantiatingModule: prefix.instantiatingModule)
      },
      getBuiltin: { name in try! getBuiltin(generation, name) },
      addError: { location, text in
        addError(messageLocation(location), text)
        return createNullNode(generation)
      },
      isOutOfLabelScope: { label in
        guard let goal = generation.labelGoals[ObjectIdentifier(label)] else { return false }
        return goal.clause < goal.scope.isDeclaredBefore.count
          && goal.scope.isDeclaredBefore[goal.clause]
          && goal.scope.isSuffices == goal.scope.isInProof
      },
      isOutOfClauseScope: { assumeProve, position in
        guard let scope = generation.assumeProveScopes[ObjectIdentifier(assumeProve)] else {
          return false
        }
        return position - 1 < scope.isDeclaredBefore.count
          && scope.isDeclaredBefore[position - 1]
          && (!scope.hasGoal || scope.isSuffices == scope.isInProof)
      }
    ))

    for name in ast.extends {
      let extendee = try! getModule(generation, name: name)
      currentModule.extendees.append(extendee)
      let context = getTopContext(contexts)
      for symbol in extendee.context.symbols {
        if !canMergeSymbol(symbol) { continue }
        let existing: SymbolNode? = {
          if case .module = symbol { return getContextModule(context, symbol.name) }
          return getContextSymbol(context, symbol.name)
        }()
        if existing == nil {
          addToContext(context, symbol)
        } else if let existing, existing != symbol, kindName(existing) != kindName(symbol) {
            addError(
              symbolLocation(symbol),
              "The \(getKindName(symbol)) of '\(symbol.name)' conflicts with \nits \(getKindName(existing)) at \(formatSanyLocation(symbolLocation(existing))).")
        } else if let existing, existing != symbol, !isSameOrigin(existing, symbol) {
            addWarning(
              symbolLocation(symbol),
              "Warning: the \(getKindName(existing)) of '\(symbol.name)' conflicts with \nits \(getKindName(existing)) at \(formatSanyLocation(symbolLocation(existing))).")
        }
      }
      currentModule.topLevel.append(contentsOf: extendee.topLevel)
    }

    for unit in ast.units {
      switch unit.kind {
      case .variables:
        checkRecursiveSection(generation, unit.location, "A VARIABLE declaration")
        for declaration in unit.declarations {
          _ = createDeclaration(generation, declaration, declKind: VARIABLE_DECL_KIND)
        }
      case .constants:
        checkRecursiveSection(generation, unit.location, "A declaration")
        for declaration in unit.declarations {
          _ = createDeclaration(generation, declaration, declKind: CONSTANT_DECL_KIND)
        }
      case .recursive:
        processRecursive(generation, unit.declarations)
      case .definition:
        var none: [AnyDefNode]? = nil
        if unit.definition!.kind == .function {
          processFunction(generation, unit.definition!, &none)
        } else {
          processOperator(generation, unit.definition!, &none)
        }
      case .instance:
        if unit.instance!.name == nil {
          _ = generateInstance(generation, unit.instance!)
        } else {
          var noneDefs: [AnyDefNode]? = nil
          var noneInstances: [InstanceNode]? = nil
          processModuleDefinition(generation, unit.instance!, &noneDefs, &noneInstances)
        }
      case .assumption:
        checkRecursiveSection(generation, unit.assumption!.location, "An ASSUME")
        processAssumption(generation, unit.assumption!)
      case .theorem:
        checkRecursiveSection(generation, unit.theorem!.location, "A THEOREM")
        processTheorem(generation, unit.theorem!)
      case .use:
        checkRecursiveSection(generation, unit.use!.location, "A USE or HIDE")
        currentModule.topLevel.append(.useOrHide(generateUseOrHide(generation, unit.use!)))
      case .module:
        let inner = generateModule(
          unit.module!, file, currentModule,
          contexts + [SanyContext()], recursion: generation.recursion)
        currentModule.opDefsInRecursiveSection.append(
          contentsOf: inner.opDefsInRecursiveSection)
        if let existing = resolveModule(generation, name: inner.name) {
          addError(
            messageLocation(inner.location),
            "Multiply-defined module '\(inner.name)': this definition or declaration conflicts \nwith the one at \(formatSanyLocation(messageLocation(existing.location))).")
        } else {
          addToContext(getTopContext(contexts), .module(inner))
        }
      }
    }
    checkForUndefinedRecursiveOps(generation)
    return currentModule
  }

  var modules: [ModuleNode] = []
  for source in sources {
    let name = source.module.name
    options.onAnalyze?(name)
    var generatedIds: [Int] = []
    for _ in 0..<4 { generatedIds.append(getId()) }
    currentNullApplicationId = generatedIds[1]
    let context = SanyContext()
    for builtin in builtins.reversed() { addToContext(context, .opDef(builtin)) }
    let file = createGeneratorSourceFile(name: name, source: source.text)
    let module = generateModule(source.module, file, nil, [context])
    externalModules[name] = module
    if !messages.contains(where: { !$0.isWarning }) {
      let check = LevelCheck(messages: messages, isTlc174: options.version == "1.7.4")
      _ = checkModuleLevels(module, check)
      messages = check.messages
    }
    options.onModule?(module, messages)
    modules.append(module)
  }
  return SanySpecification(
    root: modules[modules.count - 1], modules: modules, messages: messages)
}

private func kindName(_ symbol: SymbolNode) -> String {
  switch symbol {
  case .opDef: return "OpDef"
  case .formalParam: return "FormalParam"
  case .opDecl: return "OpDecl"
  case .thmOrAssumpDef: return "ThmOrAssumpDef"
  case .module: return "Module"
  }
}
