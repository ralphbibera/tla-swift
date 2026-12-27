import Foundation

private let newSymbolKinds: [SyntaxSymbolLevel: (declKind: Int, level: Int)] = [
  .constant: (NEW_CONSTANT_KIND, 0),
  .variable: (25, 1),
  .state: (26, 1),
  .action: (27, 2),
  .temporal: (28, 3),
]

private func locationRange(_ location: SyntaxSourceLocation) -> SourceRange? {
  guard let range = location.range else { return nil }
  return SourceRange(
    module: range.module,
    start: SourcePosition(line: range.start.line, column: range.start.column),
    end: SourcePosition(line: range.end.line, column: range.end.column))
}

private func rangeSource(_ range: SyntaxSourceRange) -> SourceRange {
  SourceRange(
    module: range.module,
    start: SourcePosition(line: range.start.line, column: range.start.column),
    end: SourcePosition(line: range.end.line, column: range.end.column))
}

private func getFactModules(
  _ generation: ModuleGeneration, name: String, location: SyntaxSourceLocation
) -> [FactNode] {
  if let module = resolveModule(generation, name: name)
    ?? (name == generation.currentModule.name ? generation.currentModule : nil)
  {
    return [.module(module)]
  }
  let file = generation.file!
  let point = SourcePosition(line: location.line, column: location.column)
  let index = getTokenIndex(file, point) + 1
  generation.addError(
    messageLocation(getTokenLocation(file, index)),
    "Module `\(name)' used without being extended or instantiated.")
  return []
}

private func generateFacts(
  _ generation: ModuleGeneration, _ facts: [SyntaxFact]
) -> [FactNode] {
  var result: [FactNode] = []
  for fact in facts {
    switch fact {
    case .moduleFact(let name, let location):
      result.append(contentsOf: getFactModules(generation, name: name, location: location))
    case .expression(let expression):
      let reference: SyntaxExpression
      if expression.kind == .exceptAt {
        let identifier = SyntaxExpression(kind: .identifier, location: expression.location)
        identifier.name = "@"
        reference = identifier
      } else if expression.kind == .operatorReference {
        let identifier = SyntaxExpression(kind: .identifier, location: expression.location)
        identifier.name = expression.operatorName
        reference = identifier
      } else {
        reference = expression
      }
      if let items = getSelectorItems(reference), isGeneralId(items) {
        let node = generateSelector(generation, reference, expectedArity: 0, isFact: true)
        if case .symbol(.thmOrAssumpDef) = node {
          generation.addError(
            messageLocation(getLocation(generation.file!, reference)), "Expected a fact")
          continue
        }
        result.append(factNode(node))
      } else {
        result.append(.levelNode(.expr(.expr(generateExpression(generation, expression)))))
      }
    }
  }
  return result
}

private func factNode(_ node: SemanticNode) -> FactNode {
  switch node {
  case .levelNode(let level): return .levelNode(level)
  case .symbol(.opDef(let definition)): return .opDef(definition)
  case .symbol(.module(let module)): return .module(module)
  default: return .levelNode(.expr(.expr(.opAppl(createNullNodeDummy))))
  }
}

private let createNullNodeDummy: OpApplNode = {
  let node = OpApplNode(
    id: 0, operator: .opDef(OpDefNode(
      id: 0, name: "$Nop", arity: 1, params: [], body: nil, location: BUILTIN_LOCATION)),
    operands: [], location: BUILTIN_LOCATION)
  node.nullKind = .null
  return node
}()

private func generateDefs(
  _ generation: ModuleGeneration,
  _ defs: [SyntaxFact],
  _ defErrors: [Int: [SyntaxDefEntryError]]?
) -> [FactNode] {
  var result: [FactNode] = []
  for (index, fact) in defs.enumerated() {
    if case .moduleFact(let name, let location) = fact {
      result.append(contentsOf: getFactModules(generation, name: name, location: location))
      continue
    }
    let errors = defErrors?[index] ?? []
    for error in errors {
      generation.addError(messageLocation(error.location), error.message)
    }
    if !errors.isEmpty { continue }
    guard case .expression(let expression) = fact else { continue }
    let location = getLocation(generation.file, expression)
    let reference: SyntaxExpression
    if expression.kind == .operatorReference {
      let identifier = SyntaxExpression(kind: .identifier, location: expression.location)
      identifier.name = expression.operatorName
      reference = identifier
    } else {
      reference = expression
    }
    let symbol = generateSelector(
      generation, reference, expectedArity: -1, isFact: false, isDef: true, location: location)
    let isDefinition: Bool = {
      switch symbol {
      case .symbol(.opDef): return true
      case .symbol(.thmOrAssumpDef(let definition)): return !definition.name.hasPrefix("<")
      default: return false
      }
    }()
    if !isDefinition {
      generation.addError(
        messageLocation(location), "DEF clause entry should describe a defined operator.")
      continue
    }
    result.append(factNode(symbol))
  }
  return result
}

private func checkKeywordOnly(
  _ generation: ModuleGeneration,
  isOnly: Bool,
  factCount: Int,
  defCount: Int,
  location: SanyLocation
) {
  if isOnly || factCount + defCount > 0 { return }
  generation.addError(messageLocation(location), "Empty BY, USE, or HIDE")
}

func generateUseOrHide(
  _ generation: ModuleGeneration, _ use: SyntaxUseOrHide
) -> UseOrHideNode {
  let location = getUnitLocation(generation.file, use.location)
  checkKeywordOnly(
    generation, isOnly: use.isOnly, factCount: use.facts.count, defCount: use.defs.count,
    location: location)
  let facts = generateFacts(generation, use.facts)
  let defs = generateDefs(generation, use.defs, use.defErrors)
  if facts.isEmpty && defs.isEmpty {
    generation.addError(messageLocation(location), "Empty USE or HIDE statement.")
  }
  if use.kind == .hide {
    for fact in facts {
      guard case .levelNode(.expr(.expr(.opAppl(let app)))) = fact else { continue }
      if case .thmOrAssumpDef = app.operator { continue }
      generation.addError(
        messageLocation(app.location),
        "The only expression allowed as a fact in a HIDE is \nthe name of a theorem, assumption, or step.")
    }
  }
  return UseOrHideNode(
    id: generation.getId(), facts: facts, defs: defs.map { proofDef($0) },
    isOnly: use.isOnly, isHide: use.kind == .hide, location: location)
}

private func proofDef(_ fact: FactNode) -> ProofDefNode {
  switch fact {
  case .opDef(let definition): return .opDef(definition)
  case .levelNode: break
  case .module(let module): return .module(module)
  }
  return .opDef(OpDefNode(id: 0, name: "", location: BUILTIN_LOCATION))
}

private func generateNewSymbol(
  _ generation: ModuleGeneration, _ symbol: SyntaxNewSymbol
) -> NewSymbNode {
  let file = generation.file!
  let span = getUnitSpan(file, symbol.location)
  let set = symbol.set.map { generateExpression(generation, $0) }
  let nameIndex = findNameOrKeyword(file, span.start, symbol.name)
  let kind = newSymbolKinds[symbol.level] ?? (NEW_CONSTANT_KIND, 0)
  let declaration = OpDeclNode(
    id: generation.getId(), name: Operators.canonical(symbol.name), arity: symbol.arity,
    declKind: kind.declKind,
    location: getSpanLocation(file, getOperatorSpan(file, start: nameIndex, arity: symbol.arity)),
    module: generation.currentModule)
  declaration.levelChecked = 1
  declaration.level = kind.level
  addSymbol(generation, .opDecl(declaration))
  return NewSymbNode(
    id: generation.getId(), declaration: declaration, set: set,
    location: getSpanLocation(file, span))
}

private func generateAssumeProve(
  _ generation: ModuleGeneration,
  _ assumeProve: SyntaxAssumeProve,
  depth: Int,
  goal: Bool? = nil
) -> AssumeProveNode {
  let file = generation.file!
  let span = getUnitSpan(file, assumeProve.location)
  let isBoxed = assumeProve.isBoxed == true
  let assumeLocation = getSpanLocation(
    file, TokenSpan(start: span.start, end: isBoxed ? span.start + 1 : span.start))
  if isBoxed != (assumeProve.isProveBoxed == true) {
    generation.addError(
      messageLocation(assumeLocation),
      isBoxed ? "[]ASSUME matched by PROVE instead of []PROVE"
        : "ASSUME matched by []PROVE instead of PROVE")
  }
  let id = generation.getId()
  if depth > 1 { generation.contexts.append(SanyContext()) }
  if isBoxed && generation.contexts.contains(where: { $0.isAssumeContext }) {
    generation.addError(
      messageLocation(assumeLocation),
      "[]ASSUME used within the scope of an ordinary ASSUME's assumptions")
  }
  if !isBoxed {
    getTopContext(generation.contexts).isAssumeContext = true
  }
  var scope = AssumeProveScope(
    isDeclaredBefore: [false], hasGoal: goal != nil, isSuffices: goal ?? false,
    isInProof: true)
  while generation.assumeProveState.isDeclared.count <= depth {
    generation.assumeProveState.isDeclared.append(false)
  }
  generation.assumeProveState.depth = depth
  generation.assumeProveState.isDeclared[depth] = false
  if depth == 1 {
    generation.assumeProveState.goal = goal != nil ? scope : nil
    generation.assumeProveState.goalClause = 0
  }
  var assumptions: [LevelNode] = []
  for (index, assumption) in assumeProve.assumptions.enumerated() {
    let node: LevelNode
    switch assumption {
    case .newSymbol(let newSymbol):
      node = .newSymb(generateNewSymbol(generation, newSymbol))
    case .assumeProve(let nested):
      if let label = nested.label {
        node = .expr(.expr(
          .label(
            generateLabel(
              generation, name: label.name,
              location: getUnitLocation(file, label.location),
              generateBody: {
                .assumeProve(generateAssumeProve(generation, nested, depth: depth + 1))
              }))))
      } else {
        node = .assumeProve(generateAssumeProve(generation, nested, depth: depth + 1))
      }
    case .expression(let expression):
      node = .expr(.expr(generateExpression(generation, expression)))
    }
    generation.assumeProveState.depth = depth
    let isNew: Bool = { if case .newSymbol = assumption { return true }; return false }()
    if isNew { generation.assumeProveState.isDeclared[depth] = true }
    scope.isDeclaredBefore.append(scope.isDeclaredBefore[index] || isNew)
    if depth == 1 { generation.assumeProveState.goalClause += 1 }
    assumptions.append(node)
  }
  let conclusion = generateExpression(generation, assumeProve.conclusion)
  if depth > 1 { generation.contexts.removeLast() }
  generation.assumeProveState.depth = depth - 1
  if depth == 1 { generation.assumeProveState.goal = nil }
  let node = AssumeProveNode(
    id: id, assumptions: assumptions, goal: conclusion, isSuffices: scope.isSuffices,
    isBoxed: isBoxed, location: getSpanLocation(file, span))
  generation.assumeProveScopes[ObjectIdentifier(node)] = scope
  return node
}

private func createTheoremDefinition(
  _ generation: ModuleGeneration,
  id: Int,
  name: String,
  body: LevelNode,
  location: SanyLocation,
  labels: [String: LabelNode],
  isTheorem: Bool = true
) -> ThmOrAssumpDefNode {
  let node = ThmOrAssumpDefNode(
    id: id, name: name, isTheorem: isTheorem, body: body, params: [], location: location,
    module: generation.currentModule)
  node.labels = labels
  return node
}

private func generateLeafProof(
  _ generation: ModuleGeneration, _ proof: SyntaxProof
) -> LeafProofNode {
  let file = generation.file!
  let location = getUnitLocation(file, proof.location)
  if proof.kind == .by {
    checkKeywordOnly(
      generation, isOnly: proof.isOnly, factCount: proof.facts.count,
      defCount: proof.defs.count, location: location)
  }
  let facts = proof.kind == .by ? generateFacts(generation, proof.facts) : []
  let defs = proof.kind == .by ? generateDefs(generation, proof.defs, proof.defErrors) : []
  if proof.kind == .by { _ = generation.getId() }
  if proof.kind == .by && facts.isEmpty && defs.isEmpty {
    generation.addError(messageLocation(location), "Empty BY")
  }
  return LeafProofNode(
    id: generation.getId(), facts: facts, defs: defs.map { proofDef($0) },
    isOmitted: proof.kind == .omitted, isOnly: proof.kind == .by && proof.isOnly,
    location: location)
}

private func generateStepBody(
  _ generation: ModuleGeneration,
  _ body: SyntaxStepBody,
  _ bodySpan: TokenSpan
) -> LevelNode? {
  let file = generation.file!
  let bodyLocation = getSpanLocation(file, bodySpan)
  switch body.kind {
  case .have:
    return .expr(.expr(.opAppl(applyBuiltin(
      generation, name: "$Have", operands: [.expr(generateExpression(generation, body.expression!))],
      location: bodyLocation))))
  case .caseOf:
    return .expr(.expr(.opAppl(applyBuiltin(
      generation, name: "$Pfcase",
      operands: [.expr(generateExpression(generation, body.expression!))],
      location: bodyLocation))))
  case .witness:
    return .expr(.expr(.opAppl(applyBuiltin(
      generation, name: "$Witness",
      operands: body.expressions.map { .expr(generateExpression(generation, $0)) },
      location: bodyLocation))))
  case .qed:
    return .expr(.expr(.opAppl(applyBuiltin(
      generation, name: "$Qed", operands: [], location: bodyLocation))))
  case .take, .pick:
    let isPick = body.kind == .pick
    let name = isPick ? "$Pick" : "$Take"
    if isPick { generation.contexts.append(SanyContext()) }
    func getOperands(_ params: [FormalParamNode]) -> [ExprOrOpArgNode] {
      isPick ? [.expr(generateWithParams(generation, params, body.body!))] : []
    }
    if !body.bounds.isEmpty {
      let bounds = generateBounds(generation, body.bounds, searchStart: bodySpan.start)
      let operands = getOperands(bounds.bounded.flatMap { $0 })
      return .expr(.expr(.opAppl(applyBuiltin(
        generation, name: name, operands: operands, location: bodyLocation,
        binding: OpApplBinding(
          unbounded: nil, bounded: bounds.bounded, tupleOrs: bounds.tupleOrs,
          ranges: bounds.ranges)))))
    }
    let indexes = findNameTokens(file, bodySpan.start, bodySpan.end + 1, body.names)
    let unbounded = body.names.enumerated().map { index, paramName in
      createFormalParam(
        generation, name: paramName, arity: 0,
        location: getTokenLocation(file, index < indexes.count ? indexes[index] : bodySpan.start),
        isAdded: true)
    }
    let operands = getOperands(unbounded)
    return .expr(.expr(.opAppl(applyBuiltin(
      generation, name: name, operands: operands, location: bodyLocation,
      binding: OpApplBinding(unbounded: unbounded)))))
  default:
    return nil
  }
}

private func generateOtherStep(
  _ generation: ModuleGeneration,
  _ body: SyntaxStepBody,
  _ stepSpan: TokenSpan,
  _ bodySpan: TokenSpan,
  _ instances: inout [InstanceNode]
) -> ProofStepNode? {
  let file = generation.file!
  if body.kind == .define {
    var defs: [OpDefNode] = []
    for item in body.definitions {
      switch item {
      case .instance(let instance):
        var defined: [AnyDefNode]? = []
        var inst: [InstanceNode]? = instances
        processModuleDefinition(generation, instance, &defined, &inst)
        instances = inst ?? []
      case .definition(let definition):
        var defined: [AnyDefNode]? = []
        if definition.kind == .function {
          processFunction(generation, definition, &defined)
        } else {
          processOperator(generation, definition, &defined)
        }
        if case .opDef(let node)? = defined?.first { defs.append(node) }
      }
    }
    return .defStep(
      DefStepNode(
        id: generation.getId(), defs: defs, location: getSpanLocation(file, bodySpan)))
  }
  if body.kind == .useOrHide, let use = body.useOrHide {
    let node = generateUseOrHide(generation, use)
    node.location = getSpanLocation(file, stepSpan)
    return .useOrHide(node)
  }
  if body.kind == .instance, let instance = body.instance {
    return .instance(
      generateInstance(
        generation, instance, isTopLevel: false,
        stepLocation: getSpanLocation(file, bodySpan)))
  }
  return nil
}

private struct AtStep {
  let `operator`: String
  let at: SyntaxExpression
  let right: SyntaxExpression
}

private func getAtSteps(_ steps: [SyntaxProofStep]) -> [ObjectIdentifier: AtStep] {
  var atSteps: [ObjectIdentifier: AtStep] = [:]
  var isPreviousInfix = false
  for step in steps {
    let body = step.body
    guard body.kind == .assertion, case .expression(let statement)? = body.statement else {
      isPreviousInfix = false
      continue
    }
    if body.isSuffices { continue }
    let infix: (operator: String, operands: [SyntaxExpression])?
    if statement.isParenthesized {
      infix = nil
    } else if statement.kind == .apply && statement.args.count == 2
      && statement.argumentsRange == nil
    {
      infix = (statement.operatorName ?? "", statement.args)
    } else if (statement.kind == .and || statement.kind == .or)
      && statement.isBulleted != true
    {
      infix = (
        statement.kind == .and ? "\\land" : "\\lor", statement.operands
      )
    } else {
      infix = nil
    }
    if isPreviousInfix, let infix, infix.operands.count == 2,
      let left = infix.operands.first, left.kind == .exceptAt, !left.isParenthesized
    {
      atSteps[ObjectIdentifier(step)] = AtStep(
        operator: infix.operator, at: left, right: infix.operands[1])
    }
    isPreviousInfix = infix != nil
  }
  return atSteps
}

private func generateProof(
  _ generation: ModuleGeneration, _ proof: SyntaxProof
) -> ProofNode {
  if proof.kind != .steps { return .leafProof(generateLeafProof(generation, proof)) }
  let file = generation.file!
  let proofContext = SanyContext()
  generation.contexts.append(proofContext)
  var sufficesContexts: [SanyContext] = []
  var instances: [InstanceNode] = []
  let atSteps = getAtSteps(proof.steps)
  var previousRight: ExprOrOpArgNode? = nil
  var steps: [ProofStepNode] = []
  for step in proof.steps {
    let stepSpan = getUnitSpan(file, step.location)
    let headSpan = getRangeSpan(file, rangeSource(step.head))
    let bodySpan = TokenSpan(start: headSpan.start + 1, end: headSpan.end)
    if let name = step.name, step.token.hasPrefix("<*") || step.token.hasPrefix("<+") {
      generation.addError(
        messageLocation(getTokenLocation(file, stepSpan.start)),
        "<*> and <+> cannot be used for a named step.")
    }
    if step.name != nil { pushLabelScope(generation) }
    let definitionId = step.name == nil ? nil : generation.getId()
    if step.body.kind != .assertion { previousRight = nil }
    if let other = generateOtherStep(generation, step.body, stepSpan, bodySpan, &instances) {
      if let name = step.name {
        let definition = createOpDef(
          generation, name: name, location: getSpanLocation(file, stepSpan)) { node in
            node.defKind = .numberedProofStep
            node.labels = popLabels(generation)
            node.step = other
          }
        addSymbol(generation, .opDef(definition))
      }
      steps.append(other)
      continue
    }
    let body = step.body
    let isAssumeProve: Bool = {
      if case .assumeProve = body.statement ?? .expression(
        SyntaxExpression(kind: .number, location: step.location)) { return true }
      return false
    }()
    let isSuffices = body.isSuffices
    let assumeContext = SanyContext()
    let stepBody: LevelNode
    if body.kind == .assertion, let statement = body.statement {
      switch statement {
      case .assumeProve(let assume):
        previousRight = nil
        if step.name != nil { pushLabelScope(generation) }
        let node = withContext(generation, assumeContext) {
          generateAssumeProve(generation, assume, depth: 1, goal: step.name == nil ? nil : isSuffices)
        }
        node.isSuffices = isSuffices
        if step.name != nil { _ = popLabels(generation) }
        stepBody = .assumeProve(node)
      case .expression(let expression):
        if isSuffices {
          stepBody = .expr(.expr(.opAppl(applyBuiltin(
            generation, name: "$Suffices",
            operands: [.expr(generateExpression(generation, expression))],
            location: getSpanLocation(file, bodySpan)))))
        } else {
          let atStep = atSteps[ObjectIdentifier(step)]
          let isAtStep = atStep != nil && previousRight != nil
          let generated: ExprNode
          if let atStep, isAtStep, let right = previousRight {
            let atRight = generateExpression(generation, atStep.right)
            do {
              let resolved = try resolveName(
                generation, name: atStep.operator,
                location: getLocation(file, expression))
              let nop = applyBuiltin(
                generation, name: "$Nop", operands: [right],
                location: getLocation(file, atStep.at))
              generated = .opAppl(
                createOpAppl(
                  generation, operator: resolved, operands: [.expr(.opAppl(nop)), .expr(atRight)],
                  location: getLocation(file, expression)))
            } catch {
              generation.addError(
                messageLocation(getLocation(file, expression)), "\(error)")
              generated = .opAppl(createNullNode(generation))
            }
          } else {
            generated = generateExpression(generation, expression)
          }
          if case .opAppl(let application) = generated, application.operands.count > 1 {
            previousRight = application.operands[1]
          } else {
            previousRight = nil
          }
          stepBody = .expr(.expr(generated))
        }
      }
    } else {
      stepBody = generateStepBody(generation, body, bodySpan)!
    }
    let pickContext = body.kind == .pick ? generation.contexts.popLast() : nil
    let definition: ThmOrAssumpDefNode? = {
      guard let name = step.name, let id = definitionId else { return nil }
      return createTheoremDefinition(
        generation, id: id, name: name, body: stepBody,
        location: getTokenLocation(file, stepSpan.start), labels: popLabels(generation))
    }()
    if let definition { addSymbol(generation, .thmOrAssumpDef(definition)) }
    let isScoped = isAssumeProve && !isSuffices
    if isScoped { generation.contexts.append(assumeContext) }
    let stepProof = step.proof.map { generateProof(generation, $0) }
    if isScoped { generation.contexts.removeLast() }
    endProof(generation, statement: stepBody)
    if isAssumeProve && isSuffices {
      sufficesContexts.append(assumeContext)
      generation.contexts.append(assumeContext)
    }
    for symbol in pickContext?.symbols ?? [] { addSymbol(generation, symbol) }
    steps.append(
      .theorem(
        TheoremNode(
          id: generation.getId(), definition: definition, body: stepBody, proof: stepProof,
          isSuffices: isSuffices, location: getSpanLocation(file, stepSpan))))
  }
  for _ in sufficesContexts {
    for symbol in generation.contexts.removeLast().symbols {
      addToContext(proofContext, symbol)
    }
  }
  generation.contexts.removeLast()
  return .nonLeafProof(
    NonLeafProofNode(
      id: generation.getId(), steps: steps, instances: instances, proofLevel: proof.level,
      location: getUnitLocation(file, proof.location)))
}

func processTheorem(_ generation: ModuleGeneration, _ theorem: SyntaxTheorem) {
  let file = generation.file!
  let location = getUnitLocation(file, theorem.location)
  let assumeContext = SanyContext()
  if theorem.name != nil { pushLabelScope(generation) }
  let definitionId = theorem.name == nil ? nil : generation.getId()
  let isAssumeProve: Bool
  if case .assumeProve = theorem.statement { isAssumeProve = true } else { isAssumeProve = false }
  if isAssumeProve { generation.contexts.append(assumeContext) }
  let body: LevelNode
  switch theorem.statement {
  case .assumeProve(let assume):
    body = .assumeProve(
      generateAssumeProve(
        generation, assume, depth: 1,
        goal: theorem.name == nil ? nil : false))
  case .expression(let expression):
    body = .expr(.expr(generateExpression(generation, expression)))
  }
  let definition: ThmOrAssumpDefNode? = {
    guard let name = theorem.name, let id = definitionId else { return nil }
    return createTheoremDefinition(
      generation, id: id, name: name, body: body, location: location,
      labels: popLabels(generation))
  }()
  if let definition {
    if isAssumeProve { generation.contexts.removeLast() }
    addSymbol(generation, .thmOrAssumpDef(definition))
    generation.currentModule.definitions.append(.symbol(.thmOrAssumpDef(definition)))
    if isAssumeProve { generation.contexts.append(assumeContext) }
  }
  let proof = theorem.proof.map { generateProof(generation, $0) }
  if isAssumeProve { generation.contexts.removeLast() }
  endProof(generation, statement: body)
  generation.currentModule.topLevel.append(
    .theorem(
      TheoremNode(
        id: generation.getId(), definition: definition, body: body, proof: proof,
        isSuffices: false, location: location)))
}

func processAssumption(_ generation: ModuleGeneration, _ assumption: SyntaxAssumption) {
  let file = generation.file!
  let location = getUnitLocation(file, assumption.location)
  if assumption.name != nil { pushLabelScope(generation) }
  let expression = generateExpression(generation, assumption.expression)
  let body: LevelNode = .expr(.expr(expression))
  let definition: ThmOrAssumpDefNode? = {
    guard let name = assumption.name else { return nil }
    return createTheoremDefinition(
      generation, id: generation.getId(), name: name, body: body, location: location,
      labels: popLabels(generation), isTheorem: false)
  }()
  if let definition {
    addSymbol(generation, .thmOrAssumpDef(definition))
    generation.currentModule.definitions.append(.symbol(.thmOrAssumpDef(definition)))
  }
  generation.currentModule.topLevel.append(
    .assume(
      AssumeNode(
        id: generation.getId(), definition: definition, body: expression, location: location)))
}
