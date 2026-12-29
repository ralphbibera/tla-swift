/// tla-ts src/sany/levels.ts, lines 1005-1398

func checkInstance(_ node: InstanceNode, _ iteration: Int, _ check: SanyLevelCheck) -> Bool {
  if node.fields.levelChecked >= iteration { return node.fields.levelCorrect }
  node.fields.levelChecked = iteration
  node.fields.levelParams = OrderedSet()
  node.fields.levelCorrect = true
  let module = node.module
  if !checkSanyModuleLevels(module, check) { node.fields.levelCorrect = false }
  for subst in node.substs {
    if !checkSanyLevel(subst.expr.asSemanticNode, iteration, check) {
      node.fields.levelCorrect = false
    }
  }
  let isConstant = isConstantModule(module, check)
  for subst in node.substs {
    if !isConstant && subst.expr.fields.level > subst.op.fields.level {
      if checkSanyLevel(subst.expr.asSemanticNode, iteration, check) {
        addSanyLevelError(
          check,
          node.location,
          "Level error in instantiating module '\(module.name)':\nThe level of the expression or operator substituted for '\(subst.op.name)' \nmust be at most \(subst.op.fields.level)."
        )
      }
      node.fields.levelCorrect = false
    }
    if case .opArg(let argument) = subst.expr {
      var isLeibnizOp: Bool?
      switch argument.op {
      case .opDef(let definition)
      where definition.defKind == .userDefined || definition.defKind == .builtIn:
        isLeibnizOp = definition.isLeibniz
      // Deviation from SANY: tla-swift checks that a substituted theorem is Leibniz, which InstanceNode checks only for an OpDefNode, so SANY accepts Op <- I!T for THEOREM T == w' = 0 and w <- a.
      case .thmOrAssumpDef(let definition):
        isLeibnizOp = definition.isLeibniz
      default:
        break
      }
      if isLeibnizOp == false {
        addSanyLevelError(
          check,
          node.location,
          "Error in instantiating module '\(module.name)':\n A non-Leibniz operator substituted for '\(subst.op.name)'."
        )
      }
    }
  }
  for subst in node.substs {
    let bound = module.levelConstraints.get(.opDecl(subst.op))
    if let bound = bound, subst.expr.fields.level > bound {
      if checkSanyLevel(subst.expr.asSemanticNode, iteration, check) {
        addSanyLevelError(
          check,
          node.location,
          "Level error in instantiating module '\(module.name)':\nThe level of the expression or operator substituted for '\(subst.op.name)' \nmust be at most \(bound)."
        )
      }
      node.fields.levelCorrect = false
    }
    if subst.op.arity <= 0 { continue }
    guard case .opArg(let argument) = subst.expr else { continue }
    guard case .opDef(let definition) = argument.op else { continue }
    let isDefinitionCorrect = checkSanyLevel(.opDef(definition), iteration, check)
    for position in 0..<subst.op.arity {
      let minimum = module.argLevelConstraints.get(
        getArgLevelConstraintKey(.opDecl(subst.op), position)
      )?.level
      guard let minimum = minimum else { continue }
      if getMaxLevel(.opDef(definition), position) >= minimum { continue }
      if isDefinitionCorrect {
        addSanyLevelError(
          check,
          node.location,
          "Level error in instantiating module '\(module.name)':\nThe level of the argument \(position + 1) of the operator \(definition.name) \nmust be at least \(minimum)."
        )
      }
      node.fields.levelCorrect = false
    }
  }
  for argLevelParam in module.argLevelParams.entries.map({ $0.value }) {
    for opSubst in node.substs {
      for paramSubst in node.substs {
        if argLevelParam.op != .opDecl(opSubst.op) || argLevelParam.param != .opDecl(paramSubst.op)
        {
          continue
        }
        guard case .opArg(let opArgument) = opSubst.expr else { continue }
        let operatorNode = opArgument.op
        let isOperatorCorrect = checkSanyLevel(operatorNode.asSemanticNode, iteration, check)
        guard case .opDef(let operatorDefinition) = operatorNode else { continue }
        let maximum = getMaxLevel(.opDef(operatorDefinition), argLevelParam.index)
        if paramSubst.expr.fields.level <= maximum { continue }
        if isOperatorCorrect
          && checkSanyLevel(paramSubst.expr.asSemanticNode, iteration, check)
        {
          addSanyLevelError(
            check,
            node.location,
            "Level error when instantiating module '\(module.name)':\nThe level of the argument \(argLevelParam.index) of the operator \(opSubst.op.name)' \nmust be at most \(maximum)."
          )
        }
        node.fields.levelCorrect = false
      }
    }
  }
  let isOutside: (SymbolNode) -> Bool = { symbol in
    !node.params.contains(where: { param in SymbolNode.formalParam(param) == symbol })
  }
  putLevelConstraints(
    node.fields.levelConstraints,
    getSubstitutedLevelConstraints(
      ConstraintSource(
        levelConstraints: module.levelConstraints, argLevelConstraints: module.argLevelConstraints,
        argLevelParams: module.argLevelParams),
      node.substs, isConstant, iteration, check),
    isOutside
  )
  for subst in node.substs {
    putLevelConstraints(
      node.fields.levelConstraints, subst.expr.fields.levelConstraints, isOutside)
  }
  putArgLevelConstraints(
    node.fields.argLevelConstraints,
    getSubstitutedArgLevelConstraints(
      ConstraintSource(
        levelConstraints: module.levelConstraints, argLevelConstraints: module.argLevelConstraints,
        argLevelParams: module.argLevelParams),
      node.substs, iteration, check),
    { constraint in isOutside(constraint.param) }
  )
  for subst in node.substs {
    putArgLevelConstraints(
      node.fields.argLevelConstraints, subst.expr.fields.argLevelConstraints,
      { constraint in isOutside(constraint.param) }
    )
  }
  addArgLevelParams(
    node.fields.argLevelParams,
    getSubstitutedArgLevelParams(module.argLevelParams, node.substs),
    { argLevelParam in
      !isOccurring(argLevelParam, node.params.map { SymbolNode.formalParam($0) })
    }
  )
  for subst in node.substs {
    addArgLevelParams(
      node.fields.argLevelParams,
      subst.expr.fields.argLevelParams,
      { argLevelParam in
        !isOccurring(argLevelParam, node.params.map { SymbolNode.formalParam($0) })
      }
    )
  }
  return node.fields.levelCorrect
}

func checkSanyLevel(_ node: SemanticNode, _ iteration: Int, _ check: SanyLevelCheck) -> Bool {
  if case .module(let module) = node { return checkSanyModuleLevels(module, check) }
  switch node {
  case .module(let module):
    return checkSanyModuleLevels(module, check)
  case .opAppl(let application):
    return checkApplication(application, iteration, check)
  case .opDef(let definition):
    return checkDefinition(definition, iteration, check)
  case .thmOrAssumpDef(let definition):
    return checkTheoremDefinition(definition, iteration, check)
  case .formalParam(let param):
    if param.fields.levelChecked != 0 { return true }
    param.fields.levelChecked = iteration
    param.fields.levelParams.add(.formalParam(param))
    param.fields.allParams.add(.formalParam(param))
    return true
  case .opDecl:
    return true
  case .numeral(let numeral):
    if numeral.fields.levelChecked < iteration { numeral.fields.levelChecked = iteration }
    return true
  case .string(let string):
    if string.fields.levelChecked < iteration { string.fields.levelChecked = iteration }
    return true
  case .decimal(let decimal):
    if decimal.fields.levelChecked < iteration { decimal.fields.levelChecked = iteration }
    return true
  case .opArg(let opArg):
    if opArg.fields.levelChecked >= iteration { return opArg.fields.levelCorrect }
    opArg.fields.levelChecked = iteration
    let operatorNode = opArg.op
    opArg.fields.levelCorrect = checkSanyLevel(operatorNode.asSemanticNode, iteration, check)
    if case .module = operatorNode { return opArg.fields.levelCorrect }
    guard let operatorFields = operatorNode.fields else { return opArg.fields.levelCorrect }
    opArg.fields.level = operatorFields.level
    shareLevels(opArg.fields, operatorFields)
    return opArg.fields.levelCorrect
  case .letIn(let letIn):
    if letIn.fields.levelChecked >= iteration { return letIn.fields.levelCorrect }
    letIn.fields.levelChecked = iteration
    letIn.fields.levelCorrect = true
    let definitions = letIn.opDefs.filter { definition in
      switch definition {
      case .opDef(let opDef): return opDef.defKind != .moduleInstance
      case .thmOrAssumpDef: return true
      }
    }
    for definition in definitions {
      if !checkSanyLevel(definition.asSemanticNode, iteration, check) {
        letIn.fields.levelCorrect = false
      }
    }
    if !checkSanyLevel(letIn.body.asSemanticNode, iteration, check) {
      letIn.fields.levelCorrect = false
    }
    for instance in letIn.instances {
      if !checkSanyLevel(.instance(instance), iteration, check) {
        letIn.fields.levelCorrect = false
      }
    }
    letIn.fields.level = letIn.body.fields.level
    letIn.fields.levelParams = OrderedSet(letIn.body.fields.levelParams)
    letIn.fields.allParams = OrderedSet(letIn.body.fields.allParams)
    letIn.fields.appliedParams = letIn.body.fields.appliedParams
    // Deviation from SANY: tla-swift keeps a LET body's nonLeibnizParams, which LetInNode#levelCheck drops, so SANY accepts F(a) == LET L == 1 IN ENABLED (x' = a) for an operator constant.
    letIn.fields.nonLeibnizParams = OrderedSet(letIn.body.fields.nonLeibnizParams)
    addRequiredLeibnizArgs(
      letIn.fields, letIn.body.fields.requiredLeibnizArgs.entries.map({ $0.value }))
    for definition in definitions {
      let params: [SymbolNode]
      switch definition {
      case .opDef(let opDef): params = (opDef.params ?? []).map { SymbolNode.formalParam($0) }
      case .thmOrAssumpDef(let def): params = def.params.map { SymbolNode.formalParam($0) }
      }
      addRequiredLeibnizArgs(
        letIn.fields,
        definition.fields.requiredLeibnizArgs.entries.map({ $0.value }).filter { required in
          !params.contains(required.param)
        }
      )
    }
    putLevelConstraints(letIn.fields.levelConstraints, letIn.body.fields.levelConstraints)
    for definition in definitions {
      putLevelConstraints(letIn.fields.levelConstraints, definition.fields.levelConstraints)
    }
    putArgLevelConstraints(letIn.fields.argLevelConstraints, letIn.body.fields.argLevelConstraints)
    for definition in definitions {
      putArgLevelConstraints(
        letIn.fields.argLevelConstraints, definition.fields.argLevelConstraints)
    }
    addArgLevelParams(letIn.fields.argLevelParams, letIn.body.fields.argLevelParams)
    for definition in definitions {
      let params: [SymbolNode]
      if case .opDef(let opDef) = definition {
        params = (opDef.params ?? []).map { SymbolNode.formalParam($0) }
      } else {
        params = []
      }
      addArgLevelParams(
        letIn.fields.argLevelParams,
        definition.fields.argLevelParams,
        { argLevelParam in !isOccurring(argLevelParam, params) }
      )
    }
    for instance in letIn.instances {
      addArgLevelParams(letIn.fields.argLevelParams, instance.fields.argLevelParams)
    }
    return letIn.fields.levelCorrect
  case .label(let label):
    if label.fields.levelChecked >= iteration { return true }
    label.fields.levelChecked = iteration
    for param in label.params { _ = checkSanyLevel(.formalParam(param), iteration, check) }
    let isCorrect = checkSanyLevel(label.body.asSemanticNode, iteration, check)
    label.fields.level = label.body.fields.level
    shareLevels(label.fields, label.body.fields)
    // Deviation from SANY: tla-swift keeps a labeled body's nonLeibnizParams, which LabelNode drops, so SANY accepts F(a) == lab :: ENABLED (x' = a) for an operator constant.
    label.fields.nonLeibnizParams = label.body.fields.nonLeibnizParams
    return isCorrect
  case .at(let at):
    if at.fields.levelChecked >= iteration { return true }
    at.fields.levelChecked = iteration
    let args = at.except.operands
    guard let first = getItem(args, 0) ?? nil else { return true }
    _ = checkSanyLevel(first.asSemanticNode, iteration, check)
    at.fields.level = first.fields.level
    var parts: [ExprOrOpArgNode] = [first]
    for index in 1..<args.count {
      guard let argument = getItem(args, index) ?? nil else { continue }
      _ = checkSanyLevel(argument.asSemanticNode, iteration, check)
      if argument.object === at.component { break }
      at.fields.level = max(at.fields.level, argument.fields.level)
      parts.append(argument)
    }
    for part in parts { mergeLevels(at.fields, part.fields) }
    return true
  case .substIn(let substIn), .apSubstIn(let substIn):
    if substIn.fields.levelChecked >= iteration { return substIn.fields.levelCorrect }
    substIn.fields.levelChecked = iteration
    substIn.fields.levelCorrect = true
    let body = substIn.body
    if !checkSanyLevel(body.asSemanticNode, iteration, check) {
      substIn.fields.levelCorrect = false
    }
    for subst in substIn.substs {
      if !checkSanyLevel(subst.expr.asSemanticNode, iteration, check) {
        substIn.fields.levelCorrect = false
      }
    }
    var level = body.fields.level
    for subst in substIn.substs {
      if body.fields.levelParams.has(.opDecl(subst.op)) {
        level = max(level, subst.expr.fields.level)
      }
    }
    substIn.fields.level = level
    for param in body.fields.levelParams {
      for item in getSubstitutedParams(param, substIn.substs, false) {
        substIn.fields.levelParams.add(item)
      }
    }
    substIn.fields.appliedParams = getSubstitutedAppliedParams(substIn)
    if substIn.kind == .apSubstIn {
      for param in body.fields.allParams {
        for item in getSubstitutedParams(param, substIn.substs, true) {
          substIn.fields.allParams.add(item)
        }
      }
      // Deviation from SANY: tla-swift substitutes an instanced theorem's nonLeibnizParams as SubstInNode does, which APSubstInNode omits, so SANY accepts F(a) == I(a)!T for THEOREM T == w' = 0 and w <- a.
      substIn.fields.nonLeibnizParams = OrderedSet(body.fields.nonLeibnizParams)
      for subst in substIn.substs {
        if body.fields.allParams.has(.opDecl(subst.op)) {
          addSubstitutedNonLeibnizParams(substIn.fields, body.fields, subst)
        }
      }
    } else {
      substIn.fields.allParams = OrderedSet(body.fields.allParams)
      substIn.fields.nonLeibnizParams = OrderedSet(body.fields.nonLeibnizParams)
      for subst in substIn.substs {
        if !substIn.fields.allParams.has(.opDecl(subst.op)) { continue }
        substIn.fields.allParams.delete(.opDecl(subst.op))
        for item in subst.expr.fields.allParams { substIn.fields.allParams.add(item) }
        addSubstitutedNonLeibnizParams(substIn.fields, body.fields, subst)
      }
    }
    addRequiredLeibnizArgs(
      substIn.fields,
      body.fields.requiredLeibnizArgs.entries.map({ $0.value }).filter { required in
        getSubstitute(required.param, substIn.substs) == nil
      }
    )
    for subst in substIn.substs {
      addRequiredLeibnizArgs(
        substIn.fields, subst.expr.fields.requiredLeibnizArgs.entries.map({ $0.value }))
      addRequiredLeibnizArgs(
        substIn.fields, getSubstitutedLeibnizArgs(substIn.instantiatedModule, subst))
    }
    let isConstant = isConstantModule(substIn.instantiatedModule, check)
    substIn.fields.levelConstraints = getSubstitutedLevelConstraints(
      ConstraintSource(
        levelConstraints: body.fields.levelConstraints,
        argLevelConstraints: body.fields.argLevelConstraints,
        argLevelParams: body.fields.argLevelParams),
      substIn.substs,
      isConstant,
      iteration,
      check
    )
    substIn.fields.argLevelConstraints = getSubstitutedArgLevelConstraints(
      ConstraintSource(
        levelConstraints: body.fields.levelConstraints,
        argLevelConstraints: body.fields.argLevelConstraints,
        argLevelParams: body.fields.argLevelParams),
      substIn.substs,
      iteration,
      check
    )
    substIn.fields.argLevelParams = getSubstitutedArgLevelParams(
      body.fields.argLevelParams, substIn.substs)
    return substIn.fields.levelCorrect
  case .instance(let instance):
    return checkInstance(instance, iteration, check)
  case .assume(let assume):
    if assume.fields.levelChecked >= iteration { return true }
    assume.fields.levelChecked = iteration
    let isBodyCorrect = checkSanyLevel(assume.body.asSemanticNode, iteration, check)
    let isDefinitionCorrect: Bool
    if let definition = assume.definition {
      isDefinitionCorrect = checkSanyLevel(.thmOrAssumpDef(definition), iteration, check)
    } else {
      isDefinitionCorrect = true
    }
    assume.fields.level = assume.body.fields.level
    shareLevels(assume.fields, assume.body.fields)
    if assume.fields.level != constantLevel {
      addSanyLevelError(
        check,
        assume.location,
        "Level error: assumptions must be level 0 (Constant), \nbut this one has level \(assume.fields.level)."
      )
    }
    return isBodyCorrect && isDefinitionCorrect
  case .theorem(let theorem):
    // SANY's TheoremNode declares its own levelChecked, so levelCheckSubnodes still runs on it.
    if theorem.fields.levelChecked >= iteration { return true }
    let definitionOrBody: SemanticNode =
      theorem.definition.map { SemanticNode.thmOrAssumpDef($0) } ?? theorem.body.asSemanticNode
    let proofNodes: [SemanticNode] =
      theorem.proof.map { [$0.asSemanticNode] } ?? []
    let isCorrect = checkSubnodes(
      theorem.fields,
      [definitionOrBody] + proofNodes,
      iteration,
      check
    )
    let body = theorem.body
    if case .opAppl(let application) = body,
      application.operator.name == "$Pick",
      application.fields.level == temporalLevel
    {
      for range in application.ranges {
        if range.fields.level == constantLevel { continue }
        addSanyLevelError(check, range.location, "Non-constant bound of temporal PICK.")
      }
    }
    // Deviation from SANY: SANY reads a LabelNode's unset level field here, so it skips the proof of a labeled temporal goal.
    if body.fields.level == temporalLevel { checkTemporalProof(theorem.proof, check) }
    return isCorrect
  case .leafProof(let leafProof):
    return checkSubnodes(
      leafProof.fields, leafProof.facts.map({ $0.asSemanticNode }), iteration, check)
  case .useOrHide(let useOrHide):
    return checkSubnodes(
      useOrHide.fields, useOrHide.facts.map({ $0.asSemanticNode }), iteration, check)
  case .nonLeafProof(let nonLeafProof):
    return checkSubnodes(
      nonLeafProof.fields,
      nonLeafProof.steps.map({ $0.asSemanticNode })
        + nonLeafProof.instances.map({ SemanticNode.instance($0) }),
      iteration,
      check
    )
  case .defStep(let defStep):
    return checkSubnodes(
      defStep.fields, defStep.defs.map({ SemanticNode.opDef($0) }), iteration, check)
  case .newSymb(let newSymb):
    if newSymb.fields.levelChecked >= iteration { return newSymb.fields.levelCorrect }
    newSymb.fields.levelChecked = iteration
    newSymb.fields.level = newSymb.declaration.fields.level
    guard let set = newSymb.set else { return newSymb.fields.levelCorrect }
    newSymb.fields.levelCorrect = checkSanyLevel(set.asSemanticNode, iteration, check)
    newSymb.fields.level = max(newSymb.fields.level, set.fields.level)
    if newSymb.fields.level == temporalLevel {
      newSymb.fields.levelCorrect = false
      addSanyLevelError(check, newSymb.location, "Level error:\nTemporal formula used as set.")
    }
    shareLevels(newSymb.fields, set.fields)
    // Deviation from SANY: tla-swift keeps a NEW symbol's set's nonLeibnizParams, which NewSymbNode#levelCheck drops, so SANY accepts F(a) == I(a)!T for THEOREM T == ASSUME NEW b \\in {w'} PROVE TRUE and w <- a.
    newSymb.fields.nonLeibnizParams = set.fields.nonLeibnizParams
    return newSymb.fields.levelCorrect
  case .assumeProve(let assumeProve):
    if assumeProve.fields.levelChecked >= iteration { return assumeProve.fields.levelCorrect }
    assumeProve.fields.levelChecked = iteration
    assumeProve.fields.levelCorrect = true
    for assumption in assumeProve.assumptions {
      if !checkSanyLevel(assumption.asSemanticNode, iteration, check) {
        assumeProve.fields.levelCorrect = false
      }
    }
    _ = checkSanyLevel(assumeProve.goal.asSemanticNode, iteration, check)
    var level = assumeProve.goal.fields.level
    for assumption in assumeProve.assumptions {
      level = max(level, assumption.fields.level)
    }
    assumeProve.fields.level = level
    let parts: [LevelNode] = [assumeProve.goal.asLevelNode] + assumeProve.assumptions
    for part in parts {
      mergeLevels(assumeProve.fields, part.fields)
      // Deviation from SANY: tla-swift keeps an ASSUME/PROVE's nonLeibnizParams, which AssumeProveNode#levelCheck drops, so SANY accepts F(a) == I(a)!T for THEOREM T == ASSUME TRUE PROVE w' = 0 and w <- a.
      for item in part.fields.nonLeibnizParams {
        assumeProve.fields.nonLeibnizParams.add(item)
      }
    }
    if parts.contains(where: { hasAppliedParams($0.fields) }) {
      let applied = OrderedSet<SymbolNode>()
      for part in parts {
        for item in part.fields.appliedParams ?? part.fields.levelParams {
          applied.add(item)
        }
      }
      assumeProve.fields.appliedParams = applied
    }
    if assumeProve.fields.levelCorrect {
      for param in assumeProve.fields.levelParams {
        if case .opDecl(let declaration) = param, declaration.declKind == constantDeclKind {
          putLevelConstraint(assumeProve.fields.levelConstraints, param, actionLevel)
        }
      }
    }
    return assumeProve.fields.levelCorrect
  }
}
