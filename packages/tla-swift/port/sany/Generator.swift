/// tla-ts src/sany/generator.ts, lines 66-324

func getKindName(_ symbol: SymbolNode) -> String {
  switch symbol {
  case .opDef, .formalParam: return "definition"
  default: return "declaration"
  }
}

private func isSameKind(_ left: SymbolNode, _ right: SymbolNode) -> Bool {
  switch (left, right) {
  case (.formalParam, .formalParam): return true
  case (.opDecl, .opDecl): return true
  case (.opDef, .opDef): return true
  case (.thmOrAssumpDef, .thmOrAssumpDef): return true
  case (.module, .module): return true
  default: return false
  }
}

func generateSanySpecification(
  _ sources: [ParsedSource],
  _ options: SanyGenerationOptions = SanyGenerationOptions()
) throws -> SanySpecification {
  let list = SanyMessageList()
  let addError: (SanyMessageLocation?, String) -> Void = { location, text in
    addSanyMessage(
      &list.items,
      SanyMessage(location: location, text: text, isWarning: false, code: nil))
  }
  let addWarning: (SanyLocation?, String) -> Void = { location, text in
    addSanyMessage(
      &list.items,
      SanyMessage(
        location: location.map { .location($0) }, text: text, isWarning: true, code: nil))
  }
  var lastId = options.version == .v174 ? -1 : 0
  func getId() -> Int {
    lastId += 1
    return lastId
  }
  var nullApplicationId = 0

  // SANY creates the builtins twice, in Context's static initializer and in frontEndInitialize.
  if options.version != .v174 { _ = createBuiltins(getId) }
  let builtins = createBuiltins(getId)
  _ = getId()
  let builtinsByName = OrderedMap<String, OpDefNode>(
    builtins.map { (key: $0.name, value: $0) })
  let externalModules = OrderedMap<String, ModuleNode>()
  let assumeProveScopes = WeakMap<AssumeProveNode, AssumeProveScope>()
  let labelGoals = WeakMap<LabelNode, LabelGoal>()

  func generateModule(
    _ ast: Module,
    _ file: SourceFile,
    _ parent: ModuleNode?,
    _ contexts: [SanyContext],
    _ recursion: Recursion = Recursion()
  ) throws -> ModuleNode {
    let currentModule = ModuleNode(
      id: getId(),
      name: ast.name,
      location: getUnitLocation(file, ast.location),
      extendees: [],
      context: getTopContext(contexts),
      constantDecls: nil,
      variableDecls: nil,
      opDefs: nil,
      thmOrAssDefs: nil,
      topLevel: [],
      definitions: [],
      opDefsInRecursiveSection: [],
      isLevelChecked: false,
      levelCorrect: true,
      argLevelParams: OrderedMap(),
      levelConstraints: OrderedMap(),
      argLevelConstraints: OrderedMap(),
      records: [])
    if let parent { parent.definitions.append(.module(currentModule)) }
    let generation = ModuleGeneration(
      version: options.version,
      addError: addError,
      addWarning: addWarning,
      getId: getId,
      builtinsByName: builtinsByName,
      externalModules: externalModules,
      nullApplicationId: nullApplicationId,
      file: file,
      contexts: contexts,
      currentModule: currentModule,
      recursion: recursion,
      assumeProveScopes: assumeProveScopes,
      labelGoals: labelGoals)
    generation.generateLet = { [unowned generation] expression in
      try generateLet(generation, expression)
    }
    generation.selectorToNode = createSelectorResolver(
      SelectorGenerator(
        version: options.version,
        resolveSymbol: { [unowned generation] name in
          resolveSymbol(generation.contexts, name)
        },
        resolveSynonym: { resolveSynonym($0) },
        generateExpression: { [unowned generation] expression in
          try generateExpression(generation, expression)
        },
        generateArgument: { [unowned generation] `operator`, index, argument, location in
          try generateArgument(generation, `operator`, index, argument, location)
        },
        createOpAppl: { [unowned generation] `operator`, operands, location in
          let node = createOpAppl(generation, `operator`, operands, location)
          matchArguments(generation, `operator`, operands, location)
          return node
        },
        createOpArg: { [unowned generation] `operator`, location in
          createOpArg(generation, `operator`, location)
        },
        createFormalParam: { [unowned generation] name, arity, location in
          createFormalParam(generation, name, arity, location, false)
        },
        createLambda: { [unowned generation] params, body, location in
          createOpDef(
            generation,
            name: "LAMBDA",
            location: location,
            params: params,
            body: body,
            preComments: getPreComments(
              file,
              getTokenIndex(
                file, Point(line: location.beginLine, column: location.beginColumn))))
        },
        copySubstIn: { [unowned generation] prefix, body in
          createSubstIn(
            generation,
            .substIn,
            prefix.substs,
            body.asLevelNode,
            prefix.instantiatedModule,
            prefix.location,
            prefix.instantiatingModule)
        },
        getBuiltin: { [unowned generation] name in
          try getBuiltin(generation, name)
        },
        addError: { [unowned generation] location, text in
          addError(.location(location), text)
          return try createNullNode(generation)
        },
        isOutOfLabelScope: { [unowned generation] label in
          guard let goal = generation.labelGoals.get(label) else { return false }
          return (getItem(goal.scope.isDeclaredBefore, goal.clause) ?? false)
            && goal.scope.isSuffices == goal.scope.isInProof
        },
        isOutOfClauseScope: { [unowned generation] assumeProve, position in
          guard let scope = generation.assumeProveScopes.get(assumeProve) else { return false }
          return (getItem(scope.isDeclaredBefore, position - 1) ?? false)
            && (!scope.hasGoal || scope.isSuffices == scope.isInProof)
        }))

    for name in ast.extends {
      let extendee = try getModule(generation, name)
      currentModule.extendees.append(extendee)
      let context = getTopContext(generation.contexts)
      for symbol in extendee.context.symbols {
        var isLocal = false
        switch symbol {
        case .opDef(let node): isLocal = node.isLocal
        case .thmOrAssumpDef(let node): isLocal = node.isLocal
        default: break
        }
        if isLocal { continue }
        let existing: SymbolNode? =
          if case .module = symbol {
            getContextModule(context, symbol.name)
          } else {
            getContextSymbol(context, symbol.name)
          }
        if existing == nil {
          addToContext(context, symbol)
        } else if let existing {
          if existing != symbol && !isSameKind(existing, symbol) {
            addError(
              symbol.location.map { .location($0) },
              "The \(getKindName(symbol)) of '\(symbol.name)' conflicts with \nits \(getKindName(existing)) at \(formatSanyLocation(existing.location.map { .location($0) }))."
            )
          } else if existing != symbol && !isSameOrigin(existing, symbol) {
            // SANY's Context.mergeExtendContext names the kind of the existing symbol twice.
            addWarning(
              symbol.location,
              "Warning: the \(getKindName(existing)) of '\(symbol.name)' conflicts with \nits \(getKindName(existing)) at \(formatSanyLocation(existing.location.map { .location($0) }))."
            )
          }
        }
      }
      for definition in extendee.topLevel { currentModule.topLevel.append(definition) }
    }

    for unit in ast.units {
      switch unit.kind {
      case .variables:
        checkRecursiveSection(generation, unit.location, "A VARIABLE declaration")
        for declaration in unit.declarations {
          createDeclaration(generation, declaration, variableDeclKind)
        }
      case .constants:
        checkRecursiveSection(generation, unit.location, "A declaration")
        for declaration in unit.declarations {
          createDeclaration(generation, declaration, constantDeclKind)
        }
      case .recursive:
        processRecursive(generation, unit.declarations)
      case .definition:
        if unit.definition!.kind == .function {
          try processFunction(generation, unit.definition!, nil)
        } else {
          try processOperator(generation, unit.definition!, nil)
        }
      case .instance:
        if unit.instance!.name == nil {
          _ = try generateInstance(generation, unit.instance!)
        } else {
          try processModuleDefinition(generation, unit.instance!, nil, nil)
        }
      case .assumption:
        checkRecursiveSection(generation, unit.assumption!.location, "An ASSUME")
        try processAssumption(generation, unit.assumption!)
      case .theorem:
        checkRecursiveSection(generation, unit.theorem!.location, "A THEOREM")
        try processTheorem(generation, unit.theorem!)
      case .use:
        checkRecursiveSection(generation, unit.use!.location, "A USE or HIDE")
        currentModule.topLevel.append(.useOrHide(try generateUseOrHide(generation, unit.use!)))
      case .module:
        checkRecursiveSection(generation, unit.module!.location, "A MODULE ")
        let inner = try generateModule(
          unit.module!,
          file,
          currentModule,
          generation.contexts + [createContext()],
          generation.recursion)
        for definition in inner.opDefsInRecursiveSection {
          currentModule.opDefsInRecursiveSection.append(definition)
        }
        let binding = resolveModule(generation, inner.name)
        if binding == nil {
          addToContext(getTopContext(generation.contexts), .module(inner))
        } else if let binding {
          if binding !== inner {
            addError(
              .location(inner.location),
              "Multiply-defined module '\(inner.name)': this definition or declaration conflicts \nwith the one at \(formatSanyLocation(binding.location))."
            )
          }
        }
      }
    }

    checkForUndefinedRecursiveOps(generation)

    return currentModule
  }
  let modules = try sources.map { source in
    let name = source.module.name
    options.onAnalyze?(name)
    // SANY's Generator creates nullODN, nullOAN, nullOpArg and nullLabelNode for each module.
    _ = getId()
    nullApplicationId = getId()
    _ = getId()
    _ = getId()
    let context = createContext()
    for builtin in builtins.reversed() { addToContext(context, .opDef(builtin)) }
    let module = try generateModule(
      source.module,
      createSourceFile(name: name, source: source.text, sourceTokens: source.tokens),
      nil,
      [context])
    externalModules.set(name, module)
    try options.onModule?(module, list)
    return module
  }
  return SanySpecification(
    root: modules[modules.count - 1], modules: modules, messages: list.items)
}
