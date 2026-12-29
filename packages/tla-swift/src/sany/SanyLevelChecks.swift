/// tla-ts src/sany/levels.ts, lines 458-1003

func checkArguments(
  _ node: OpApplNode,
  _ `operator`: AnyDefNode,
  _ isOperatorCorrect: Bool,
  _ iteration: Int,
  _ check: SanyLevelCheck
) {
  for (index, operand) in node.operands.enumerated() {
    guard let operand else { continue }
    if operand.fields.level > getMaxLevel(`operator`, index) {
      if isOperatorCorrect && checkSanyLevel(operand.asSemanticNode, iteration, check) {
        addSanyLevelError(
          check,
          node.location,
          "Level error in applying operator \(`operator`.asSymbolNode.name):\nThe level of argument \(index + 1) exceeds the maximum level allowed by the operator."
        )
      }
      node.fields.levelCorrect = false
    }
    guard case .opArg(let opArg) = operand, isAnyDef(opArg.op) else { continue }
    let argumentSymbol = opArg.op
    _ = checkSanyLevel(argumentSymbol.asSemanticNode, iteration, check)
    let arity = getSymbolArity(argumentSymbol)
    let argument: AnyDefNode
    switch argumentSymbol {
    case .opDef(let definition): argument = .opDef(definition)
    case .thmOrAssumpDef(let definition): argument = .thmOrAssumpDef(definition)
    default: continue
    }
    for position in 0..<arity {
      let minimum = getMinMaxLevel(`operator`, index, position)
      if getMaxLevel(argument, position) >= minimum { continue }
      if isOperatorCorrect && checkSanyLevel(operand.asSemanticNode, iteration, check) {
        addSanyLevelError(
          check,
          node.location,
          "Level error in applying operator \(`operator`.asSymbolNode.name):\nThe permitted level of argument \(position + 1) of the operator argument \(index + 1) \nmust be at least \(minimum)."
        )
      }
      node.fields.levelCorrect = false
    }
    for (otherIndex, other) in node.operands.enumerated() {
      for position in 0..<arity {
        guard let other else { continue }
        if !getOpLevelCond(`operator`, index, otherIndex, position)
          || other.fields.level <= getMaxLevel(argument, position)
        {
          continue
        }
        if checkSanyLevel(operand.asSemanticNode, iteration, check)
          && checkSanyLevel(other.asSemanticNode, iteration, check)
        {
          addSanyLevelError(
            check,
            node.location,
            "Level error in applying operator \(`operator`.asSymbolNode.name):\nThe level of argument \(otherIndex + 1) exceeds the maximum level allowed by the operator.",
            "HIGHER_ORDER_OPERATOR_COPARAMETER_LEVEL_CONSTRAINTS_EXCEEDED")
        }
        node.fields.levelCorrect = false
      }
    }
  }
  for (index, range) in node.ranges.enumerated() {
    let isRangeCorrect = checkSanyLevel(range.asSemanticNode, iteration, check)
    if range.fields.level <= actionLevel { continue }
    if isRangeCorrect {
      let location = getItem(getItem(node.bounded, index), 0)?.location
      addSanyLevelError(
        check,
        node.location,
        "Level error in applying operator \(`operator`.asSymbolNode.name):\nThe level of the range for the bounded variable \(formatSanyLocation(location.map { .location($0) })) \nexceeds the maximum level allowed by the operator."
      )
    }
    node.fields.levelCorrect = false
  }
}

func constrainArguments(
  _ node: OpApplNode,
  _ `operator`: AnyDefNode,
  _ boundSymbols: OrderedSet<SymbolNode>,
  _ iteration: Int,
  _ check: SanyLevelCheck
) {
  let params: [FormalParamNode] =
    switch `operator` {
    case .opDef(let definition): definition.params ?? []
    case .thmOrAssumpDef(let definition): definition.params
    }
  func getArgument(_ symbol: SymbolNode) -> ExprOrOpArgNode? {
    for (index, operand) in node.operands.enumerated() {
      if let param = getItem(params, index), SymbolNode.formalParam(param) == symbol {
        return operand
      }
    }
    return nil
  }
  putLevelConstraints(node.fields.levelConstraints, `operator`.fields.levelConstraints)
  for operand in node.operands {
    guard let operand else { continue }
    putLevelConstraints(
      node.fields.levelConstraints,
      operand.fields.levelConstraints,
      { param in !boundSymbols.has(param) })
  }
  for range in node.ranges {
    putLevelConstraints(node.fields.levelConstraints, range.fields.levelConstraints)
  }
  for (index, operand) in node.operands.enumerated() {
    let level = getMaxLevel(`operator`, index)
    for param in operand?.fields.levelParams ?? OrderedSet<SymbolNode>() {
      putLevelConstraint(node.fields.levelConstraints, param, level)
    }
  }
  for (index, operand) in node.operands.enumerated() {
    guard let operand, case .opArg(let opArg) = operand, isAnyDef(opArg.op) else { continue }
    let argumentSymbol = opArg.op
    _ = checkSanyLevel(argumentSymbol.asSemanticNode, iteration, check)
    let arity = getSymbolArity(argumentSymbol)
    let argument: AnyDefNode
    switch argumentSymbol {
    case .opDef(let definition): argument = .opDef(definition)
    case .thmOrAssumpDef(let definition): argument = .thmOrAssumpDef(definition)
    default: continue
    }
    let isLeibniz =
      switch argument {
      case .opDef(let definition): definition.isLeibniz
      case .thmOrAssumpDef(let definition): definition.isLeibniz
      }
    for (otherIndex, other) in node.operands.enumerated() {
      for position in 0..<arity {
        if !getOpLevelCond(`operator`, index, otherIndex, position) { continue }
        let level = getMaxLevel(argument, position)
        for param in other?.fields.levelParams ?? OrderedSet<SymbolNode>() {
          putLevelConstraint(node.fields.levelConstraints, param, level)
        }
        if !isLeibniz && !isLeibnizArgument(argument, position), let other {
          for param in other.fields.allParams {
            node.fields.nonLeibnizParams.add(param)
          }
        }
      }
    }
  }
  for argLevelParam in `operator`.fields.argLevelParams.entries.map({ $0.value }) {
    let argument = getArgument(argLevelParam.op)
    guard let argument, case .opArg(let opArg) = argument, isAnyDef(opArg.op) else { continue }
    _ = checkSanyLevel(opArg.op.asSemanticNode, iteration, check)
    let argumentDef: AnyDefNode
    switch opArg.op {
    case .opDef(let definition): argumentDef = .opDef(definition)
    case .thmOrAssumpDef(let definition): argumentDef = .thmOrAssumpDef(definition)
    default: continue
    }
    putLevelConstraint(
      node.fields.levelConstraints,
      argLevelParam.param,
      getMaxLevel(argumentDef, argLevelParam.index))
  }
  putArgLevelConstraints(node.fields.argLevelConstraints, `operator`.fields.argLevelConstraints)
  for operand in node.operands {
    if let operand {
      putArgLevelConstraints(node.fields.argLevelConstraints, operand.fields.argLevelConstraints)
    }
  }
  for range in node.ranges {
    putArgLevelConstraints(node.fields.argLevelConstraints, range.fields.argLevelConstraints)
  }
  for (index, operand) in node.operands.enumerated() {
    guard let operand, case .opArg(let opArg) = operand, isParam(opArg.op) else { continue }
    let argument = opArg.op
    let arity: Int
    switch argument {
    case .formalParam(let parameter): arity = parameter.arity
    case .opDecl(let declaration): arity = declaration.arity
    default: continue
    }
    for position in 0..<arity {
      putArgLevelConstraint(
        node.fields.argLevelConstraints,
        argument,
        position,
        getMinMaxLevel(`operator`, index, position))
    }
    for (otherIndex, other) in node.operands.enumerated() {
      for position in 0..<arity {
        guard let other else { continue }
        if !getOpLevelCond(`operator`, index, otherIndex, position) { continue }
        putArgLevelConstraint(
          node.fields.argLevelConstraints, argument, position, other.fields.level)
      }
    }
  }
  for argLevelParam in `operator`.fields.argLevelParams.entries.map({ $0.value }) {
    // Deviation from SANY: OpApplNode#levelCheck looks up alp.op here, which drops the level an argument puts on the operator parameter it is passed to, so x'' passes and TLC crashes.
    let argument = getArgument(argLevelParam.param)
    guard let argument else { continue }
    _ = checkSanyLevel(argument.asSemanticNode, iteration, check)
    putArgLevelConstraint(
      node.fields.argLevelConstraints,
      argLevelParam.op,
      argLevelParam.index,
      argument.fields.level)
  }
  for operand in node.operands {
    guard let operand else { continue }
    addArgLevelParams(
      node.fields.argLevelParams,
      operand.fields.argLevelParams,
      { argLevelParam in !boundSymbols.has(argLevelParam.param) })
  }
  for range in node.ranges {
    addArgLevelParams(node.fields.argLevelParams, range.fields.argLevelParams)
  }
  for entry in `operator`.fields.argLevelParams.entries {
    let key = entry.key
    let argLevelParam = entry.value
    let argument = getArgument(argLevelParam.op)
    if argument == nil {
      let paramArgument = getArgument(argLevelParam.param)
      if paramArgument == nil {
        node.fields.argLevelParams.set(key, argLevelParam)
      } else if let paramArgument {
        _ = checkSanyLevel(paramArgument.asSemanticNode, iteration, check)
        for param in paramArgument.fields.levelParams {
          addArgLevelParam(
            node.fields.argLevelParams, argLevelParam.op, argLevelParam.index, param)
        }
      }
      continue
    }
    if let argument, case .opArg(let opArg) = argument, isParam(opArg.op) {
      addArgLevelParam(
        node.fields.argLevelParams, opArg.op, argLevelParam.index, argLevelParam.param)
    }
  }
  for (index, operand) in node.operands.enumerated() {
    guard let operand, case .opArg(let opArg) = operand, isParam(opArg.op) else { continue }
    let argument = opArg.op
    let arity: Int
    switch argument {
    case .formalParam(let parameter): arity = parameter.arity
    case .opDecl(let declaration): arity = declaration.arity
    default: continue
    }
    for (otherIndex, other) in node.operands.enumerated() {
      for position in 0..<arity {
        guard let other else { continue }
        if !getOpLevelCond(`operator`, index, otherIndex, position) { continue }
        for param in other.fields.levelParams {
          addArgLevelParam(node.fields.argLevelParams, argument, position, param)
        }
      }
    }
  }
}

func requireLeibnizArgs(
  _ node: OpApplNode,
  _ `operator`: AnyDefNode,
  _ check: SanyLevelCheck
) {
  let params: [SymbolNode] =
    switch `operator` {
    case .opDef(let definition): (definition.params ?? []).map { SymbolNode.formalParam($0) }
    case .thmOrAssumpDef(let definition): definition.params.map { SymbolNode.formalParam($0) }
    }
  for required in `operator`.fields.requiredLeibnizArgs.entries.map({ $0.value }) {
    let index = params.firstIndex(of: required.param) ?? -1
    if index == -1 {
      addRequiredLeibnizArgs(node.fields, [required])
      continue
    }
    let operand: ExprOrOpArgNode? = getItem(node.operands, index) ?? nil
    guard let operand, case .opArg(let opArg) = operand else { continue }
    let argument = opArg.op
    if isParam(argument) {
      addRequiredLeibnizArgs(
        node.fields,
        [
          SanyRequiredLeibnizArg(
            param: argument, position: required.position, module: required.module,
            constant: required.constant)
        ])
      continue
    }
    if !isAnyDef(argument) { continue }
    let definition: AnyDefNode
    switch argument {
    case .opDef(let node): definition = .opDef(node)
    case .thmOrAssumpDef(let node): definition = .thmOrAssumpDef(node)
    default: continue
    }
    // Deviation from SANY: OpApplNode never checks an operator argument that an INSTANCE substitutes for a constant, so SANY accepts P(F)!Use for F(a) == a'.
    if !isLeibnizArgument(definition, required.position) {
      addSanyLevelError(
        check,
        node.location,
        "Error in instantiating module '\(required.module)':\n A non-Leibniz operator substituted for '\(required.constant)'."
      )
      continue
    }
    let definitionParams: [FormalParamNode]? =
      switch definition {
      case .opDef(let node): node.params
      case .thmOrAssumpDef(let node): node.params
      }
    let param = getItem(definitionParams, required.position)
    for argLevelParam in definition.fields.argLevelParams.entries.map({ $0.value }) {
      guard let param else { continue }
      if SymbolNode.formalParam(param) != argLevelParam.param || !isParam(argLevelParam.op) {
        continue
      }
      addRequiredLeibnizArgs(
        node.fields,
        [
          SanyRequiredLeibnizArg(
            param: argLevelParam.op, position: argLevelParam.index, module: required.module,
            constant: required.constant)
        ])
    }
  }
  for operand in node.operands {
    if let operand {
      addRequiredLeibnizArgs(
        node.fields, operand.fields.requiredLeibnizArgs.entries.map({ $0.value }))
    }
  }
  for range in node.ranges {
    addRequiredLeibnizArgs(
      node.fields, range.fields.requiredLeibnizArgs.entries.map({ $0.value }))
  }
}

private let logicalOperatorNames = OrderedMap<String, String>([
  (key: "\\land", value: "\\land"),
  (key: "\\lor", value: "\\lor"),
  (key: "=>", value: "=>"),
  (key: "\\equiv", value: "\\equiv"),
  (key: "$ConjList", value: "Conjunction list"),
  (key: "$DisjList", value: "Disjunction list"),
])

func checkTemporalApplication(_ node: OpApplNode, _ check: SanyLevelCheck) {
  func addTemporalError(_ location: SanyLocation, _ text: String) {
    addSanyLevelError(check, location, text)
    if !check.isTlc174 { node.fields.levelCorrect = false }
  }
  let name = node.`operator`.name
  let first: ExprOrOpArgNode? = getItem(node.operands, 0) ?? nil
  let second: ExprOrOpArgNode? = getItem(node.operands, 1) ?? nil
  if name == "[]" || name == "<>", let first, first.fields.level == actionLevel,
    case .opAppl(let application) = first
  {
    let isBoxed = name == "[]"
    if application.`operator`.name != (isBoxed ? "$SquareAct" : "$AngleAct") {
      addTemporalError(
        node.location,
        isBoxed
          ? "[] followed by action not of form [A]_v."
          : "<> followed by action not of form <<A>>_v.")
    }
  }
  if (name == "~>" || name == "-+->")
    && (first?.fields.level == actionLevel || second?.fields.level == actionLevel)
  {
    addTemporalError(
      node.location,
      "Action used where only temporal formula or state predicate allowed.")
  }
  let logicalName = logicalOperatorNames.get(name)
  if let logicalName,
    node.operands.contains(where: { $0?.fields.level == temporalLevel }),
    node.operands.contains(where: { $0?.fields.level == actionLevel })
  {
    addTemporalError(
      node.location,
      "\(logicalName) has both temporal formula and action as arguments.")
  }
  if node.fields.level == temporalLevel && (name == "$BoundedExists" || name == "$BoundedForall") {
    for range in node.ranges {
      if range.fields.level == actionLevel {
        addTemporalError(range.location, "Action-level bound of quantified temporal formula.")
      }
    }
  }
}

func checkApplication(_ node: OpApplNode, _ iteration: Int, _ check: SanyLevelCheck) -> Bool {
  if node.fields.levelChecked >= iteration { return node.fields.levelCorrect }
  node.fields.levelChecked = iteration
  node.fields.levelCorrect = true
  let operands = node.operands.compactMap { $0 }
  for operand in operands {
    if !checkSanyLevel(operand.asSemanticNode, iteration, check) {
      node.fields.levelCorrect = false
    }
  }
  for range in node.ranges {
    if !checkSanyLevel(range.asSemanticNode, iteration, check) {
      node.fields.levelCorrect = false
    }
  }
  let operatorSymbol = node.`operator`
  let definition: AnyDefNode? =
    switch operatorSymbol {
    case .opDef(let node): .opDef(node)
    case .thmOrAssumpDef(let node): .thmOrAssumpDef(node)
    default: nil
    }
  if let definition {
    let isOperatorCorrect = checkSanyLevel(operatorSymbol.asSemanticNode, iteration, check)
    checkArguments(node, definition, isOperatorCorrect, iteration, check)
    var current = definition.fields.level
    for (index, operand) in node.operands.enumerated() {
      if let operand, getWeight(definition, index) == 1 {
        current = max(current, operand.fields.level)
      }
    }
    node.fields.level = current
    for range in node.ranges {
      node.fields.level = max(node.fields.level, range.fields.level)
    }
    for param in definition.fields.levelParams { node.fields.levelParams.add(param) }
    for param in definition.fields.allParams { node.fields.allParams.add(param) }
    for param in definition.fields.nonLeibnizParams { node.fields.nonLeibnizParams.add(param) }
    for (index, operand) in node.operands.enumerated() {
      guard let operand else { continue }
      if getWeight(definition, index) == 1 {
        for param in operand.fields.levelParams { node.fields.levelParams.add(param) }
      }
      for param in operand.fields.allParams { node.fields.allParams.add(param) }
      for param in getNonLeibnizParams(operand, isApplied(definition, index)) {
        node.fields.nonLeibnizParams.add(param)
      }
      if !isLeibnizArgument(definition, index) {
        for param in operand.fields.allParams { node.fields.nonLeibnizParams.add(param) }
      }
    }
    for range in node.ranges {
      for param in range.fields.levelParams { node.fields.levelParams.add(param) }
      for param in range.fields.allParams { node.fields.allParams.add(param) }
      for param in range.fields.nonLeibnizParams { node.fields.nonLeibnizParams.add(param) }
    }
    let boundSymbols = OrderedSet(getBoundSymbols(node).map { SymbolNode.formalParam($0) })
    for symbol in boundSymbols {
      node.fields.levelParams.delete(symbol)
      node.fields.allParams.delete(symbol)
      node.fields.nonLeibnizParams.delete(symbol)
    }
    constrainArguments(node, definition, boundSymbols, iteration, check)
    requireLeibnizArgs(node, definition, check)
  } else {
    _ = checkSanyLevel(operatorSymbol.asSemanticNode, iteration, check)
    var current = operatorSymbol.fields?.level ?? 0
    for operand in operands {
      current = max(current, operand.fields.level)
    }
    node.fields.level = current
    node.fields.levelParams = OrderedSet([operatorSymbol])
    node.fields.allParams.add(operatorSymbol)
    for index in 0..<operands.count {
      let operand = operands[index]
      for param in operand.fields.levelParams { node.fields.levelParams.add(param) }
      for param in operand.fields.allParams { node.fields.allParams.add(param) }
      for param in operand.fields.nonLeibnizParams { node.fields.nonLeibnizParams.add(param) }
      addRequiredLeibnizArgs(
        node.fields, operand.fields.requiredLeibnizArgs.entries.map({ $0.value }))
      putLevelConstraints(node.fields.levelConstraints, operand.fields.levelConstraints)
      putArgLevelConstraint(
        node.fields.argLevelConstraints, operatorSymbol, index, operand.fields.level)
      putArgLevelConstraints(node.fields.argLevelConstraints, operand.fields.argLevelConstraints)
      for param in operand.fields.levelParams {
        addArgLevelParam(node.fields.argLevelParams, operatorSymbol, index, param)
      }
      addArgLevelParams(node.fields.argLevelParams, operand.fields.argLevelParams)
    }
  }
  setApplicationAppliedParams(node)
  checkTemporalApplication(node, check)
  return node.fields.levelCorrect
}

func checkDefinition(_ node: OpDefNode, _ iteration: Int, _ check: SanyLevelCheck) -> Bool {
  if node.fields.levelChecked >= iteration
    || (!node.inRecursiveSection && node.fields.levelChecked > 0)
  {
    return node.fields.levelCorrect
  }
  node.fields.levelChecked = iteration
  let body = node.body
  guard let body else {
    if let step = node.step {
      node.fields.levelCorrect = checkSanyLevel(step.asSemanticNode, iteration, check)
    } else {
      node.fields.levelCorrect = true
    }
    return node.fields.levelCorrect
  }
  node.fields.levelCorrect = checkSanyLevel(body.asSemanticNode, iteration, check)
  node.fields.level = max(node.fields.level, body.fields.level)
  let params = node.params ?? []
  for index in 0..<params.count {
    let param = params[index]
    if let bound = body.fields.levelConstraints.get(.formalParam(param)) {
      node.maxLevels[index] = min(node.maxLevels[index], bound)
    }
    if body.fields.levelParams.has(.formalParam(param)) {
      node.weights[index] = max(node.weights[index], 1)
    }
  }
  checkDefinitionBody(.opDef(node), params, body.fields)
  return node.fields.levelCorrect
}

func checkTheoremDefinition(
  _ node: ThmOrAssumpDefNode, _ iteration: Int, _ check: SanyLevelCheck
) -> Bool {
  if node.fields.levelChecked >= iteration { return node.fields.levelCorrect }
  node.fields.levelChecked = iteration
  node.maxLevels = node.params.map { _ in temporalLevel }
  node.weights = node.params.map { _ in 0 }
  // SANY allocates isLeibnizArg anew for each parameter, so only the last one starts out Leibniz.
  node.isLeibnizArg = node.params.indices.map { $0 == node.params.count - 1 }
  if node.params.count > 0 { node.isLeibniz = true }
  node.fields.levelCorrect = checkSanyLevel(node.body.asSemanticNode, iteration, check)
  node.fields.level = node.body.fields.level
  for (index, param) in node.params.enumerated() {
    if let bound = node.body.fields.levelConstraints.get(.formalParam(param)) {
      node.maxLevels[index] = bound
    }
    // Deviation from SANY: ThmOrAssumpDefNode#levelCheck assigns each weight to itself, so SANY levels I(x)!T without x, where tla-swift weighs x as OpDefNode#levelCheck does.
    if node.body.fields.levelParams.has(.formalParam(param)) {
      node.weights[index] = 1
    }
  }
  checkDefinitionBody(.thmOrAssumpDef(node), node.params, node.body.fields)
  return node.fields.levelCorrect
}

@discardableResult
func checkSanyModuleLevels(_ module: ModuleNode, _ check: SanyLevelCheck) -> Bool {
  if module.isLevelChecked { return module.levelCorrect }
  module.isLevelChecked = true
  let sections = module.opDefsInRecursiveSection
  var first = 0
  while first < sections.count {
    let section = sections[first].recursiveSection
    var end = first
    while end < sections.count && sections[end].recursiveSection == section {
      let definition = sections[end]
      if definition.inRecursive {
        definition.fields.levelChecked = 1
        definition.maxLevels = definition.maxLevels.map { _ in actionLevel }
        definition.weights = definition.weights.map { _ in 1 }
      } else {
        definition.fields.levelChecked = 0
      }
      end += 1
    }
    let members = Array(sections[first..<end])
    let levelParams = OrderedSet<SymbolNode>()
    let allParams = OrderedSet<SymbolNode>()
    var maxLevel = 0
    for definition in members {
      if definition.inRecursive { definition.fields.levelChecked = 0 }
      _ = checkDefinition(definition, 1, check)
      if !definition.inRecursive { continue }
      for (index, level) in definition.maxLevels.enumerated() {
        if level >= actionLevel { continue }
        addSanyLevelError(
          check,
          definition.location,
          "Argument \(index + 1) of recursive operator \(definition.name) is primed")
      }
      maxLevel = max(maxLevel, definition.fields.level)
      for param in definition.fields.levelParams { levelParams.add(param) }
      for param in definition.fields.allParams { allParams.add(param) }
    }
    for definition in members {
      if definition.inRecursive { definition.fields.levelChecked = 2 }
      definition.fields.level = max(definition.fields.level, maxLevel)
      for param in levelParams { definition.fields.levelParams.add(param) }
      for param in allParams { definition.fields.allParams.add(param) }
    }
    for definition in members {
      if definition.inRecursive { definition.fields.levelChecked = 1 }
      _ = checkDefinition(definition, 2, check)
    }
    setSectionAppliedParams(members)
    first = end
  }
  module.levelCorrect = true
  func recordCorrectness(_ isNodeCorrect: Bool) {
    if !isNodeCorrect { module.levelCorrect = false }
  }
  for definition in module.definitions {
    if case .module(let inner) = definition {
      recordCorrectness(checkSanyModuleLevels(inner, check))
    }
  }
  let definitions = getOpDefs(module)
  for definition in definitions {
    recordCorrectness(checkDefinition(definition, 1, check))
  }
  for definition in getThmOrAssumpDefs(module) {
    recordCorrectness(checkTheoremDefinition(definition, 1, check))
  }
  for node in module.topLevel {
    recordCorrectness(checkSanyLevel(node.asSemanticNode, 1, check))
  }
  if !isConstantModule(module, check) {
    for declaration in getDeclarations(module, constantDeclKind) {
      putLevelConstraint(module.levelConstraints, .opDecl(declaration), constantLevel)
    }
  }
  for definition in definitions {
    putLevelConstraints(module.levelConstraints, definition.fields.levelConstraints)
    putArgLevelConstraints(module.argLevelConstraints, definition.fields.argLevelConstraints)
    addArgLevelParams(
      module.argLevelParams,
      definition.fields.argLevelParams,
      {
        argLevelParam in
        !isOccurring(
          argLevelParam, (definition.params ?? []).map { SymbolNode.formalParam($0) })
      })
  }
  for node in module.topLevel {
    putLevelConstraints(module.levelConstraints, node.fields.levelConstraints)
    putArgLevelConstraints(module.argLevelConstraints, node.fields.argLevelConstraints)
    addArgLevelParams(module.argLevelParams, node.fields.argLevelParams)
  }
  return module.levelCorrect
}

func checkSubnodes(
  _ node: LevelFields,
  _ subnodes: [SemanticNode],
  _ iteration: Int,
  _ check: SanyLevelCheck
) -> Bool {
  if node.levelChecked >= iteration { return node.levelCorrect }
  node.levelChecked = iteration
  for subnode in subnodes {
    if case .module = subnode { continue }
    if case .opDef(let definition) = subnode, definition.defKind == .moduleInstance { continue }
    guard let fields = subnode.fields else { continue }
    node.levelCorrect = checkSanyLevel(subnode, iteration, check) && node.levelCorrect
    node.level = max(node.level, fields.level)
    mergeLevels(node, fields)
    for param in fields.nonLeibnizParams {
      node.nonLeibnizParams.add(param)
    }
  }
  return node.levelCorrect
}

func checkTemporalProof(_ proof: ProofNode?, _ check: SanyLevelCheck) {
  guard case .nonLeafProof(let nonLeafProof)? = proof else { return }
  for step in nonLeafProof.steps {
    guard case .theorem(let theorem) = step, case .opAppl(let application) = theorem.body else {
      continue
    }
    let name = application.`operator`.name
    if name == "$Take" || name == "$Witness" || name == "$Have" {
      if application.fields.level != constantLevel {
        addSanyLevelError(
          check,
          application.location,
          "Non-constant TAKE, WITNESS, or HAVE for temporal goal.")
      }
    } else if name == "$Pfcase" {
      if application.fields.level != constantLevel {
        addSanyLevelError(check, application.location, "Non-constant CASE for temporal goal.")
      }
      checkTemporalProof(theorem.proof, check)
    } else if name == "$Qed" {
      checkTemporalProof(theorem.proof, check)
    }
  }
}
