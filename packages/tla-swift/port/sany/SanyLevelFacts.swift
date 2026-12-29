/// tla-ts src/sany/levels.ts, lines 33-456

func addSanyLevelError(
  _ check: SanyLevelCheck, _ location: SanyLocation, _ text: String, _ code: String? = nil
) {
  addSanyMessage(
    &check.messages.items,
    SanyMessage(
      location: .location(location),
      text: text,
      isWarning: false,
      code: code != nil && !check.isTlc174 ? code : nil))
}

func addAll<Item: Hashable>(_ target: OrderedSet<Item>, _ source: OrderedSet<Item>) {
  for item in source { target.add(item) }
}

func getArgLevelKey(_ `operator`: SymbolNode, _ index: Int, _ param: SymbolNode) -> String {
  "\(`operator`.id):\(index):\(param.id)"
}

func addArgLevelParam(
  _ target: OrderedMap<String, ArgLevelParam>, _ `operator`: SymbolNode, _ index: Int,
  _ param: SymbolNode
) {
  target.set(
    getArgLevelKey(`operator`, index, param),
    ArgLevelParam(op: `operator`, index: index, param: param))
}

func addArgLevelParams(
  _ target: OrderedMap<String, ArgLevelParam>, _ source: OrderedMap<String, ArgLevelParam>,
  _ isIncluded: (ArgLevelParam) -> Bool = { _ in true }
) {
  for (key, argLevelParam) in source.entries {
    if isIncluded(argLevelParam) { target.set(key, argLevelParam) }
  }
}

func putLevelConstraint(
  _ target: OrderedMap<SymbolNode, Int>, _ param: SymbolNode, _ level: Int
) {
  target.set(param, min(level, target.get(param) ?? temporalLevel))
}

func putLevelConstraints(
  _ target: OrderedMap<SymbolNode, Int>, _ source: OrderedMap<SymbolNode, Int>,
  _ isIncluded: (SymbolNode) -> Bool = { _ in true }
) {
  for (param, level) in source.entries {
    if isIncluded(param) { putLevelConstraint(target, param, level) }
  }
}

func getArgLevelConstraintKey(_ param: SymbolNode, _ position: Int) -> String {
  "\(param.id):\(position)"
}

func putArgLevelConstraint(
  _ target: OrderedMap<String, ArgLevelConstraint>, _ param: SymbolNode, _ position: Int,
  _ level: Int
) {
  let key = getArgLevelConstraintKey(param, position)
  let old = target.get(key)?.level ?? constantLevel
  target.set(key, ArgLevelConstraint(param: param, position: position, level: max(level, old)))
}

func putArgLevelConstraints(
  _ target: OrderedMap<String, ArgLevelConstraint>,
  _ source: OrderedMap<String, ArgLevelConstraint>,
  _ isIncluded: (ArgLevelConstraint) -> Bool = { _ in true }
) {
  for constraint in source.entries.map({ $0.value }) {
    if isIncluded(constraint) {
      putArgLevelConstraint(target, constraint.param, constraint.position, constraint.level)
    }
  }
}

func addRequiredLeibnizArgs(_ node: LevelFields, _ args: [SanyRequiredLeibnizArg]) {
  var required: OrderedMap<String, SanyRequiredLeibnizArg>?
  for argument in args {
    let key = getArgLevelConstraintKey(argument.param, argument.position)
    if (required ?? node.requiredLeibnizArgs).has(key) { continue }
    let map = required ?? node.requiredLeibnizArgs.copy()
    map.set(key, argument)
    required = map
  }
  if let required { node.requiredLeibnizArgs = required }
}

func shareLevels(_ node: LevelFields, _ source: LevelFields) {
  node.levelParams = source.levelParams
  node.allParams = source.allParams
  node.appliedParams = source.appliedParams
  node.requiredLeibnizArgs = source.requiredLeibnizArgs
  node.levelConstraints = source.levelConstraints
  node.argLevelConstraints = source.argLevelConstraints
  node.argLevelParams = source.argLevelParams
}

func mergeLevels(_ node: LevelFields, _ part: LevelFields) {
  addAll(node.levelParams, part.levelParams)
  addAll(node.allParams, part.allParams)
  putLevelConstraints(node.levelConstraints, part.levelConstraints)
  putArgLevelConstraints(node.argLevelConstraints, part.argLevelConstraints)
  addArgLevelParams(node.argLevelParams, part.argLevelParams)
}

func isOccurring(_ argLevelParam: ArgLevelParam, _ symbols: [SymbolNode]) -> Bool {
  symbols.contains(argLevelParam.op) || symbols.contains(argLevelParam.param)
}

func isParam(_ symbol: SymbolNode) -> Bool {
  switch symbol {
  case .opDecl, .formalParam: return true
  default: return false
  }
}

func isLevelNode(_ node: SemanticNode) -> Bool {
  if case .module = node { return false }
  return true
}

func isAnyDef(_ symbol: SymbolNode) -> Bool {
  switch symbol {
  case .opDef, .thmOrAssumpDef: return true
  default: return false
  }
}

func getIndex(_ definition: AnyDefNode, _ index: Int) -> Int {
  if case .opDef(let node) = definition, node.arity < 0 { return 0 }
  return index
}

func getWeight(_ definition: AnyDefNode, _ index: Int) -> Int {
  let weights: [Int]
  switch definition {
  case .opDef(let node): weights = node.weights
  case .thmOrAssumpDef(let node): weights = node.weights
  }
  return getItem(weights, getIndex(definition, index)) ?? 0
}

func getMaxLevel(_ definition: AnyDefNode, _ index: Int) -> Int {
  let maxLevels: [Int]
  switch definition {
  case .opDef(let node): maxLevels = node.maxLevels
  case .thmOrAssumpDef(let node): maxLevels = node.maxLevels
  }
  return getItem(maxLevels, getIndex(definition, index)) ?? temporalLevel
}

func getMinMaxLevel(_ definition: AnyDefNode, _ operand: Int, _ position: Int) -> Int {
  let minMaxLevel: [[Int]]?
  switch definition {
  case .opDef(let node): minMaxLevel = node.minMaxLevel
  case .thmOrAssumpDef(let node): minMaxLevel = node.minMaxLevel
  }
  return getItem(getItem(minMaxLevel, operand), position) ?? constantLevel
}

func isLeibnizArgument(_ definition: AnyDefNode, _ index: Int) -> Bool {
  switch definition {
  case .opDef(let node):
    return getItem(node.isLeibnizArg, getIndex(definition, index)) ?? true
  case .thmOrAssumpDef(let node):
    return getItem(node.isLeibnizArg, index) ?? true
  }
}

func isApplied(_ definition: AnyDefNode, _ index: Int) -> Bool {
  let params: [FormalParamNode]?
  switch definition {
  case .opDef(let node): params = node.params
  case .thmOrAssumpDef(let node): params = node.params
  }
  let param = getItem(params, getIndex(definition, index))
  if let param, let appliedParams = definition.fields.appliedParams {
    return appliedParams.has(.formalParam(param))
  }
  return getWeight(definition, index) == 1
}

func isAppliedIn(_ node: LevelFields, _ param: SymbolNode) -> Bool {
  (node.appliedParams ?? node.levelParams).has(param)
}

func hasAppliedParams(_ node: LevelFields) -> Bool { node.appliedParams != nil }

func setApplicationAppliedParams(_ node: OpApplNode) {
  let `operator` = node.`operator`
  var parts: [LevelFields] = node.ranges.map { $0.fields }
  for (index, operand) in node.operands.enumerated() {
    guard let operand else { continue }
    let applied: Bool
    switch `operator` {
    case .opDef(let definition): applied = isApplied(.opDef(definition), index)
    case .thmOrAssumpDef(let definition): applied = isApplied(.thmOrAssumpDef(definition), index)
    default: applied = false
    }
    if !isAnyDef(`operator`) || applied {
      parts.append(operand.fields)
    }
  }
  if !parts.contains(where: hasAppliedParams)
    && !(isAnyDef(`operator`) && (`operator`.fields.map(hasAppliedParams) ?? false))
  {
    node.fields.appliedParams = nil
    return
  }
  let applied = OrderedSet<SymbolNode>()
  if isAnyDef(`operator`) {
    let fields = `operator`.fields!
    var formals: [SymbolNode] = []
    switch `operator` {
    case .opDef(let definition): formals = (definition.params ?? []).map { .formalParam($0) }
    case .thmOrAssumpDef(let definition): formals = definition.params.map { .formalParam($0) }
    default: break
    }
    for param in (fields.appliedParams ?? fields.levelParams) {
      if !formals.contains(param) { applied.add(param) }
    }
  } else if node.fields.levelParams.has(`operator`) {
    applied.add(`operator`)
  }
  for part in parts { addAll(applied, part.appliedParams ?? part.levelParams) }
  for symbol in getBoundSymbols(node) { applied.delete(.formalParam(symbol)) }
  node.fields.appliedParams = applied
}

func getSubstitutedAppliedParams(_ node: SubstInNode) -> OrderedSet<SymbolNode>? {
  let body = node.body
  if !hasAppliedParams(body.fields)
    && !node.substs.contains(where: { subst in hasAppliedParams(subst.expr.fields) })
  {
    return nil
  }
  let applied = OrderedSet<SymbolNode>()
  for param in (body.fields.appliedParams ?? body.fields.levelParams) {
    if getSubstitute(param, node.substs) == nil { applied.add(param) }
  }
  for subst in node.substs {
    if isAppliedIn(body.fields, .opDecl(subst.op)) {
      addAll(applied, subst.expr.fields.appliedParams ?? subst.expr.fields.levelParams)
    }
  }
  return applied
}

func isClosedOperator(_ `operator`: SymbolNode) -> Bool {
  if case .formalParam = `operator` { return true }
  if case .opDecl = `operator` { return true }
  if case .opDef(let node) = `operator`, node.defKind == .builtIn { return true }
  return false
}

func isClosed(_ node: LevelNode) -> Bool {
  switch node {
  case .numeral, .string, .decimal, .at:
    return true
  case .label(let label):
    return isClosed(label.body)
  case .opArg(let opArg):
    return isClosedOperator(opArg.op)
  case .opAppl(let application):
    return isClosedOperator(application.`operator`)
      && application.operands.allSatisfy { operand in
        operand.map { isClosed($0.asLevelNode) } ?? true
      }
      && application.ranges.allSatisfy { range in isClosed(range.asLevelNode) }
  default:
    return false
  }
}

func setSectionAppliedParams(_ members: [OpDefNode]) {
  // One entry per parameter: the sets below drop repeats, and a long recursive section has millions of them.
  let allParams = OrderedSet<SymbolNode>()
  for definition in members { addAll(allParams, definition.fields.allParams) }
  for definition in members {
    guard let body = definition.body else { continue }
    let applied =
      isClosed(body.asLevelNode)
      ? body.fields.appliedParams ?? body.fields.levelParams
      : OrderedSet((definition.params ?? []).map { .formalParam($0) } + allParams.items)
    definition.fields.appliedParams = OrderedSet(applied)
  }
}

// Deviation from SANY: tla-ts counts an operator argument's nonLeibnizParams where the receiving operator uses it, which OpArgNode#levelCheck leaves empty, so SANY accepts F(a) == H(LAMBDA b : a') for H(K(_)) == K(1).
func getNonLeibnizParams(_ operand: ExprOrOpArgNode, _ isUsed: Bool) -> OrderedSet<SymbolNode> {
  if case .opArg(let opArg) = operand, isUsed, let fields = opArg.op.fields {
    return fields.nonLeibnizParams
  }
  return operand.fields.nonLeibnizParams
}

func getOpLevelCond(_ definition: AnyDefNode, _ operand: Int, _ other: Int, _ index: Int) -> Bool {
  let opLevelCond: [[[Bool]]]?
  switch definition {
  case .opDef(let node): opLevelCond = node.opLevelCond
  case .thmOrAssumpDef(let node): opLevelCond = node.opLevelCond
  }
  return getItem(getItem(getItem(opLevelCond, operand), other), index) ?? false
}

func getBoundSymbols(_ node: OpApplNode) -> [FormalParamNode] {
  (node.unbounded ?? []) + (node.bounded ?? []).flatMap { $0 }
}

func getSubstitute(_ symbol: SymbolNode, _ substs: [Subst]) -> ExprOrOpArgNode? {
  substs.first(where: { subst in .opDecl(subst.op) == symbol })?.expr
}

func addSubstitutedNonLeibnizParams(_ node: LevelFields, _ body: LevelFields, _ subst: Subst) {
  addAll(
    node.nonLeibnizParams,
    getNonLeibnizParams(subst.expr, isAppliedIn(body, .opDecl(subst.op))))
  if !node.nonLeibnizParams.has(.opDecl(subst.op)) { return }
  node.nonLeibnizParams.delete(.opDecl(subst.op))
  addAll(node.nonLeibnizParams, subst.expr.fields.allParams)
}

// Deviation from SANY: InstanceNode checks only a defined operator for Leibniz, so SANY accepts P(F)!Use for P(G(_)) == INSTANCE Pure WITH Op <- G.
func getSubstitutedLeibnizArgs(_ module: ModuleNode, _ subst: Subst) -> [SanyRequiredLeibnizArg] {
  guard subst.op.arity > 0, case .opArg(let opArg) = subst.expr else { return [] }
  let `operator` = opArg.op
  let origin = (module: module.name, constant: subst.op.name)
  if isParam(`operator`) {
    return (0..<getSymbolArity(`operator`)).map { position in
      SanyRequiredLeibnizArg(
        param: `operator`, position: position, module: origin.module, constant: origin.constant)
    }
  }
  if !isAnyDef(`operator`) { return [] }
  var params: [SymbolNode] = []
  switch `operator` {
  case .opDef(let definition): params = (definition.params ?? []).map { .formalParam($0) }
  case .thmOrAssumpDef(let definition): params = definition.params.map { .formalParam($0) }
  default: break
  }
  let argLevelParams = `operator`.fields!.argLevelParams.entries.map { $0.value }
  return argLevelParams.flatMap { argLevelParam -> [SanyRequiredLeibnizArg] in
    params.contains(argLevelParam.param) && isParam(argLevelParam.op)
      ? [
        SanyRequiredLeibnizArg(
          param: argLevelParam.op, position: argLevelParam.index, module: origin.module,
          constant: origin.constant)
      ]
      : []
  }
}

func getSubstitutedParams(_ param: SymbolNode, _ substs: [Subst], _ isAll: Bool) -> OrderedSet<
  SymbolNode
> {
  guard let substitute = getSubstitute(param, substs) else { return OrderedSet([param]) }
  return isAll ? substitute.fields.allParams : substitute.fields.levelParams
}

func getSubstitutedArgLevelParams(
  _ source: OrderedMap<String, ArgLevelParam>, _ substs: [Subst]
) -> OrderedMap<String, ArgLevelParam> {
  let result = OrderedMap<String, ArgLevelParam>()
  for (key, argLevelParam) in source.entries {
    guard let substitute = getSubstitute(argLevelParam.op, substs) else {
      result.set(key, argLevelParam)
      continue
    }
    guard case .opArg(let opArg) = substitute, isParam(opArg.op) else { continue }
    let `operator` = opArg.op
    for param in getSubstitutedParams(argLevelParam.param, substs, false) {
      addArgLevelParam(result, `operator`, argLevelParam.index, param)
    }
  }
  return result
}

func getSubstitutedLevelConstraints(
  _ body: ConstraintSource,
  _ substs: [Subst],
  _ isConstant: Bool,
  _ iteration: Int,
  _ check: SanyLevelCheck
) -> OrderedMap<SymbolNode, Int> {
  let result = OrderedMap<SymbolNode, Int>()
  for (param, bound) in body.levelConstraints.entries {
    let level: Int
    if isConstant {
      level = bound
    } else if case .opDecl(let opDecl) = param {
      if opDecl.declKind == constantDeclKind {
        level = constantLevel
      } else if opDecl.declKind == variableDeclKind {
        level = variableLevel
      } else {
        level = bound
      }
    } else {
      level = bound
    }
    for substituted in getSubstitutedParams(param, substs, false) {
      putLevelConstraint(result, substituted, level)
    }
  }
  for argLevelParam in body.argLevelParams.entries.map({ $0.value }) {
    guard let substitute = getSubstitute(argLevelParam.op, substs),
      case .opArg(let opArg) = substitute,
      case .opDef(let opDef) = opArg.op
    else { continue }
    _ = checkSanyLevel(.opDef(opDef), iteration, check)
    let level = getMaxLevel(.opDef(opDef), argLevelParam.index)
    for substituted in getSubstitutedParams(argLevelParam.param, substs, false) {
      putLevelConstraint(result, substituted, level)
    }
  }
  return result
}

func getSubstitutedArgLevelConstraints(
  _ body: ConstraintSource,
  _ substs: [Subst],
  _ iteration: Int,
  _ check: SanyLevelCheck
) -> OrderedMap<String, ArgLevelConstraint> {
  let result = OrderedMap<String, ArgLevelConstraint>()
  for constraint in body.argLevelConstraints.entries.map({ $0.value }) {
    guard let substitute = getSubstitute(constraint.param, substs) else {
      putArgLevelConstraint(result, constraint.param, constraint.position, constraint.level)
      continue
    }
    if case .opArg(let opArg) = substitute, isParam(opArg.op) {
      putArgLevelConstraint(result, opArg.op, constraint.position, constraint.level)
    }
  }
  for argLevelParam in body.argLevelParams.entries.map({ $0.value }) {
    guard let paramSubstitute = getSubstitute(argLevelParam.param, substs) else { continue }
    let operatorSubstitute = getSubstitute(argLevelParam.op, substs)
    let `operator`: SymbolNode?
    if let operatorSubstitute {
      if case .opArg(let opArg) = operatorSubstitute {
        `operator` = opArg.op
      } else {
        `operator` = nil
      }
    } else {
      `operator` = argLevelParam.op
    }
    guard let `operator`, isParam(`operator`) else { continue }
    _ = checkSanyLevel(paramSubstitute.asSemanticNode, iteration, check)
    putArgLevelConstraint(result, `operator`, argLevelParam.index, paramSubstitute.fields.level)
  }
  return result
}

func isConstantModule(_ module: ModuleNode, _ check: SanyLevelCheck) -> Bool {
  if getDeclarations(module, variableDeclKind).count > 0 { return false }
  _ = checkSanyModuleLevels(module, check)
  if getOpDefs(module).contains(where: { definition in
    (definition.body?.fields.level ?? 0) != constantLevel
  }) {
    return false
  }
  return module.topLevel.allSatisfy { node in
    if case .theorem = node { return node.fields.level == constantLevel }
    return true
  }
}

func checkDefinitionBody(_ node: AnyDefNode, _ params: [FormalParamNode], _ body: LevelFields) {
  let minMaxLevel = params.map { param -> [Int] in
    var levels: [Int] = []
    var position = 0
    while position < param.arity {
      levels.append(
        body.argLevelConstraints.get(getArgLevelConstraintKey(.formalParam(param), position))?
          .level ?? constantLevel)
      position += 1
    }
    return levels
  }
  let opLevelCond = params.map { param -> [[Bool]] in
    params.map { other -> [Bool] in
      var conditions: [Bool] = []
      var index = 0
      while index < param.arity {
        conditions.append(
          body.argLevelParams.has(getArgLevelKey(.formalParam(param), index, .formalParam(other))))
        index += 1
      }
      return conditions
    }
  }
  switch node {
  case .opDef(let definition):
    definition.minMaxLevel = minMaxLevel
    definition.opLevelCond = opLevelCond
  case .thmOrAssumpDef(let definition):
    definition.minMaxLevel = minMaxLevel
    definition.opLevelCond = opLevelCond
  }
  addAll(node.fields.levelParams, body.levelParams)
  addAll(node.fields.allParams, body.allParams)
  addAll(node.fields.nonLeibnizParams, body.nonLeibnizParams)
  if case .opDef(let definition) = node, definition.recursiveSection >= 0 {
    node.fields.appliedParams = nil
  } else {
    node.fields.appliedParams = body.appliedParams
  }
  for index in 0..<params.count {
    let param = params[index]

    node.fields.levelParams.delete(.formalParam(param))
    node.fields.allParams.delete(.formalParam(param))
    if !node.fields.nonLeibnizParams.has(.formalParam(param)) { continue }
    node.fields.nonLeibnizParams.delete(.formalParam(param))
    switch node {
    case .opDef(let definition):
      if definition.isLeibnizArg != nil { definition.isLeibnizArg![index] = false }
      definition.isLeibniz = false
    case .thmOrAssumpDef(let definition):
      definition.isLeibnizArg[index] = false
      definition.isLeibniz = false
    }
  }
  addRequiredLeibnizArgs(node.fields, body.requiredLeibnizArgs.entries.map { $0.value })
  node.fields.levelConstraints = body.levelConstraints.copy()
  for param in params {
    node.fields.levelConstraints.delete(.formalParam(param))
  }
  node.fields.argLevelConstraints = body.argLevelConstraints.copy()
  for param in params {
    var position = 0
    while position < param.arity {
      node.fields.argLevelConstraints.delete(
        getArgLevelConstraintKey(.formalParam(param), position))
      position += 1
    }
  }
  addArgLevelParams(
    node.fields.argLevelParams,
    body.argLevelParams,
    { argLevelParam in
      !params.contains(where: { param in .formalParam(param) == argLevelParam.op })
        || !params.contains(where: { param in .formalParam(param) == argLevelParam.param })
    })
}
