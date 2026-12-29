/// tla-ts src/sany/generator-proofs.ts, lines 85-660

private func getNewSymbolKind(_ level: SymbolLevel) -> (declKind: Int, level: Int) {
  switch level {
  case .constant: return (declKind: newConstantKind, level: 0)
  case .variable: return (declKind: 25, level: 1)
  case .state: return (declKind: 26, level: 1)
  case .action: return (declKind: 27, level: 2)
  case .temporal: return (declKind: 28, level: 3)
  }
}

func getFactModules(
  _ generation: ModuleGeneration, _ name: String, _ location: SourceLocation
) -> [ModuleNode] {
  let module =
    resolveModule(generation, name)
    ?? (name == generation.currentModule.name ? generation.currentModule : nil)
  if let module { return [module] }
  generation.addError(
    .location(getTokenLocation(generation.file, getTokenIndex(generation.file, location) + 1)),
    "Module `\(name)' used without being extended or instantiated."
  )
  return []
}

func generateFacts(_ generation: ModuleGeneration, _ facts: [Fact]) throws -> [FactNode] {
  var nodes: [FactNode] = []
  for fact in facts {
    switch fact {
    case .moduleFact(let name, let location):
      for module in getFactModules(generation, name, location) { nodes.append(.module(module)) }
    case .expression(let expression):
      let reference: Expression
      if expression.kind == .exceptAt {
        let identifier = Expression(kind: .identifier, location: expression.location)
        identifier.name = "@"
        reference = identifier
      } else if expression.kind == .operatorReference {
        let identifier = Expression(kind: .identifier, location: expression.location)
        identifier.name = expression.operatorName
        reference = identifier
      } else {
        reference = expression
      }
      let items = getSelectorItems(reference)
      guard let items, isGeneralId(items) else {
        nodes.append(try generateExpression(generation, expression).asLevelNode.asFactNode)
        continue
      }
      let node = try generateSelector(generation, reference, 0, true, false)
      switch node {
      case .thmOrAssumpDef:
        throw TlaSyntaxError("Expected a fact")
      case .fact(let factNode):
        nodes.append(factNode)
      }
    }
  }
  return nodes
}

func generateDefs(
  _ generation: ModuleGeneration, _ defs: [Fact], _ defErrors: [Int: [DefEntryError]]?
) throws -> [ProofDefNode] {
  var nodes: [ProofDefNode] = []
  for (index, fact) in defs.enumerated() {
    switch fact {
    case .moduleFact(let name, let location):
      for module in getFactModules(generation, name, location) { nodes.append(.module(module)) }
    case .expression(let expression):
      let entryErrors = defErrors?[index] ?? []
      for error in entryErrors {
        generation.addError(.location(error.location), error.message)
      }
      if entryErrors.count > 0 { continue }
      let location = getLocation(generation.file, expression)
      // Deviation from SANY: Generator#genIdToSelector throws an internal error on the arguments of a name after a prefix, as in DEF A!B(1); tla-swift passes them to the selector, which rejects them.
      let binder: Expression
      if let entryBinder = getDefEntryBinder(expression) {
        binder = entryBinder
      } else if expression.kind == .operatorReference {
        let identifier = Expression(kind: .identifier, location: expression.location)
        identifier.name = expression.operatorName
        binder = identifier
      } else {
        binder = expression
      }
      let symbol = try generateSelector(generation, binder, -1, false, true, location)
      let definition: ProofDefNode?
      switch symbol {
      case .fact(.opDef(let node)):
        definition = .opDef(node)
      case .thmOrAssumpDef(let node) where !node.name.hasPrefix("<"):
        definition = .thmOrAssumpDef(node)
      default:
        definition = nil
      }
      if let definition {
        nodes.append(definition)
      } else {
        generation.addError(
          .location(location), "DEF clause entry should describe a defined operator.")
      }
    }
  }
  return nodes
}

func checkKeywordOnly(
  _ generation: ModuleGeneration, _ isOnly: Bool, _ facts: [Fact], _ defs: [Fact],
  _ location: SanyLocation
) {
  if isOnly || facts.count + defs.count > 0 { return }
  generation.addError(.location(location), "Empty BY, USE, or HIDE")
}

func generateUseOrHide(_ generation: ModuleGeneration, _ use: UseOrHide) throws -> UseOrHideNode {
  let location = getUnitLocation(generation.file, use.location)
  checkKeywordOnly(generation, use.isOnly, use.facts, use.defs, location)
  let facts = try generateFacts(generation, use.facts)
  let defs = try generateDefs(generation, use.defs, use.defErrors)
  if facts.count + defs.count == 0 {
    generation.addError(.location(location), "Empty USE or HIDE statement.")
  }
  if use.kind == .hide {
    // Deviation from SANY: UseOrHideNode#factCheck crashes on a fact whose operator Generator#generateExpression could not resolve, where tla-swift reports it like a null node.
    for fact in facts {
      if case .opAppl(let application) = fact {
        if case .thmOrAssumpDef = application.operator {
        } else {
          generation.addError(
            .location(fact.location),
            "The only expression allowed as a fact in a HIDE is \nthe name of a theorem, assumption, or step."
          )
        }
      }
    }
  }
  return UseOrHideNode(
    fields: createLevelFields(generation.getId()),
    facts: facts,
    defs: defs,
    isOnly: use.isOnly,
    isHide: use.kind == .hide,
    location: location
  )
}

func generateNewSymbol(_ generation: ModuleGeneration, _ symbol: NewSymbol) throws -> NewSymbNode {
  let span = getUnitSpan(generation.file, symbol.location)
  let set: ExprNode?
  if let symbolSet = symbol.set {
    set = try generateExpression(generation, symbolSet)
  } else {
    set = nil
  }
  let nameIndex = findNameOrKeyword(generation.file, span.start, symbol.name)
  let kind = getNewSymbolKind(symbol.level)
  let fields = createLevelFields(generation.getId())
  fields.levelChecked = 1
  fields.level = kind.level
  let declaration = OpDeclNode(
    fields: fields,
    name: resolveSynonym(symbol.name),
    arity: symbol.arity,
    declKind: kind.declKind,
    location: getSpanLocation(
      generation.file,
      getOperatorSpan(generation.file, nameIndex, symbol.arity)
    ),
    module: generation.currentModule
  )
  addSymbol(generation, .opDecl(declaration))
  return NewSymbNode(
    fields: createLevelFields(generation.getId()),
    declaration: declaration,
    set: set,
    location: getSpanLocation(generation.file, span)
  )
}

func generateAssumeProve(
  _ generation: ModuleGeneration, _ assumeProve: AssumeProve, _ depth: Int,
  _ isSufficesGoal: Bool? = nil
) throws -> AssumeProveNode {
  let span = getUnitSpan(generation.file, assumeProve.location)
  let isBoxed = assumeProve.isBoxed == true
  let assumeLocation = getSpanLocation(
    generation.file,
    TokenSpan(start: span.start, end: isBoxed ? span.start + 1 : span.start)
  )
  if isBoxed != (assumeProve.isProveBoxed == true) {
    generation.addError(
      .location(assumeLocation),
      isBoxed
        ? "[]ASSUME matched by PROVE instead of []PROVE"
        : "ASSUME matched by []PROVE instead of PROVE"
    )
  }
  // SANY numbers the AssumeProveNode before it generates its clauses.
  let id = generation.getId()
  if depth > 1 { generation.contexts.append(createContext()) }
  if isBoxed && generation.contexts.contains(where: { generation.assumeContexts.has($0) }) {
    generation.addError(
      .location(assumeLocation),
      "[]ASSUME used within the scope of an ordinary ASSUME's assumptions"
    )
  }
  if !isBoxed { generation.assumeContexts.add(getTopContext(generation.contexts)) }
  let scope = AssumeProveScope(
    isDeclaredBefore: [false],
    hasGoal: isSufficesGoal != nil,
    isSuffices: isSufficesGoal ?? false,
    isInProof: true
  )
  generation.assumeProveState.depth = depth
  generation.assumeProveState.setDeclared(depth, false)
  if depth == 1 {
    generation.assumeProveState.goal = isSufficesGoal != nil ? scope : nil
    generation.assumeProveState.goalClause = 0
  }
  var assumptions: [LevelNode] = []
  for (index, assumption) in assumeProve.assumptions.enumerated() {
    var isNew = false
    if case .newSymbol = assumption { isNew = true }
    let node: LevelNode
    switch assumption {
    case .assumeProve(let inner):
      if let label = inner.label {
        node = try generateLabel(
          generation,
          label.name,
          getUnitLocation(generation.file, label.location),
          { .assumeProve(try generateAssumeProve(generation, inner, depth + 1)) }
        ).asLevelNode
      } else {
        node = .assumeProve(try generateAssumeProve(generation, inner, depth + 1))
      }
    case .newSymbol(let symbol):
      node = .newSymb(try generateNewSymbol(generation, symbol))
    case .expression(let expression):
      node = try generateExpression(generation, expression).asLevelNode
    }
    generation.assumeProveState.depth = depth
    if isNew { generation.assumeProveState.setDeclared(depth, true) }
    scope.isDeclaredBefore.append(scope.isDeclaredBefore[index] || isNew)
    if depth == 1 { generation.assumeProveState.goalClause += 1 }
    assumptions.append(node)
  }
  let conclusion = try generateExpression(generation, assumeProve.conclusion)
  if depth > 1 { _ = generation.contexts.popLast() }
  generation.assumeProveState.depth = depth - 1
  if depth == 1 { generation.assumeProveState.goal = nil }
  let node = AssumeProveNode(
    fields: createLevelFields(id),
    assumptions: assumptions,
    goal: conclusion,
    isSuffices: scope.isSuffices,
    isBoxed: isBoxed,
    location: getSpanLocation(generation.file, span)
  )
  generation.assumeProveScopes.set(node, scope)
  return node
}

func createTheoremDefinition(
  _ generation: ModuleGeneration, _ id: Int, _ name: String, _ body: LevelNode,
  _ location: SanyLocation, _ labels: OrderedMap<String, LabelNode>, _ isTheorem: Bool = true
) -> ThmOrAssumpDefNode {
  ThmOrAssumpDefNode(
    fields: createLevelFields(id),
    name: name,
    isTheorem: isTheorem,
    body: body,
    params: [],
    isLocal: false,
    location: location,
    module: generation.currentModule,
    source: nil,
    labels: labels,
    isLeibnizArg: [],
    isLeibniz: false,
    opLevelCond: [],
    maxLevels: [],
    weights: [],
    minMaxLevel: []
  )
}

func generateLeafProof(_ generation: ModuleGeneration, _ proof: Proof) throws -> LeafProofNode {
  let location = getUnitLocation(generation.file, proof.location)
  if proof.kind == .by {
    checkKeywordOnly(generation, proof.isOnly, proof.facts, proof.defs, location)
  }
  let facts = proof.kind == .by ? try generateFacts(generation, proof.facts) : []
  let defs = proof.kind == .by ? try generateDefs(generation, proof.defs, proof.defErrors) : []
  // The UseOrHideNode SANY makes of a BY proof's facts and definitions.
  if proof.kind == .by { _ = generation.getId() }
  if proof.kind == .by && facts.count + defs.count == 0 {
    generation.addError(.location(location), "Empty BY")
  }
  return LeafProofNode(
    fields: createLevelFields(generation.getId()),
    facts: facts,
    defs: defs,
    isOmitted: proof.kind == .omitted,
    isOnly: proof.kind == .by && proof.isOnly,
    location: location
  )
}

func generateStepBody(
  _ generation: ModuleGeneration, _ body: StepBody, _ bodySpan: TokenSpan
) throws -> OpApplNode? {
  let bodyLocation = getSpanLocation(generation.file, bodySpan)
  switch body.kind {
  case .have:
    return try applyBuiltin(
      generation,
      "$Have",
      [try generateExpression(generation, body.expression!).asExprOrOpArgNode],
      bodyLocation
    )
  case .caseOf:
    return try applyBuiltin(
      generation,
      "$Pfcase",
      [try generateExpression(generation, body.expression!).asExprOrOpArgNode],
      bodyLocation
    )
  case .witness:
    let operands: [ExprOrOpArgNode?] = try body.expressions.map {
      try generateExpression(generation, $0).asExprOrOpArgNode
    }
    return try applyBuiltin(generation, "$Witness", operands, bodyLocation)
  case .qed:
    return try applyBuiltin(generation, "$Qed", [], bodyLocation)
  case .take, .pick:
    let isPick = body.kind == .pick
    let name = isPick ? "$Pick" : "$Take"
    if isPick { generation.contexts.append(createContext()) }
    let getOperands: ([FormalParamNode]) throws -> [ExprOrOpArgNode?] = { params in
      if body.kind == .pick {
        let operand = try generateWithParams(generation, params, body.body!)
        return [operand.asExprOrOpArgNode]
      }
      return []
    }
    if body.bounds.count > 0 {
      let bounds = try generateBounds(generation, body.bounds, bodySpan.start)
      let operands = try getOperands(bounds.bounded.flatMap { $0 })
      return try applyBuiltin(
        generation, name, operands, bodyLocation,
        OpApplBinding(bounded: bounds.bounded, tupleOrs: bounds.tupleOrs, ranges: bounds.ranges))
    }
    let indexes = findNameTokens(generation.file, bodySpan.start, bodySpan.end + 1, body.names)
    let unbounded = body.names.enumerated().map { index, paramName in
      createFormalParam(
        generation, paramName, 0, getTokenLocation(generation.file, indexes[index]), true)
    }
    let operands = try getOperands(unbounded)
    return try applyBuiltin(
      generation, name, operands, bodyLocation, OpApplBinding(unbounded: unbounded))
  default:
    return nil
  }
}

func generateProof(_ generation: ModuleGeneration, _ proof: Proof) throws -> ProofNode {
  if proof.kind != .steps { return .leafProof(try generateLeafProof(generation, proof)) }
  let proofContext = createContext()
  generation.contexts.append(proofContext)
  let instances = InstanceList()
  var sufficesContexts: [SanyContext] = []
  let atSteps = getAtSteps(proof.steps)
  var previousRight: ExprOrOpArgNode? = nil
  func generateOtherStep(
    _ body: StepBody, _ stepSpan: TokenSpan, _ bodySpan: TokenSpan
  ) throws -> ProofStepNode? {
    if body.kind == .define {
      var defs: [OpDefNode] = []
      for definition in body.definitions {
        let defined = DefinitionList()
        switch definition {
        case .instance(let instance):
          try processModuleDefinition(generation, instance, defined, instances)
        case .definition(let definition):
          if definition.kind == .function {
            try processFunction(generation, definition, defined)
          } else {
            try processOperator(generation, definition, defined)
          }
        }
        let last: AnyDefNode?
        switch definition {
        case .instance:
          last = defined.items.last
        case .definition:
          last = getItem(defined.items, 0)
        }
        guard let last, case .opDef(let node) = last else {
          throw TlaSyntaxError("A DEFINE step defines no operator")
        }
        defs.append(node)
      }
      return .defStep(
        DefStepNode(
          fields: createLevelFields(generation.getId()),
          defs: defs,
          location: getSpanLocation(generation.file, bodySpan)
        ))
    }
    if body.kind == .useOrHide {
      let node = try generateUseOrHide(generation, body.useOrHide!)
      return .useOrHide(
        UseOrHideNode(
          fields: node.fields,
          facts: node.facts,
          defs: node.defs,
          isOnly: node.isOnly,
          isHide: node.isHide,
          location: getSpanLocation(generation.file, stepSpan)
        ))
    }
    if body.kind == .instance {
      return .instance(
        try generateInstance(
          generation, body.instance!, false, getSpanLocation(generation.file, bodySpan)))
    }
    return nil
  }
  var steps: [ProofStepNode] = []
  for step in proof.steps {
    let stepSpan = getUnitSpan(generation.file, step.location)
    let headSpan = getRangeSpan(generation.file, step.head)
    let bodySpan = TokenSpan(start: headSpan.start + 1, end: headSpan.end)
    let body = step.body
    if step.name != nil && (step.token.hasPrefix("<*>") || step.token.hasPrefix("<+>")) {
      generation.addError(
        .location(getTokenLocation(generation.file, stepSpan.start)),
        "<*> and <+> cannot be used for a named step."
      )
    }
    if step.name != nil { pushLabelScope(generation) }
    let definitionId: Int? = step.name == nil ? nil : generation.getId()
    if body.kind != .assertion { previousRight = nil }
    let otherStep = try generateOtherStep(body, stepSpan, bodySpan)
    if let otherStep {
      if let name = step.name {
        addSymbol(
          generation,
          .opDef(
            createOpDef(
              generation,
              name: name,
              location: getSpanLocation(generation.file, stepSpan),
              defKind: .numberedProofStep,
              labels: popLabels(generation),
              step: otherStep
            )))
      }
      steps.append(otherStep)
      continue
    }
    let isAssumeProve: Bool
    if body.kind == .assertion, let statement = body.statement, case .assumeProve = statement {
      isAssumeProve = true
    } else {
      isAssumeProve = false
    }
    if isAssumeProve { previousRight = nil }
    let isSuffices = body.kind == .assertion && body.isSuffices
    let assumeContext = createContext()
    let generateAssertion: (TheoremStatement) throws -> LevelNode = { statement in
      switch statement {
      case .assumeProve(let assumeProve):
        let node = try withContext(
          generation, assumeContext,
          {
            try generateAssumeProve(
              generation, assumeProve, 1, step.name == nil ? nil : isSuffices)
          })
        node.isSuffices = isSuffices
        return .assumeProve(node)
      case .expression(let statementExpression):
        if isSuffices {
          let expression = try generateExpression(generation, statementExpression)
          return .opAppl(
            try applyBuiltin(
              generation, "$Suffices", [expression.asExprOrOpArgNode],
              getSpanLocation(generation.file, bodySpan)))
        }
        let atStep = atSteps.get(ObjectIdentifier(step))
        let isAtStep = atStep != nil && previousRight != nil
        // SANY generates an @ step's right side before the $Nop that stands for its @.
        let atRight: ExprNode? =
          isAtStep ? try generateExpression(generation, atStep!.right) : nil
        let expression: LevelNode
        if isAtStep {
          let operatorSymbol = try resolveName(
            generation, atStep!.operatorName, getLocation(generation.file, statementExpression))
          let operands: [ExprOrOpArgNode?] = [
            .opAppl(
              try applyBuiltin(
                generation, "$Nop", [previousRight], getLocation(generation.file, atStep!.at))),
            atRight?.asExprOrOpArgNode,
          ]
          expression = .opAppl(
            try createOpAppl(
              generation, operatorSymbol, operands,
              getLocation(generation.file, statementExpression)))
        } else {
          expression = try generateExpression(generation, statementExpression).asLevelNode
        }
        if case .opAppl(let application) = expression {
          previousRight = getItem(application.operands, 1) ?? nil
        } else {
          previousRight = nil
        }
        return expression
      }
    }
    let stepBody: LevelNode
    if body.kind == .assertion {
      stepBody = try generateAssertion(body.statement!)
    } else {
      guard let application = try generateStepBody(generation, body, bodySpan) else {
        let kindName: String
        switch body.kind {
        case .useOrHide: kindName = body.useOrHide?.kind == .hide ? "Hide" : "Use"
        case .instance: kindName = "Instance"
        case .define: kindName = "Define"
        case .have: kindName = "Have"
        case .take: kindName = "Take"
        case .witness: kindName = "Witness"
        case .pick: kindName = "Pick"
        case .caseOf: kindName = "Case"
        case .assertion: kindName = "Assert"
        case .qed: kindName = "Qed"
        }
        throw TlaSyntaxError("Unexpected proof step \(kindName)")
      }
      stepBody = .opAppl(application)
    }
    let pickContext: SanyContext? = body.kind == .pick ? generation.contexts.popLast() : nil
    let definition: ThmOrAssumpDefNode?
    if let name = step.name, let definitionId {
      definition = createTheoremDefinition(
        generation,
        definitionId,
        name,
        stepBody,
        getTokenLocation(generation.file, getTokenIndex(generation.file, step.location)),
        popLabels(generation)
      )
    } else {
      definition = nil
    }
    if let definition { addSymbol(generation, .thmOrAssumpDef(definition)) }
    let isScoped = isAssumeProve && !isSuffices
    if isScoped { generation.contexts.append(assumeContext) }
    let stepProof: ProofNode? = try step.proof.map { try generateProof(generation, $0) }
    if isScoped { _ = generation.contexts.popLast() }
    endProof(generation, stepBody)
    if isAssumeProve && isSuffices {
      sufficesContexts.append(assumeContext)
      generation.contexts.append(assumeContext)
    }
    for symbol in pickContext?.symbols ?? [] { addSymbol(generation, symbol) }
    steps.append(
      .theorem(
        TheoremNode(
          fields: createLevelFields(generation.getId()),
          definition: definition,
          body: stepBody,
          proof: stepProof,
          isSuffices: isSuffices,
          location: getSpanLocation(generation.file, stepSpan)
        )))
  }
  for _ in sufficesContexts {
    for symbol in generation.contexts.popLast()?.symbols ?? [] {
      addToContext(proofContext, symbol)
    }
  }
  _ = generation.contexts.popLast()
  return .nonLeafProof(
    NonLeafProofNode(
      fields: createLevelFields(generation.getId()),
      steps: steps,
      instances: instances.items,
      proofLevel: proof.level,
      location: getUnitLocation(generation.file, proof.location)
    ))
}

func processTheorem(_ generation: ModuleGeneration, _ theorem: Theorem) throws {
  let location = getUnitLocation(generation.file, theorem.location)
  let statement = theorem.statement
  let assumeContext = createContext()
  if theorem.name != nil { pushLabelScope(generation) }
  let definitionId: Int? = theorem.name == nil ? nil : generation.getId()
  let body: LevelNode
  switch statement {
  case .assumeProve(let assumeProve):
    generation.contexts.append(assumeContext)
    body = .assumeProve(
      try generateAssumeProve(generation, assumeProve, 1, theorem.name == nil ? nil : false))
  case .expression(let expression):
    body = try generateExpression(generation, expression).asLevelNode
  }
  let definition: ThmOrAssumpDefNode?
  if theorem.name == nil || definitionId == nil {
    definition = nil
  } else {
    definition = createTheoremDefinition(
      generation, definitionId!, theorem.name!, body, location, popLabels(generation))
  }
  if let definition {
    if case .assumeProve = statement { _ = generation.contexts.popLast() }
    addSymbol(generation, .thmOrAssumpDef(definition))
    generation.currentModule.definitions.append(.thmOrAssumpDef(definition))
    if case .assumeProve = statement { generation.contexts.append(assumeContext) }
  }
  let proof: ProofNode? = try theorem.proof.map { try generateProof(generation, $0) }
  if case .assumeProve = statement { _ = generation.contexts.popLast() }
  endProof(generation, body)
  let node = TheoremNode(
    fields: createLevelFields(generation.getId()),
    definition: definition,
    body: body,
    proof: proof,
    isSuffices: false,
    location: location
  )
  generation.currentModule.topLevel.append(.theorem(node))
}

func processAssumption(_ generation: ModuleGeneration, _ assumption: Assumption) throws {
  let location = getUnitLocation(generation.file, assumption.location)
  if assumption.name != nil { pushLabelScope(generation) }
  let body = try generateExpression(generation, assumption.expression)
  let definition: ThmOrAssumpDefNode?
  if assumption.name == nil {
    definition = nil
  } else {
    definition = createTheoremDefinition(
      generation,
      generation.getId(),
      assumption.name!,
      body.asLevelNode,
      location,
      popLabels(generation),
      false
    )
  }
  if let definition {
    addSymbol(generation, .thmOrAssumpDef(definition))
    generation.currentModule.definitions.append(.thmOrAssumpDef(definition))
  }
  let node = AssumeNode(
    fields: createLevelFields(generation.getId()),
    definition: definition,
    body: body,
    location: location
  )
  generation.currentModule.topLevel.append(.assume(node))
}
