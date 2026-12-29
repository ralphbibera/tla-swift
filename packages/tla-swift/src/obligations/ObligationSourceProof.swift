/// tla-ts src/obligations/source.ts
extension ModuleConverter {
  private func convertNewSymbol(_ symbol: NewSymbol) throws -> Hyp {
    let location = getLocus(symbol.location)
    if symbol.level == .variable { return Hyp(.flex(name: symbol.name), location) }
    let fresh = FreshHyp(
      name: symbol.name, shape: symbol.arity,
      level: try required(ProofLevel(rawValue: symbol.level.rawValue)),
      domain: try symbol.set.map { try convertExpression($0, false) }, domainVisibility: .visible
    )
    return Hyp(.fresh(fresh), location)
  }

  private func convertSequent(_ statement: TheoremStatement) throws -> Sequent {
    switch statement {
    case .expression(let expression):
      return Sequent(context: [], active: try convertExpression(expression, false))
    case .assumeProve(let statement):
      let context = try statement.assumptions.map { assumption in
        let expression: Expr
        switch assumption {
        case .newSymbol(let symbol):
          return try convertNewSymbol(symbol)
        case .assumeProve(let nested):
          expression = try getLabeled(
            Expr(
              .sequent(convertSequent(.assumeProve(nested))),
              ExprProps(location: getLocus(nested.location))),
            nested.label
          )
        case .expression(let inner):
          expression = try convertFactLabel(inner)
        }
        return getFact(expression, .visible, .now, expression.location)
      }
      return Sequent(context: context, active: try convertExpression(statement.conclusion, false))
    }
  }

  private func getLabeled(_ expression: Expr, _ label: AssumeProveLabel?) -> Expr {
    guard let label else { return expression }
    return Expr(
      .parens(expression, form: .xlabel(label: label.name, indices: [])),
      ExprProps(location: getLocus(label.location))
    )
  }

  private func convertFactLabel(_ expression: Expression) throws -> Expr {
    if expression.kind != .label || !expression.params.isEmpty {
      return try convertExpression(expression, false)
    }
    let body = try convertExpression(required(expression.body), false)
    return getLabeled(
      body, AssumeProveLabel(name: try required(expression.name), location: expression.location))
  }

  private func convertFact(_ fact: Fact) throws -> Expr {
    guard case .expression(let fact) = fact else {
      throw TlaUnsupportedError("MODULE facts in proof obligations are not supported")
    }
    let expression = try convertExpression(fact, false)
    if case .bang(let inner, let selectors) = expression.core, selectors.isEmpty { return inner }
    return expression
  }

  private func convertDef(_ fact: Fact) throws -> UseDef {
    let location = getLocus(getFactLocation(fact))
    switch fact {
    case .moduleFact(let name, _):
      return UseDef(core: .dvar(name: name), location: location)
    case .expression(let expression):
      if expression.kind == .identifier {
        let name = obligationSourceGetCanonicalName(try required(expression.name))
        return UseDef(core: .dvar(name: name), location: location)
      }
      if expression.kind == .operatorReference {
        let name = obligationSourceGetCanonicalName(try required(expression.operatorName))
        return UseDef(core: .dvar(name: name), location: location)
      }
      throw TlaUnsupportedError("This DEF clause in proof obligations is not supported")
    }
  }

  private func convertUsable(_ use: (facts: [Fact], defs: [Fact])) throws -> Usable {
    Usable(facts: try use.facts.map(convertFact), defs: try use.defs.map(convertDef))
  }

  private func getStepNumber(_ token: (level: String, label: String)?, _ level: Int) -> StepNumber {
    if let token, !token.label.isEmpty {
      return .named(level: level, label: token.label, isAnonymous: false)
    }
    return .unnamed(level: level, id: getUnique(counter))
  }

  private func convertProof(_ proof: Proof?, _ level: Int, _ enclosing: Locus?) throws
    -> ObligationProof
  {
    guard let proof else {
      return ObligationProof(.omitted(.implicit), ProofProps(location: enclosing))
    }
    switch proof.kind {
    case .obvious:
      return ObligationProof(
        .obvious,
        ProofProps(
          location: getRangeLocus(try required(proof.keyword)), method: pragmas.methods.get(proof),
          isSuppressed: pragmas.suppressions.has(proof)
        )
      )
    case .omitted:
      return ObligationProof(
        .omitted(.explicit), ProofProps(location: getRangeLocus(try required(proof.keyword)))
      )
    case .by:
      return ObligationProof(
        .by(try convertUsable((proof.facts, proof.defs)), isOnly: proof.isOnly),
        ProofProps(
          location: getRangeLocus(try required(proof.keyword)), step: .unnamed(level: level, id: 0),
          method: pragmas.methods.get(proof), isSuppressed: pragmas.suppressions.has(proof)
        )
      )
    case .steps:
      let tokens = proof.steps.map { stepPattern($0.token) }
      let stepLevel: Int
      if let first = tokens.first ?? nil, first.level != "*", first.level != "+" {
        stepLevel = try required(Int(first.level))
      } else {
        stepLevel = level
      }
      let steps = try proof.steps.dropLast().enumerated().map { index, step in
        try convertStep(step, getStepNumber(tokens[index], stepLevel), stepLevel)
      }
      let last = try required(proof.steps.last)
      let number = getStepNumber(tokens.last ?? nil, stepLevel)
      let head = getRangeLocus(last.head)
      let qedProof = try convertProof(last.proof, stepLevel &+ 1, head)
      let qed = QedStep(
        qedProof, ProofProps(location: mergeLoci(head, qedProof.props.location), step: number))
      let location = steps.reduce(qed.props.location) { mergeLoci($0, $1.props.location) }
      return ObligationProof(
        .steps(steps, qed: qed), ProofProps(location: location, step: qed.props.step))
    }
  }

  private func getUseLocus(_ use: UseOrHide) -> Locus? {
    mergeLoci(getRangeLocus(use.keyword), use.defs.last.map { getLocus(getFactLocation($0)) })
  }

  private func convertStep(_ step: ProofStep, _ number: StepNumber, _ level: Int) throws
    -> ObligationStep
  {
    let head = getRangeLocus(step.head)
    let body = step.body
    func withProof(_ make: (ObligationProof) -> ObligationStepCore) throws -> ObligationStep {
      let proof = try convertProof(step.proof, level &+ 1, head)
      return ObligationStep(
        make(proof), ProofProps(location: mergeLoci(head, proof.props.location), step: number))
    }
    func withStepMethod(_ converted: ObligationStepCore) -> ObligationStep {
      ObligationStep(
        converted,
        ProofProps(
          location: head, step: number, method: pragmas.methods.get(body),
          isSuppressed: pragmas.suppressions.has(body)
        )
      )
    }
    switch body.kind {
    case .useOrHide:
      let use = try required(body.useOrHide)
      let location = mergeLoci(
        getRangeLocus(withRangeEnd(step.head, step.head.start)), getUseLocus(use))
      let usable = try convertUsable((use.facts, use.defs))
      if use.kind == .use {
        return ObligationStep(
          .use(usable, isOnly: use.isOnly),
          ProofProps(
            location: location, step: number, method: pragmas.methods.get(use),
            isSuppressed: pragmas.suppressions.has(use)
          )
        )
      }
      return ObligationStep(.hide(usable), ProofProps(location: location, step: number))
    case .instance:
      throw TlaProofError("Unexpected keyword INSTANCE")
    case .define:
      let definitions = try body.definitions.map { try convertDefinition($0) }
      return ObligationStep(.define(definitions), ProofProps(location: head, step: number))
    case .have:
      return withStepMethod(.have(try convertExpression(required(body.expression), false)))
    case .take:
      return withStepMethod(.take(try convertStepBounds(body)))
    case .witness:
      return withStepMethod(.witness(try body.expressions.map { try convertExpression($0, false) }))
    case .pick:
      let bounds = try convertStepBounds(body)
      let expression = try convertExpression(required(body.body), false)
      return try withProof { .pick(bounds, expression, proof: $0) }
    case .caseOf:
      let expression = try convertExpression(required(body.expression), false)
      return try withProof { .pcase(expression, proof: $0) }
    case .assertion:
      let sequent = try convertSequent(required(body.statement))
      return try withProof {
        body.isSuffices ? .suffices(sequent, proof: $0) : .assert(sequent, proof: $0)
      }
    case .qed:
      throw TlaUnsupportedError("QED in the middle of a proof")
    }
  }

  func convertModule(_ module: Module) throws -> Mule {
    let extendeeLocations = module.extendsRanges.map(getRangeLocus)
    let location = getLocus(module.location)
    return Mule(
      name: module.name, extendees: module.extends, extendeeLocations: extendeeLocations,
      body: try module.units.map(convertUnit), isImportant: false, location: location
    )
  }

  private func convertUnit(_ unit: ModuleUnit) throws -> ObligationModuleUnit {
    switch unit.kind {
    case .constants, .recursive:
      let declarations = unit.declarations.map {
        ObligationModuleDeclaration(
          name: obligationSourceGetCanonicalName($0.name), shape: $0.arity)
      }
      let location =
        unit.kind == .constants ? try required(unit.declarations.first).location : unit.location
      return ObligationModuleUnit(
        core: unit.kind == .constants
          ? .constants(declarations: declarations) : .recursives(declarations: declarations),
        location: getLocus(location)
      )
    case .variables:
      let names = unit.declarations.map(\.name)
      return ObligationModuleUnit(
        core: .variables(names: names),
        location: getLocus(try required(unit.declarations.first).location))
    case .definition:
      let definition = try required(unit.definition)
      return ObligationModuleUnit(
        core: .definition(
          definition: try convertDefinition(.definition(definition)),
          whereDefined: .user, visibility: .hidden, isLocal: definition.isLocal
        ),
        location: getLocus(definition.location)
      )
    case .instance:
      let instance = try required(unit.instance)
      let location = getLocus(instance.location)
      if instance.name == nil {
        return ObligationModuleUnit(
          core: .anoninst(instance: try convertInstance(instance), isLocal: instance.isLocal),
          location: location)
      }
      return ObligationModuleUnit(
        core: .definition(
          definition: try convertDefinition(.instance(instance)),
          whereDefined: .user, visibility: .hidden, isLocal: instance.isLocal
        ),
        location: getRangeLocus(instance.instanceRange)
      )
    case .assumption:
      let assumption = try required(unit.assumption)
      let expression = try withExpressionMethod(
        convertExpression(assumption.expression, false), assumption.expression)
      return ObligationModuleUnit(
        core: .axiom(name: assumption.name, expression: expression),
        location: getLocus(assumption.location))
    case .theorem:
      let theorem = try required(unit.theorem)
      let location = getLocus(theorem.location)
      let sequent = try convertSequent(theorem.statement)
      let owner: AnyObject
      switch theorem.statement {
      case .expression(let expression): owner = expression
      case .assumeProve(let statement): owner = statement
      }
      let active = withExpressionMethod(sequent.active, owner)
      var enclosing = location
      enclosing.startLine = location.endLine
      enclosing.startColumn = location.endColumn
      let proof = try convertProof(theorem.proof, 0, enclosing)
      return ObligationModuleUnit(
        core: .theorem(
          name: theorem.name, sequent: Sequent(context: sequent.context, active: active),
          axiomCount: 0, proof: proof),
        location: location
      )
    case .use:
      let use = try required(unit.use)
      // A module unit's locus takes in the suppress pragma that tlapm reads as its first tokens.
      let pragma = pragmas.suppressions.get(use)
      let usable = try convertUsable((use.facts, use.defs))
      let start = pragma.map { getPointLocus(Point(line: $0.line, column: $0.column), 0) }
      return ObligationModuleUnit(
        core: .mutate(mode: use.kind == .use ? .use : .hide, usable: usable),
        location: mergeLoci(start, getUseLocus(use)))
    case .module:
      var module = try convertModule(required(unit.module))
      module.isImportant = true
      return ObligationModuleUnit(core: .submod(module: module))
    }
  }
}

private func getFactLocation(_ fact: Fact) -> SourceLocation {
  switch fact {
  case .expression(let expression): return expression.location
  case .moduleFact(_, let location): return location
  }
}
