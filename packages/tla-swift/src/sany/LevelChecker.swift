import Foundation

final class LevelCheck {
  var messages: [SanyMessage]
  var isTlc174: Bool

  init(messages: [SanyMessage] = [], isTlc174: Bool = false) {
    self.messages = messages
    self.isTlc174 = isTlc174
  }
}

private func addError(
  _ check: LevelCheck, _ location: SanyLocation, _ text: String, _ code: String? = nil
) {
  var message = SanyMessage(location: .location(location), text: text, isWarning: false, code: nil)
  if let code = code, !check.isTlc174 { message.code = code }
  addSanyMessage(&check.messages, message)
}

private func addAll<Item>(_ target: inout Set<Item>, _ source: some Sequence<Item>) {
  for item in source { target.insert(item) }
}

private func getArgLevelKey(_ op: SymbolNode, _ index: Int, _ param: SymbolNode) -> String {
  "\(op.id):\(index):\(param.id)"
}

private func addArgLevelParam(
  _ target: inout [String: ArgLevelParam],
  _ op: SymbolNode,
  _ index: Int,
  _ param: SymbolNode
) {
  target[getArgLevelKey(op, index, param)] = ArgLevelParam(op: op, index: index, param: param)
}

private func addArgLevelParams(
  _ target: inout [String: ArgLevelParam],
  _ source: [String: ArgLevelParam],
  _ isIncluded: (ArgLevelParam) -> Bool = { _ in true }
) {
  for (key, argLevelParam) in source {
    if isIncluded(argLevelParam) { target[key] = argLevelParam }
  }
}

private func putLevelConstraint(
  _ target: inout [SymbolNode: Int], _ param: SymbolNode, _ level: Int
) {
  target[param] = min(level, target[param] ?? TEMPORAL_LEVEL)
}

private func putLevelConstraints(
  _ target: inout [SymbolNode: Int],
  _ source: [SymbolNode: Int],
  _ isIncluded: (SymbolNode) -> Bool = { _ in true }
) {
  for (param, level) in source {
    if isIncluded(param) { putLevelConstraint(&target, param, level) }
  }
}

private func getArgLevelConstraintKey(_ param: SymbolNode, _ position: Int) -> String {
  "\(param.id):\(position)"
}

private func putArgLevelConstraint(
  _ target: inout [String: ArgLevelConstraint],
  _ param: SymbolNode,
  _ position: Int,
  _ level: Int
) {
  let key = getArgLevelConstraintKey(param, position)
  let old = target[key]?.level ?? CONSTANT_LEVEL
  target[key] = ArgLevelConstraint(param: param, position: position, level: max(level, old))
}

private func putArgLevelConstraints(
  _ target: inout [String: ArgLevelConstraint],
  _ source: [String: ArgLevelConstraint],
  _ isIncluded: (ArgLevelConstraint) -> Bool = { _ in true }
) {
  for constraint in source.values {
    if isIncluded(constraint) {
      putArgLevelConstraint(&target, constraint.param, constraint.position, constraint.level)
    }
  }
}

private func addRequiredLeibnizArgs(_ node: LevelFields, _ args: [RequiredLeibnizArg]) {
  var required: [String: RequiredLeibnizArg]?
  for argument in args {
    let key = getArgLevelConstraintKey(argument.param, argument.position)
    if (required ?? node.requiredLeibnizArgs)[key] != nil { continue }
    if required == nil { required = node.requiredLeibnizArgs }
    required?[key] = argument
  }
  if let required { node.requiredLeibnizArgs = required }
}

private func shareLevels(_ node: LevelFields, _ source: LevelFields) {
  node.levelParams = source.levelParams
  node.allParams = source.allParams
  node.appliedParams = source.appliedParams
  node.requiredLeibnizArgs = source.requiredLeibnizArgs
  node.levelConstraints = source.levelConstraints
  node.argLevelConstraints = source.argLevelConstraints
  node.argLevelParams = source.argLevelParams
}

private func mergeLevels(_ node: LevelFields, _ part: LevelFields) {
  addAll(&node.levelParams, part.levelParams)
  addAll(&node.allParams, part.allParams)
  putLevelConstraints(&node.levelConstraints, part.levelConstraints)
  putArgLevelConstraints(&node.argLevelConstraints, part.argLevelConstraints)
  addArgLevelParams(&node.argLevelParams, part.argLevelParams)
}

private func isOccurring(_ argLevelParam: ArgLevelParam, _ symbols: [SymbolNode]) -> Bool {
  symbols.contains(argLevelParam.op) || symbols.contains(argLevelParam.param)
}

private func isParam(_ symbol: SymbolNode) -> Bool {
  switch symbol {
  case .opDecl, .formalParam: return true
  default: return false
  }
}

private func asAnyDef(_ symbol: SymbolNode) -> AnyDefNode? {
  switch symbol {
  case .opDef(let node): return .opDef(node)
  case .thmOrAssumpDef(let node): return .thmOrAssumpDef(node)
  default: return nil
  }
}

private func isLevelNode(_ node: SemanticNode) -> Bool {
  if case .symbol(.module) = node { return false }
  return true
}

private func getIndex(_ definition: AnyDefNode, _ index: Int) -> Int {
  if case .opDef(let node) = definition, node.arity < 0 { return 0 }
  return index
}

private func getWeight(_ definition: AnyDefNode, _ index: Int) -> Int {
  let weights = definition.weights
  let i = getIndex(definition, index)
  return i < weights.count ? weights[i] : 0
}

private func getMaxLevel(_ definition: AnyDefNode, _ index: Int) -> Int {
  let maxLevels = definition.maxLevels
  let i = getIndex(definition, index)
  return i < maxLevels.count ? maxLevels[i] : TEMPORAL_LEVEL
}

private func getMinMaxLevel(_ definition: AnyDefNode, _ operand: Int, _ position: Int) -> Int {
  guard let levels = definition.minMaxLevel, operand < levels.count else { return CONSTANT_LEVEL }
  guard position < levels[operand].count else { return CONSTANT_LEVEL }
  return levels[operand][position]
}

private func isLeibnizArgument(_ definition: AnyDefNode, _ index: Int) -> Bool {
  if case .opDef(let node) = definition {
    let i = getIndex(definition, index)
    if let flags = node.isLeibnizArg, i < flags.count { return flags[i] }
    return true
  }
  if case .thmOrAssumpDef(let node) = definition {
    return index < node.isLeibnizArg.count ? node.isLeibnizArg[index] : true
  }
  return true
}

private func isApplied(_ definition: AnyDefNode, _ index: Int) -> Bool {
  let params = definition.params
  let i = getIndex(definition, index)
  let param: FormalParamNode? =
    params.flatMap { $0.indices.contains(i) ? $0[i] : nil }
  let appliedParams = definition.fields.appliedParams
  if param == nil || appliedParams == nil { return getWeight(definition, index) == 1 }
  return appliedParams!.contains(.formalParam(param!))
}

private func isAppliedIn(_ node: LevelFields, _ param: SymbolNode) -> Bool {
  (node.appliedParams ?? node.levelParams).contains(param)
}

private func hasAppliedParams(_ node: LevelFields) -> Bool {
  node.appliedParams != nil
}

private func getBoundSymbols(_ node: OpApplNode) -> [SymbolNode] {
  let unbounded = (node.unbounded ?? []).map(SymbolNode.formalParam)
  let bounded = (node.bounded ?? []).flatMap { $0 }.map(SymbolNode.formalParam)
  return unbounded + bounded
}

private func getSubstitute(_ symbol: SymbolNode, _ substs: [Subst]) -> ExprOrOpArgNode? {
  substs.first { .opDecl($0.op) == symbol }?.expr
}

private func fields(_ node: ExprNode) -> LevelFields {
  switch node {
  case .opAppl(let node): return node
  case .numeral(let node): return node
  case .string(let node): return node
  case .decimal(let node): return node
  case .letIn(let node): return node
  case .label(let node): return node
  case .at(let node): return node
  case .substIn(let node): return node
  }
}

private func fields(_ node: ExprOrOpArgNode) -> LevelFields {
  switch node {
  case .expr(let node): return fields(node)
  case .opArg(let node): return node
  }
}

private func fields(_ node: LevelNode) -> LevelFields {
  switch node {
  case .expr(let node): return fields(node)
  case .assumeProve(let node): return node
  case .newSymb(let node): return node
  }
}

private func fields(_ node: AnyDefNode) -> LevelFields {
  node.fields
}

private func fields(_ node: SymbolNode) -> LevelFields? {
  switch node {
  case .formalParam(let node): return node
  case .opDecl(let node): return node
  case .opDef(let node): return node
  case .thmOrAssumpDef(let node): return node
  case .module: return nil
  }
}

private func fields(_ node: TopLevelNode) -> LevelFields {
  switch node {
  case .instance(let node): return node
  case .assume(let node): return node
  case .theorem(let node): return node
  case .useOrHide(let node): return node
  }
}

private func fields(_ node: ProofNode) -> LevelFields {
  switch node {
  case .leafProof(let node): return node
  case .nonLeafProof(let node): return node
  }
}

private func fields(_ node: FactNode) -> LevelFields? {
  switch node {
  case .levelNode(let node): return fields(node)
  case .module: return nil
  case .opDef(let node): return node
  }
}

private func fields(_ node: SemanticNode) -> LevelFields? {
  switch node {
  case .symbol(let node): return fields(node)
  case .levelNode(let node): return fields(node)
  case .topLevel(let node): return fields(node)
  case .proofPart(let node):
    switch node {
    case .proof(let node): return fields(node)
    case .defStep(let node): return node
    }
  }
}

private func location(of node: ExprNode) -> SanyLocation {
  switch node {
  case .opAppl(let node): return node.location
  case .numeral(let node): return node.location
  case .string(let node): return node.location
  case .decimal(let node): return node.location
  case .letIn(let node): return node.location
  case .label(let node): return node.location
  case .at(let node): return node.location
  case .substIn(let node): return node.location
  }
}

private func location(of node: ExprOrOpArgNode) -> SanyLocation {
  switch node {
  case .expr(let node): return location(of: node)
  case .opArg(let node): return node.location
  }
}

private func semanticNode(_ step: ProofStepNode) -> SemanticNode {
  switch step {
  case .theorem(let node): return .topLevel(.theorem(node))
  case .defStep(let node): return .proofPart(.defStep(node))
  case .useOrHide(let node): return .topLevel(.useOrHide(node))
  case .instance(let node): return .topLevel(.instance(node))
  }
}

private func semanticNode(_ fact: FactNode) -> SemanticNode {
  switch fact {
  case .levelNode(let node): return .levelNode(node)
  case .module(let node): return .symbol(.module(node))
  case .opDef(let node): return .symbol(.opDef(node))
  }
}

private func getNonLeibnizParams(_ operand: ExprOrOpArgNode, _ isUsed: Bool) -> Set<SymbolNode> {
  if case .opArg(let opArg) = operand, isUsed, let fields = fields(opArg.op) {
    return fields.nonLeibnizParams
  }
  return fields(operand).nonLeibnizParams
}

private func getOpLevelCond(
  _ definition: AnyDefNode, _ operand: Int, _ other: Int, _ index: Int
) -> Bool {
  guard let cond = definition.opLevelCond, operand < cond.count else { return false }
  guard other < cond[operand].count else { return false }
  guard index < cond[operand][other].count else { return false }
  return cond[operand][other][index]
}

private func getSubstitutedParams(
  _ param: SymbolNode, _ substs: [Subst], _ isAll: Bool
) -> Set<SymbolNode> {
  guard let substitute = getSubstitute(param, substs) else { return [param] }
  let substituteFields = fields(substitute)
  return isAll ? substituteFields.allParams : substituteFields.levelParams
}

private func getSubstitutedArgLevelParams(
  _ source: [String: ArgLevelParam], _ substs: [Subst]
) -> [String: ArgLevelParam] {
  var result: [String: ArgLevelParam] = [:]
  for (key, argLevelParam) in source {
    guard let substitute = getSubstitute(argLevelParam.op, substs) else {
      result[key] = argLevelParam
      continue
    }
    guard case .opArg(let opArg) = substitute, isParam(opArg.op) else { continue }
    let operatorSymbol = opArg.op
    for param in getSubstitutedParams(argLevelParam.param, substs, false) {
      addArgLevelParam(&result, operatorSymbol, argLevelParam.index, param)
    }
  }
  return result
}

private protocol ConstraintSource {
  var levelConstraints: [SymbolNode: Int] { get }
  var argLevelConstraints: [String: ArgLevelConstraint] { get }
  var argLevelParams: [String: ArgLevelParam] { get }
}

extension LevelFields: ConstraintSource {}
extension ModuleNode: ConstraintSource {}

private func getSubstitutedLevelConstraints(
  _ body: ConstraintSource,
  _ substs: [Subst],
  _ isConstant: Bool,
  _ iteration: Int,
  _ check: LevelCheck
) -> [SymbolNode: Int] {
  var result: [SymbolNode: Int] = [:]
  for (param, bound) in body.levelConstraints {
    let level: Int
    if isConstant {
      level = bound
    } else if case .opDecl(let decl) = param {
      if decl.declKind == CONSTANT_DECL_KIND {
        level = CONSTANT_LEVEL
      } else if decl.declKind == VARIABLE_DECL_KIND {
        level = VARIABLE_LEVEL
      } else {
        level = bound
      }
    } else {
      level = bound
    }
    for substituted in getSubstitutedParams(param, substs, false) {
      putLevelConstraint(&result, substituted, level)
    }
  }
  for argLevelParam in body.argLevelParams.values {
    guard let substitute = getSubstitute(argLevelParam.op, substs),
      case .opArg(let opArg) = substitute,
      case .opDef(let opDef) = opArg.op
    else { continue }
    _ = checkLevel(.symbol(.opDef(opDef)), iteration, check)
    let level = getMaxLevel(.opDef(opDef), argLevelParam.index)
    for substituted in getSubstitutedParams(argLevelParam.param, substs, false) {
      putLevelConstraint(&result, substituted, level)
    }
  }
  return result
}

private func getSubstitutedArgLevelConstraints(
  _ body: ConstraintSource,
  _ substs: [Subst],
  _ iteration: Int,
  _ check: LevelCheck
) -> [String: ArgLevelConstraint] {
  var result: [String: ArgLevelConstraint] = [:]
  for constraint in body.argLevelConstraints.values {
    if let substitute = getSubstitute(constraint.param, substs) {
      if case .opArg(let opArg) = substitute, isParam(opArg.op) {
        putArgLevelConstraint(&result, opArg.op, constraint.position, constraint.level)
      }
    } else {
      putArgLevelConstraint(&result, constraint.param, constraint.position, constraint.level)
    }
  }
  for argLevelParam in body.argLevelParams.values {
    guard let paramSubstitute = getSubstitute(argLevelParam.param, substs) else { continue }
    let operatorSubstitute = getSubstitute(argLevelParam.op, substs)
    let operatorSymbol: SymbolNode?
    if operatorSubstitute == nil {
      operatorSymbol = argLevelParam.op
    } else if case .opArg(let opArg) = operatorSubstitute! {
      operatorSymbol = opArg.op
    } else {
      operatorSymbol = nil
    }
    guard let operatorSymbol, isParam(operatorSymbol) else { continue }
    _ = checkLevel(.levelNode(.expr(paramSubstitute)), iteration, check)
    putArgLevelConstraint(
      &result, operatorSymbol, argLevelParam.index, fields(paramSubstitute).level)
  }
  return result
}

private func isConstantModule(_ module: ModuleNode, _ check: LevelCheck) -> Bool {
  if getDeclarations(module, VARIABLE_DECL_KIND).count > 0 { return false }
  _ = checkModuleLevels(module, check)
  if getOpDefs(module).contains(where: { ($0.body.map { fields($0).level } ?? 0) != CONSTANT_LEVEL })
  {
    return false
  }
  return module.topLevel.allSatisfy { node in
    if case .theorem(let theorem) = node { return theorem.level == CONSTANT_LEVEL }
    return true
  }
}

private func setApplicationAppliedParams(_ node: OpApplNode) {
  let operatorSymbol = node.operator
  var parts: [LevelFields] = node.ranges.map(fields)
  for (index, operand) in node.operands.enumerated() {
    if let operand = operand,
      asAnyDef(operatorSymbol) == nil || isApplied(asAnyDef(operatorSymbol)!, index)
    {
      parts.append(fields(operand))
    }
  }
  let operatorDef = asAnyDef(operatorSymbol)
  if !parts.contains(where: hasAppliedParams)
    && !(operatorDef != nil && hasAppliedParams(fields(operatorDef!)))
  {
    node.appliedParams = nil
    return
  }
  var applied = Set<SymbolNode>()
  if let operatorDef {
    let formals = (operatorDef.params ?? []).map(SymbolNode.formalParam)
    let operatorFields = fields(operatorDef)
    for param in operatorFields.appliedParams ?? operatorFields.levelParams {
      if !formals.contains(param) { applied.insert(param) }
    }
  } else if node.levelParams.contains(operatorSymbol) {
    applied.insert(operatorSymbol)
  }
  for part in parts { addAll(&applied, part.appliedParams ?? part.levelParams) }
  for symbol in getBoundSymbols(node) { applied.remove(symbol) }
  node.appliedParams = applied
}

private func getSubstitutedAppliedParams(_ node: SubstInNode) -> Set<SymbolNode>? {
  let body = node.body
  let bodyFields = fields(body)
  if !hasAppliedParams(bodyFields) && !node.substs.contains(where: { hasAppliedParams(fields($0.expr)) })
  {
    return nil
  }
  var applied = Set<SymbolNode>()
  for param in bodyFields.appliedParams ?? bodyFields.levelParams {
    if getSubstitute(param, node.substs) == nil { applied.insert(param) }
  }
  for subst in node.substs {
    if isAppliedIn(bodyFields, .opDecl(subst.op)) {
      let exprFields = fields(subst.expr)
      addAll(&applied, exprFields.appliedParams ?? exprFields.levelParams)
    }
  }
  return applied
}

private func isClosedOperator(_ operatorSymbol: SymbolNode) -> Bool {
  switch operatorSymbol {
  case .formalParam, .opDecl:
    return true
  case .opDef(let node):
    return node.defKind == .builtIn
  default:
    return false
  }
}

private func isClosedExpr(_ node: ExprNode) -> Bool {
  switch node {
  case .numeral, .string, .decimal, .at:
    return true
  case .label(let node):
    return isClosedLevel(node.body)
  case .opAppl(let node):
    return isClosedOperator(node.operator)
      && node.operands.allSatisfy { $0 == nil || isClosed($0!) }
      && node.ranges.allSatisfy { isClosedExpr($0) }
  default:
    return false
  }
}

private func isClosed(_ node: ExprOrOpArgNode) -> Bool {
  switch node {
  case .expr(let node): return isClosedExpr(node)
  case .opArg(let node): return isClosedOperator(node.op)
  }
}

private func isClosedLevel(_ node: LevelNode) -> Bool {
  switch node {
  case .expr(let node): return isClosed(node)
  default: return false
  }
}

private func setSectionAppliedParams(_ members: [OpDefNode]) {
  var allParams = Set<SymbolNode>()
  for member in members { allParams.formUnion(member.allParams) }
  for definition in members {
    guard let body = definition.body else { continue }
    if isClosedExpr(body) {
      let bodyFields = fields(body)
      definition.appliedParams = bodyFields.appliedParams ?? bodyFields.levelParams
    } else {
      let params = (definition.params ?? []).map(SymbolNode.formalParam)
      if params.isEmpty {
        definition.appliedParams = allParams
      } else {
        definition.appliedParams = allParams.union(params)
      }
    }
  }
}

private func addSubstitutedNonLeibnizParams(
  _ node: LevelFields, _ body: LevelFields, _ subst: Subst
) {
  addAll(
    &node.nonLeibnizParams,
    getNonLeibnizParams(subst.expr, isAppliedIn(body, .opDecl(subst.op))))
  if !node.nonLeibnizParams.contains(.opDecl(subst.op)) { return }
  node.nonLeibnizParams.remove(.opDecl(subst.op))
  addAll(&node.nonLeibnizParams, fields(subst.expr).allParams)
}

private func getSubstitutedLeibnizArgs(_ module: ModuleNode, _ subst: Subst) -> [RequiredLeibnizArg] {
  if subst.op.arity <= 0 { return [] }
  guard case .opArg(let opArg) = subst.expr else { return [] }
  let operatorSymbol = opArg.op
  let origin = (module: module.name, constant: subst.op.name)
  if isParam(operatorSymbol) {
    return (0..<getSymbolArity(operatorSymbol)).map { position in
      RequiredLeibnizArg(
        param: operatorSymbol, position: position, module: origin.module,
        constant: origin.constant)
    }
  }
  guard let operatorDef = asAnyDef(operatorSymbol) else { return [] }
  let params = (operatorDef.params ?? []).map(SymbolNode.formalParam)
  var result: [RequiredLeibnizArg] = []
  for argLevelParam in fields(operatorDef).argLevelParams.values {
    if params.contains(argLevelParam.param) && isParam(argLevelParam.op) {
      result.append(
        RequiredLeibnizArg(
          param: argLevelParam.op, position: argLevelParam.index, module: origin.module,
          constant: origin.constant))
    }
  }
  return result
}

private func checkDefinitionBody(
  _ node: AnyDefNode, _ params: [FormalParamNode], _ body: LevelFields
) {
  var definition = node
  definition.minMaxLevel = params.map { param in
    (0..<param.arity).map { position in
      body.argLevelConstraints[getArgLevelConstraintKey(.formalParam(param), position)]?.level
        ?? CONSTANT_LEVEL
    }
  }
  definition.opLevelCond = params.map { param in
    params.map { other in
      (0..<param.arity).map { index in
        body.argLevelParams[getArgLevelKey(.formalParam(param), index, .formalParam(other))] != nil
      }
    }
  }
  let nodeFields = fields(node)
  addAll(&nodeFields.levelParams, body.levelParams)
  addAll(&nodeFields.allParams, body.allParams)
  addAll(&nodeFields.nonLeibnizParams, body.nonLeibnizParams)
  if case .opDef(let opDef) = node, opDef.recursiveSection >= 0 {
    nodeFields.appliedParams = nil
  } else {
    nodeFields.appliedParams = body.appliedParams
  }
  for (index, param) in params.enumerated() {
    let paramSymbol = SymbolNode.formalParam(param)
    nodeFields.levelParams.remove(paramSymbol)
    nodeFields.allParams.remove(paramSymbol)
    if !nodeFields.nonLeibnizParams.contains(paramSymbol) { continue }
    nodeFields.nonLeibnizParams.remove(paramSymbol)
    if case .opDef(let opDef) = node {
      if opDef.isLeibnizArg != nil {
        if index < opDef.isLeibnizArg!.count { opDef.isLeibnizArg![index] = false }
      }
    } else if case .thmOrAssumpDef(let thm) = node {
      if index < thm.isLeibnizArg.count { thm.isLeibnizArg[index] = false }
    }
    definition.isLeibniz = false
  }
  addRequiredLeibnizArgs(nodeFields, Array(body.requiredLeibnizArgs.values))
  nodeFields.levelConstraints = body.levelConstraints
  for param in params {
    nodeFields.levelConstraints.removeValue(forKey: .formalParam(param))
  }
  nodeFields.argLevelConstraints = body.argLevelConstraints
  for param in params {
    for position in 0..<param.arity {
      nodeFields.argLevelConstraints.removeValue(
        forKey: getArgLevelConstraintKey(.formalParam(param), position))
    }
  }
  let paramSymbols = Set(params.map(SymbolNode.formalParam))
  addArgLevelParams(
    &nodeFields.argLevelParams,
    body.argLevelParams,
    { argLevelParam in
      !paramSymbols.contains(argLevelParam.op) || !paramSymbols.contains(argLevelParam.param)
    })
}

private func checkArguments(
  _ node: OpApplNode,
  _ operatorDef: AnyDefNode,
  _ isOperatorCorrect: Bool,
  _ iteration: Int,
  _ check: LevelCheck
) {
  let operatorName = operatorDef.name
  for (index, operand) in node.operands.enumerated() {
    guard let operand = operand else { continue }
    if fields(operand).level > getMaxLevel(operatorDef, index) {
      if isOperatorCorrect && checkLevel(.levelNode(.expr(operand)), iteration, check) {
        addError(
          check,
          node.location,
          "Level error in applying operator \(operatorName):\nThe level of argument \(index + 1) exceeds the maximum level allowed by the operator."
        )
      }
      node.levelCorrect = false
    }
    guard case .opArg(let opArg) = operand, let argument = asAnyDef(opArg.op) else { continue }
    _ = checkLevel(.symbol(opArg.op), iteration, check)
    let arity = getSymbolArity(opArg.op)
    for position in 0..<arity {
      let minimum = getMinMaxLevel(operatorDef, index, position)
      if getMaxLevel(argument, position) >= minimum { continue }
      if isOperatorCorrect && checkLevel(.levelNode(.expr(operand)), iteration, check) {
        addError(
          check,
          node.location,
          "Level error in applying operator \(operatorName):\nThe permitted level of argument \(position + 1) of the operator argument \(index + 1) \nmust be at least \(minimum)."
        )
      }
      node.levelCorrect = false
    }
    for (otherIndex, other) in node.operands.enumerated() {
      for position in 0..<arity {
        if other == nil || !getOpLevelCond(operatorDef, index, otherIndex, position)
          || fields(other!).level <= getMaxLevel(argument, position)
        {
          continue
        }
        if checkLevel(.levelNode(.expr(operand)), iteration, check)
          && checkLevel(.levelNode(.expr(other!)), iteration, check)
        {
          addError(
            check,
            node.location,
            "Level error in applying operator \(operatorName):\nThe level of argument \(otherIndex + 1) exceeds the maximum level allowed by the operator.",
            "HIGHER_ORDER_OPERATOR_COPARAMETER_LEVEL_CONSTRAINTS_EXCEEDED"
          )
        }
        node.levelCorrect = false
      }
    }
  }
  for (index, range) in node.ranges.enumerated() {
    let isRangeCorrect = checkLevel(.levelNode(.expr(.expr(range))), iteration, check)
    if fields(range).level <= ACTION_LEVEL { continue }
    if isRangeCorrect {
      let boundLocation: SanyMessageLocation
      if index < (node.bounded?.count ?? 0), let first = node.bounded?[index].first,
        let location = first.location
      {
        boundLocation = .location(location)
      } else {
        boundLocation = .unknown
      }
      addError(
        check,
        node.location,
        "Level error in applying operator \(operatorName):\nThe level of the range for the bounded variable \(formatSanyLocation(boundLocation)) \nexceeds the maximum level allowed by the operator."
      )
    }
    node.levelCorrect = false
  }
}

@_optimize(none)
private func constrainArguments(
  _ node: OpApplNode,
  _ operatorDef: AnyDefNode,
  _ boundSymbols: Set<SymbolNode>,
  _ iteration: Int,
  _ check: LevelCheck
) {
  let params = operatorDef.params ?? []
  let getArgument: (SymbolNode) -> ExprOrOpArgNode? = { symbol in
    var result: ExprOrOpArgNode?
    for (index, operand) in node.operands.enumerated() {
      if index < params.count && SymbolNode.formalParam(params[index]) == symbol {
        result = operand
        break
      }
    }
    return result
  }
  putLevelConstraints(&node.levelConstraints, fields(operatorDef).levelConstraints)
  for operand in node.operands {
    guard let operand = operand else { continue }
    putLevelConstraints(&node.levelConstraints, fields(operand).levelConstraints) { param in
      !boundSymbols.contains(param)
    }
  }
  for range in node.ranges {
    putLevelConstraints(&node.levelConstraints, fields(range).levelConstraints)
  }
  for (index, operand) in node.operands.enumerated() {
    let level = getMaxLevel(operatorDef, index)
    if let operand {
      for param in fields(operand).levelParams {
        putLevelConstraint(&node.levelConstraints, param, level)
      }
    }
  }
  for (index, operand) in node.operands.enumerated() {
    guard let operand, case .opArg(let opArg) = operand, let argument = asAnyDef(opArg.op) else {
      continue
    }
    _ = checkLevel(.symbol(opArg.op), iteration, check)
    let arity = getSymbolArity(opArg.op)
    for (otherIndex, other) in node.operands.enumerated() {
      for position in 0..<arity {
        if !getOpLevelCond(operatorDef, index, otherIndex, position) { continue }
        let level = getMaxLevel(argument, position)
        if let other {
          for param in fields(other).levelParams {
            putLevelConstraint(&node.levelConstraints, param, level)
          }
        }
        if !argument.isLeibniz && !isLeibnizArgument(argument, position) && other != nil {
          addAll(&node.nonLeibnizParams, fields(other!).allParams)
        }
      }
    }
  }
  for argLevelParam in fields(operatorDef).argLevelParams.values {
    let argument = getArgument(argLevelParam.op)
    guard let argument, case .opArg(let opArg) = argument, let argumentDef = asAnyDef(opArg.op)
    else { continue }
    _ = checkLevel(.symbol(opArg.op), iteration, check)
    putLevelConstraint(
      &node.levelConstraints,
      argLevelParam.param,
      getMaxLevel(argumentDef, argLevelParam.index))
  }
  putArgLevelConstraints(&node.argLevelConstraints, fields(operatorDef).argLevelConstraints)
  for operand in node.operands {
    if let operand {
      putArgLevelConstraints(&node.argLevelConstraints, fields(operand).argLevelConstraints)
    }
  }
  for range in node.ranges {
    putArgLevelConstraints(&node.argLevelConstraints, fields(range).argLevelConstraints)
  }
  for (index, operand) in node.operands.enumerated() {
    guard let operand, case .opArg(let opArg) = operand, isParam(opArg.op) else { continue }
    let argument = opArg.op
    let arity = getSymbolArity(argument)
    for position in 0..<arity {
      putArgLevelConstraint(
        &node.argLevelConstraints,
        argument,
        position,
        getMinMaxLevel(operatorDef, index, position))
    }
    for (otherIndex, other) in node.operands.enumerated() {
      for position in 0..<arity {
        if other == nil || !getOpLevelCond(operatorDef, index, otherIndex, position) { continue }
        putArgLevelConstraint(
          &node.argLevelConstraints, argument, position, fields(other!).level)
      }
    }
  }
  for argLevelParam in fields(operatorDef).argLevelParams.values {
    let argument = getArgument(argLevelParam.param)
    if argument == nil { continue }
    _ = checkLevel(.levelNode(.expr(argument!)), iteration, check)
    putArgLevelConstraint(
      &node.argLevelConstraints,
      argLevelParam.op,
      argLevelParam.index,
      fields(argument!).level)
  }
  for operand in node.operands {
    guard let operand = operand else { continue }
    addArgLevelParams(
      &node.argLevelParams,
      fields(operand).argLevelParams,
      { argLevelParam in !boundSymbols.contains(argLevelParam.param) })
  }
  for range in node.ranges {
    addArgLevelParams(&node.argLevelParams, fields(range).argLevelParams)
  }
  for (key, argLevelParam) in fields(operatorDef).argLevelParams {
    let argument = getArgument(argLevelParam.op)
    if argument == nil {
      let paramArgument = getArgument(argLevelParam.param)
      if paramArgument == nil {
        node.argLevelParams[key] = argLevelParam
      } else {
        _ = checkLevel(.levelNode(.expr(paramArgument!)), iteration, check)
        for param in fields(paramArgument!).levelParams {
          addArgLevelParam(&node.argLevelParams, argLevelParam.op, argLevelParam.index, param)
        }
      }
      continue
    }
    if case .opArg(let opArg) = argument!, isParam(opArg.op) {
      addArgLevelParam(&node.argLevelParams, opArg.op, argLevelParam.index, argLevelParam.param)
    }
  }
  for (index, operand) in node.operands.enumerated() {
    guard let operand, case .opArg(let opArg) = operand, isParam(opArg.op) else { continue }
    let argument = opArg.op
    let arity = getSymbolArity(argument)
    for (otherIndex, other) in node.operands.enumerated() {
      for position in 0..<arity {
        if other == nil || !getOpLevelCond(operatorDef, index, otherIndex, position) { continue }
        for param in fields(other!).levelParams {
          addArgLevelParam(&node.argLevelParams, argument, position, param)
        }
      }
    }
  }
}

@_optimize(none)
private func requireLeibnizArgs(
  _ node: OpApplNode, _ operatorDef: AnyDefNode, _ check: LevelCheck
) {
  let params = (operatorDef.params ?? []).map(SymbolNode.formalParam)
  for required in fields(operatorDef).requiredLeibnizArgs.values {
    guard let index = params.firstIndex(of: required.param) else {
      addRequiredLeibnizArgs(node, [required])
      continue
    }
    guard index < node.operands.count, let operand = node.operands[index],
      case .opArg(let opArg) = operand
    else { continue }
    let argument = opArg.op
    if isParam(argument) {
      var next = required
      next.param = argument
      addRequiredLeibnizArgs(node, [next])
      continue
    }
    guard let argumentDef = asAnyDef(argument) else { continue }
    if !isLeibnizArgument(argumentDef, required.position) {
      addError(
        check,
        node.location,
        "Error in instantiating module '\(required.module)':\n A non-Leibniz operator substituted for '\(required.constant)'."
      )
      continue
    }
    let params = argumentDef.params ?? []
    let param: SymbolNode? =
      required.position < params.count ? .formalParam(params[required.position]) : nil
    for argLevelParam in fields(argumentDef).argLevelParams.values {
      if argLevelParam.param != param || !isParam(argLevelParam.op) { continue }
      var next = required
      next.param = argLevelParam.op
      next.position = argLevelParam.index
      addRequiredLeibnizArgs(node, [next])
    }
  }
  for operand in node.operands {
    if let operand {
      addRequiredLeibnizArgs(node, Array(fields(operand).requiredLeibnizArgs.values))
    }
  }
  for range in node.ranges {
    addRequiredLeibnizArgs(node, Array(fields(range).requiredLeibnizArgs.values))
  }
}

private let LOGICAL_OPERATOR_NAMES: [String: String] = [
  "\\land": "\\land",
  "\\lor": "\\lor",
  "=>": "=>",
  "\\equiv": "\\equiv",
  "$ConjList": "Conjunction list",
  "$DisjList": "Disjunction list",
]

private func checkTemporalApplication(_ node: OpApplNode, _ check: LevelCheck) {
  let addTemporalError: (SanyLocation, String) -> Void = { location, text in
    addError(check, location, text)
    if !check.isTlc174 { node.levelCorrect = false }
  }
  let name = node.operator.name
  let first = node.operands.first ?? nil
  let second = node.operands.count > 1 ? node.operands[1] : nil
  if (name == "[]" || name == "<>"), let first, fields(first).level == ACTION_LEVEL,
    case .expr(.opAppl(let firstAppl)) = first
  {
    let isBoxed = name == "[]"
    if firstAppl.operator.name != (isBoxed ? "$SquareAct" : "$AngleAct") {
      addTemporalError(
        node.location,
        isBoxed
          ? "[] followed by action not of form [A]_v."
          : "<> followed by action not of form <<A>>_v.")
    }
  }
  if name == "~>" || name == "-+->" {
    let firstAction = first.map { fields($0).level == ACTION_LEVEL } ?? false
    let secondAction = second.map { fields($0).level == ACTION_LEVEL } ?? false
    if firstAction || secondAction {
      addTemporalError(
        node.location,
        "Action used where only temporal formula or state predicate allowed.")
    }
  }
  if let logicalName = LOGICAL_OPERATOR_NAMES[name],
    node.operands.contains(where: { $0.map { fields($0).level == TEMPORAL_LEVEL } ?? false }),
    node.operands.contains(where: { $0.map { fields($0).level == ACTION_LEVEL } ?? false })
  {
    addTemporalError(
      node.location,
      "\(logicalName) has both temporal formula and action as arguments.")
  }
  if node.level == TEMPORAL_LEVEL && (name == "$BoundedExists" || name == "$BoundedForall") {
    for range in node.ranges {
      if fields(range).level == ACTION_LEVEL {
        addTemporalError(
          location(of: range), "Action-level bound of quantified temporal formula.")
      }
    }
  }
}

@_optimize(none)
private func checkApplication(
  _ node: OpApplNode, _ iteration: Int, _ check: LevelCheck
) -> Bool {
  if node.levelChecked >= iteration { return node.levelCorrect }
  node.levelChecked = iteration
  node.levelCorrect = true
  let operands = node.operands.compactMap { $0 }
  for operand in operands {
    if !checkLevel(.levelNode(.expr(operand)), iteration, check) { node.levelCorrect = false }
  }
  for range in node.ranges {
    if !checkLevel(.levelNode(.expr(.expr(range))), iteration, check) { node.levelCorrect = false }
  }
  let operatorSymbol = node.operator
  if let operatorDef = asAnyDef(operatorSymbol) {
    let isOperatorCorrect = checkLevel(.symbol(operatorSymbol), iteration, check)
    checkArguments(node, operatorDef, isOperatorCorrect, iteration, check)
    var level = fields(operatorDef).level
    for (index, operand) in node.operands.enumerated() {
      if let operand, getWeight(operatorDef, index) == 1 {
        level = max(level, fields(operand).level)
      }
    }
    node.level = level
    for range in node.ranges {
      node.level = max(node.level, fields(range).level)
    }
    addAll(&node.levelParams, fields(operatorDef).levelParams)
    addAll(&node.allParams, fields(operatorDef).allParams)
    addAll(&node.nonLeibnizParams, fields(operatorDef).nonLeibnizParams)
    for (index, operand) in node.operands.enumerated() {
      guard let operand = operand else { continue }
      if getWeight(operatorDef, index) == 1 {
        addAll(&node.levelParams, fields(operand).levelParams)
      }
      addAll(&node.allParams, fields(operand).allParams)
      addAll(
        &node.nonLeibnizParams,
        getNonLeibnizParams(operand, isApplied(operatorDef, index)))
      if !isLeibnizArgument(operatorDef, index) {
        addAll(&node.nonLeibnizParams, fields(operand).allParams)
      }
    }
    for range in node.ranges {
      addAll(&node.levelParams, fields(range).levelParams)
      addAll(&node.allParams, fields(range).allParams)
      addAll(&node.nonLeibnizParams, fields(range).nonLeibnizParams)
    }
    let boundSymbols = Set(getBoundSymbols(node))
    for symbol in boundSymbols {
      node.levelParams.remove(symbol)
      node.allParams.remove(symbol)
      node.nonLeibnizParams.remove(symbol)
    }
    constrainArguments(node, operatorDef, boundSymbols, iteration, check)
    requireLeibnizArgs(node, operatorDef, check)
  } else {
    _ = checkLevel(.symbol(operatorSymbol), iteration, check)
    var level: Int
    if case .module = operatorSymbol {
      level = 0
    } else {
      level = fields(operatorSymbol)!.level
    }
    for operand in operands {
      level = max(level, fields(operand).level)
    }
    node.level = level
    node.levelParams = [operatorSymbol]
    node.allParams.insert(operatorSymbol)
    for (index, operand) in operands.enumerated() {
      addAll(&node.levelParams, fields(operand).levelParams)
      addAll(&node.allParams, fields(operand).allParams)
      addAll(&node.nonLeibnizParams, fields(operand).nonLeibnizParams)
      addRequiredLeibnizArgs(node, Array(fields(operand).requiredLeibnizArgs.values))
      putLevelConstraints(&node.levelConstraints, fields(operand).levelConstraints)
      putArgLevelConstraint(
        &node.argLevelConstraints, operatorSymbol, index, fields(operand).level)
      putArgLevelConstraints(&node.argLevelConstraints, fields(operand).argLevelConstraints)
      for param in fields(operand).levelParams {
        addArgLevelParam(&node.argLevelParams, operatorSymbol, index, param)
      }
      addArgLevelParams(&node.argLevelParams, fields(operand).argLevelParams)
    }
  }
  setApplicationAppliedParams(node)
  checkTemporalApplication(node, check)
  return node.levelCorrect
}

private func checkDefinition(
  _ node: OpDefNode, _ iteration: Int, _ check: LevelCheck
) -> Bool {
  if node.levelChecked >= iteration || (!node.inRecursiveSection && node.levelChecked > 0) {
    return node.levelCorrect
  }
  node.levelChecked = iteration
  guard let body = node.body else {
    node.levelCorrect =
      node.step == nil || checkLevel(semanticNode(node.step!), iteration, check)
    return node.levelCorrect
  }
  node.levelCorrect = checkLevel(.levelNode(.expr(.expr(body))), iteration, check)
  node.level = max(node.level, fields(body).level)
  let params = node.params ?? []
  for (index, param) in params.enumerated() {
    let bodyFields = fields(body)
    if let bound = bodyFields.levelConstraints[.formalParam(param)] {
      if index < node.maxLevels.count {
        node.maxLevels[index] = min(node.maxLevels[index], bound)
      }
    }
    if bodyFields.levelParams.contains(.formalParam(param)) {
      if index < node.weights.count { node.weights[index] = max(node.weights[index], 1) }
    }
  }
  checkDefinitionBody(.opDef(node), params, fields(body))
  return node.levelCorrect
}

private func checkTheoremDefinition(
  _ node: ThmOrAssumpDefNode, _ iteration: Int, _ check: LevelCheck
) -> Bool {
  if node.levelChecked >= iteration { return node.levelCorrect }
  node.levelChecked = iteration
  node.maxLevels = node.params.map { _ in TEMPORAL_LEVEL }
  node.weights = node.params.map { _ in 0 }
  node.isLeibnizArg = node.params.enumerated().map { $0.offset == node.params.count - 1 }
  if node.params.count > 0 { node.isLeibniz = true }
  node.levelCorrect = checkLevel(.levelNode(node.body), iteration, check)
  let bodyFields = fields(node.body)
  node.level = bodyFields.level
  for (index, param) in node.params.enumerated() {
    if let bound = bodyFields.levelConstraints[.formalParam(param)] {
      if index < node.maxLevels.count { node.maxLevels[index] = bound }
    }
    if bodyFields.levelParams.contains(.formalParam(param)) {
      if index < node.weights.count { node.weights[index] = 1 }
    }
  }
  checkDefinitionBody(.thmOrAssumpDef(node), node.params, bodyFields)
  return node.levelCorrect
}

func checkModuleLevels(_ module: ModuleNode, _ check: LevelCheck) -> Bool {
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
        definition.levelChecked = 1
        definition.maxLevels = definition.maxLevels.map { _ in ACTION_LEVEL }
        definition.weights = definition.weights.map { _ in 1 }
      } else {
        definition.levelChecked = 0
      }
      end += 1
    }
    let members = Array(sections[first..<end])
    var levelParams = Set<SymbolNode>()
    var allParams = Set<SymbolNode>()
    var maxLevel = 0
    for definition in members {
      if definition.inRecursive { definition.levelChecked = 0 }
      _ = checkDefinition(definition, 1, check)
      if !definition.inRecursive { continue }
      for (index, level) in definition.maxLevels.enumerated() {
        if level >= ACTION_LEVEL { continue }
        addError(
          check,
          definition.location,
          "Argument \(index + 1) of recursive operator \(definition.name) is primed")
      }
      maxLevel = max(maxLevel, definition.level)
      addAll(&levelParams, definition.levelParams)
      addAll(&allParams, definition.allParams)
    }
    for definition in members {
      if definition.inRecursive { definition.levelChecked = 2 }
      definition.level = max(definition.level, maxLevel)
      addAll(&definition.levelParams, levelParams)
      addAll(&definition.allParams, allParams)
    }
    for definition in members {
      if definition.inRecursive { definition.levelChecked = 1 }
      _ = checkDefinition(definition, 2, check)
    }
    setSectionAppliedParams(members)
    first = end
  }
  module.levelCorrect = true
  let recordCorrectness: (Bool) -> Void = { isNodeCorrect in
    if !isNodeCorrect { module.levelCorrect = false }
  }
  for inner in module.definitions {
    if case .symbol(.module(let innerModule)) = inner {
      recordCorrectness(checkModuleLevels(innerModule, check))
    }
  }
  let definitions = getOpDefs(module)
  for definition in definitions { recordCorrectness(checkDefinition(definition, 1, check)) }
  for definition in getThmOrAssumpDefs(module) {
    recordCorrectness(checkTheoremDefinition(definition, 1, check))
  }
  for node in module.topLevel { recordCorrectness(checkLevel(.topLevel(node), 1, check)) }
  if !isConstantModule(module, check) {
    for declaration in getDeclarations(module, CONSTANT_DECL_KIND) {
      putLevelConstraint(&module.levelConstraints, .opDecl(declaration), CONSTANT_LEVEL)
    }
  }
  for definition in definitions {
    putLevelConstraints(&module.levelConstraints, definition.levelConstraints)
    putArgLevelConstraints(&module.argLevelConstraints, definition.argLevelConstraints)
    let params = (definition.params ?? []).map(SymbolNode.formalParam)
    addArgLevelParams(
      &module.argLevelParams,
      definition.argLevelParams,
      { argLevelParam in !isOccurring(argLevelParam, params) })
  }
  for node in module.topLevel {
    let nodeFields = fields(node)
    putLevelConstraints(&module.levelConstraints, nodeFields.levelConstraints)
    putArgLevelConstraints(&module.argLevelConstraints, nodeFields.argLevelConstraints)
    addArgLevelParams(&module.argLevelParams, nodeFields.argLevelParams)
  }
  return module.levelCorrect
}

private func checkSubnodes(
  _ node: LevelFields, _ subnodes: [SemanticNode], _ iteration: Int, _ check: LevelCheck
) -> Bool {
  if node.levelChecked >= iteration { return node.levelCorrect }
  node.levelChecked = iteration
  for subnode in subnodes {
    if !isLevelNode(subnode) { continue }
    if case .symbol(.opDef(let definition)) = subnode, definition.defKind == .moduleInstance {
      continue
    }
    node.levelCorrect = checkLevel(subnode, iteration, check) && node.levelCorrect
    let subnodeFields = fields(subnode)!
    node.level = max(node.level, subnodeFields.level)
    mergeLevels(node, subnodeFields)
    addAll(&node.nonLeibnizParams, subnodeFields.nonLeibnizParams)
  }
  return node.levelCorrect
}

private func checkTemporalProof(_ proof: ProofNode?, _ check: LevelCheck) {
  guard let proof, case .nonLeafProof(let nonLeaf) = proof else { return }
  for step in nonLeaf.steps {
    guard case .theorem(let theorem) = step,
      case .expr(.expr(.opAppl(let body))) = theorem.body
    else { continue }
    let name = body.operator.name
    if name == "$Take" || name == "$Witness" || name == "$Have" {
      if body.level != CONSTANT_LEVEL {
        addError(check, body.location, "Non-constant TAKE, WITNESS, or HAVE for temporal goal.")
      }
    } else if name == "$Pfcase" {
      if body.level != CONSTANT_LEVEL {
        addError(check, body.location, "Non-constant CASE for temporal goal.")
      }
      checkTemporalProof(theorem.proof, check)
    } else if name == "$Qed" {
      checkTemporalProof(theorem.proof, check)
    }
  }
}

@_optimize(none)
private func checkInstance(
  _ node: InstanceNode, _ iteration: Int, _ check: LevelCheck
) -> Bool {
  if node.levelChecked >= iteration { return node.levelCorrect }
  node.levelChecked = iteration
  node.levelParams = []
  node.levelCorrect = true
  let module = node.module
  if !checkModuleLevels(module, check) { node.levelCorrect = false }
  for subst in node.substs {
    if !checkLevel(.levelNode(.expr(subst.expr)), iteration, check) { node.levelCorrect = false }
  }
  let isConstant = isConstantModule(module, check)
  for subst in node.substs {
    if !isConstant && fields(subst.expr).level > subst.op.level {
      if checkLevel(.levelNode(.expr(subst.expr)), iteration, check) {
        addError(
          check,
          node.location,
          "Level error in instantiating module '\(module.name)':\nThe level of the expression or operator substituted for '\(subst.op.name)' \nmust be at most \(subst.op.level)."
        )
      }
      node.levelCorrect = false
    }
    if case .opArg(let opArg) = subst.expr {
      var checkLeibniz = false
      var isLeibniz = true
      switch opArg.op {
      case .opDef(let definition):
        if definition.defKind == .userDefined || definition.defKind == .builtIn {
          checkLeibniz = true
          isLeibniz = definition.isLeibniz
        }
      case .thmOrAssumpDef(let definition):
        checkLeibniz = true
        isLeibniz = definition.isLeibniz
      default:
        break
      }
      if checkLeibniz && !isLeibniz {
        addError(
          check,
          node.location,
          "Error in instantiating module '\(module.name)':\n A non-Leibniz operator substituted for '\(subst.op.name)'."
        )
      }
    }
  }
  for subst in node.substs {
    if let bound = module.levelConstraints[.opDecl(subst.op)],
      fields(subst.expr).level > bound
    {
      if checkLevel(.levelNode(.expr(subst.expr)), iteration, check) {
        addError(
          check,
          node.location,
          "Level error in instantiating module '\(module.name)':\nThe level of the expression or operator substituted for '\(subst.op.name)' \nmust be at most \(bound)."
        )
      }
      node.levelCorrect = false
    }
    if subst.op.arity <= 0 { continue }
    guard case .opArg(let opArg) = subst.expr, case .opDef(let definition) = opArg.op else {
      continue
    }
    let isDefinitionCorrect = checkLevel(.symbol(.opDef(definition)), iteration, check)
    for position in 0..<subst.op.arity {
      let minimum = module.argLevelConstraints[
        getArgLevelConstraintKey(.opDecl(subst.op), position)
      ]?.level
      guard let minimum = minimum, getMaxLevel(.opDef(definition), position) < minimum else {
        continue
      }
      if isDefinitionCorrect {
        addError(
          check,
          node.location,
          "Level error in instantiating module '\(module.name)':\nThe level of the argument \(position + 1) of the operator \(definition.name) \nmust be at least \(minimum)."
        )
      }
      node.levelCorrect = false
    }
  }
  for argLevelParam in module.argLevelParams.values {
    for opSubst in node.substs {
      for paramSubst in node.substs {
        if argLevelParam.op != .opDecl(opSubst.op)
          || argLevelParam.param != .opDecl(paramSubst.op)
        {
          continue
        }
        guard case .opArg(let opArgExpr) = opSubst.expr else { continue }
        let operatorSymbol = opArgExpr.op
        let isOperatorCorrect = checkLevel(.symbol(operatorSymbol), iteration, check)
        guard case .opDef(let operatorDef) = operatorSymbol else { continue }
        let maximum = getMaxLevel(.opDef(operatorDef), argLevelParam.index)
        if fields(paramSubst.expr).level <= maximum { continue }
        if isOperatorCorrect
          && checkLevel(.levelNode(.expr(paramSubst.expr)), iteration, check)
        {
          addError(
            check,
            node.location,
            "Level error when instantiating module '\(module.name)':\nThe level of the argument \(argLevelParam.index) of the operator \(opSubst.op.name)' \nmust be at most \(maximum)."
          )
        }
        node.levelCorrect = false
      }
    }
  }
  let isOutside: (SymbolNode) -> Bool = { symbol in
    !node.params.contains(where: { SymbolNode.formalParam($0) == symbol })
  }
  putLevelConstraints(
    &node.levelConstraints,
    getSubstitutedLevelConstraints(module, node.substs, isConstant, iteration, check),
    isOutside)
  for subst in node.substs {
    putLevelConstraints(&node.levelConstraints, fields(subst.expr).levelConstraints, isOutside)
  }
  putArgLevelConstraints(
    &node.argLevelConstraints,
    getSubstitutedArgLevelConstraints(module, node.substs, iteration, check),
    { constraint in isOutside(constraint.param) })
  for subst in node.substs {
    putArgLevelConstraints(
      &node.argLevelConstraints, fields(subst.expr).argLevelConstraints,
      { constraint in isOutside(constraint.param) })
  }
  let paramSymbols = node.params.map(SymbolNode.formalParam)
  addArgLevelParams(
    &node.argLevelParams,
    getSubstitutedArgLevelParams(module.argLevelParams, node.substs),
    { argLevelParam in !isOccurring(argLevelParam, paramSymbols) })
  for subst in node.substs {
    addArgLevelParams(
      &node.argLevelParams,
      fields(subst.expr).argLevelParams,
      { argLevelParam in !isOccurring(argLevelParam, paramSymbols) })
  }
  return node.levelCorrect
}

@_optimize(none)
private func checkLevel(
  _ node: SemanticNode, _ iteration: Int, _ check: LevelCheck
) -> Bool {
  if !isLevelNode(node) {
    if case .symbol(.module(let module)) = node { return checkModuleLevels(module, check) }
  }
  switch node {
  case .symbol(let symbol):
    switch symbol {
    case .opDef(let node):
      return checkDefinition(node, iteration, check)
    case .thmOrAssumpDef(let node):
      return checkTheoremDefinition(node, iteration, check)
    case .formalParam(let node):
      if node.levelChecked != 0 { return true }
      node.levelChecked = iteration
      node.levelParams.insert(.formalParam(node))
      node.allParams.insert(.formalParam(node))
      return true
    case .opDecl:
      return true
    case .module(let module):
      return checkModuleLevels(module, check)
    }
  case .topLevel(let top):
    switch top {
    case .instance(let node):
      return checkInstance(node, iteration, check)
    case .assume(let node):
      if node.levelChecked >= iteration { return true }
      node.levelChecked = iteration
      let isBodyCorrect = checkLevel(.levelNode(.expr(.expr(node.body))), iteration, check)
      let isDefinitionCorrect =
        node.definition == nil
        || checkLevel(.symbol(.thmOrAssumpDef(node.definition!)), iteration, check)
      let bodyFields = fields(node.body)
      node.level = bodyFields.level
      shareLevels(node, bodyFields)
      if node.level != CONSTANT_LEVEL {
        addError(
          check,
          node.location,
          "Level error: assumptions must be level 0 (Constant), \nbut this one has level \(node.level)."
        )
      }
      return isBodyCorrect && isDefinitionCorrect
    case .theorem(let node):
      if node.levelChecked >= iteration { return true }
      var subnodes: [SemanticNode] = []
      if let definition = node.definition {
        subnodes.append(.symbol(.thmOrAssumpDef(definition)))
      } else {
        subnodes.append(.levelNode(node.body))
      }
      if let proof = node.proof { subnodes.append(.proofPart(.proof(proof))) }
      let isCorrect = checkSubnodes(node, subnodes, iteration, check)
      let body = node.body
      if case .expr(.expr(.opAppl(let bodyAppl))) = body,
        bodyAppl.operator.name == "$Pick", bodyAppl.level == TEMPORAL_LEVEL
      {
        for range in bodyAppl.ranges {
          if fields(range).level == CONSTANT_LEVEL { continue }
          addError(check, location(of: range), "Non-constant bound of temporal PICK.")
        }
      }
      if fields(body).level == TEMPORAL_LEVEL { checkTemporalProof(node.proof, check) }
      return isCorrect
    case .useOrHide(let node):
      return checkSubnodes(
        node, node.facts.map(semanticNode), iteration, check)
    }
  case .proofPart(let part):
    switch part {
    case .proof(let proof):
      switch proof {
      case .leafProof(let node):
        return checkSubnodes(node, node.facts.map(semanticNode), iteration, check)
      case .nonLeafProof(let node):
        let subnodes = node.steps.map(semanticNode) + node.instances.map {
          SemanticNode.topLevel(.instance($0))
        }
        return checkSubnodes(node, subnodes, iteration, check)
      }
    case .defStep(let node):
      return checkSubnodes(
        node, node.defs.map { SemanticNode.symbol(.opDef($0)) }, iteration, check)
    }
  case .levelNode(let levelNode):
    switch levelNode {
    case .expr(let operand):
      switch operand {
      case .opArg(let node):
        if node.levelChecked >= iteration { return node.levelCorrect }
        node.levelChecked = iteration
        let operatorSymbol = node.op
        node.levelCorrect = checkLevel(.symbol(operatorSymbol), iteration, check)
        if case .module = operatorSymbol { return node.levelCorrect }
        node.level = fields(operatorSymbol)!.level
        shareLevels(node, fields(operatorSymbol)!)
        return node.levelCorrect
      case .expr(let expr):
        switch expr {
        case .opAppl(let node):
          return checkApplication(node, iteration, check)
        case .numeral(let node):
          if node.levelChecked < iteration { node.levelChecked = iteration }
          return true
        case .string(let node):
          if node.levelChecked < iteration { node.levelChecked = iteration }
          return true
        case .decimal(let node):
          if node.levelChecked < iteration { node.levelChecked = iteration }
          return true
        case .letIn(let node):
          if node.levelChecked >= iteration { return node.levelCorrect }
          node.levelChecked = iteration
          node.levelCorrect = true
          let definitions = node.opDefs.filter { definition in
            if case .opDef(let opDef) = definition {
              return opDef.defKind != .moduleInstance
            }
            return true
          }
          for definition in definitions {
            if !checkLevel(.symbol(symbol(for: definition)), iteration, check) {
              node.levelCorrect = false
            }
          }
          if !checkLevel(.levelNode(.expr(.expr(node.body))), iteration, check) {
            node.levelCorrect = false
          }
          for instance in node.instances {
            if !checkLevel(.topLevel(.instance(instance)), iteration, check) {
              node.levelCorrect = false
            }
          }
          let bodyFields = fields(node.body)
          node.level = bodyFields.level
          node.levelParams = bodyFields.levelParams
          node.allParams = bodyFields.allParams
          node.appliedParams = bodyFields.appliedParams
          node.nonLeibnizParams = bodyFields.nonLeibnizParams
          addRequiredLeibnizArgs(node, Array(bodyFields.requiredLeibnizArgs.values))
          for definition in definitions {
            let params = (definition.params ?? []).map(SymbolNode.formalParam)
            addRequiredLeibnizArgs(
              node,
              fields(definition).requiredLeibnizArgs.values.filter { required in
                !params.contains(required.param)
              })
          }
          putLevelConstraints(&node.levelConstraints, bodyFields.levelConstraints)
          for definition in definitions {
            putLevelConstraints(&node.levelConstraints, fields(definition).levelConstraints)
          }
          putArgLevelConstraints(&node.argLevelConstraints, bodyFields.argLevelConstraints)
          for definition in definitions {
            putArgLevelConstraints(
              &node.argLevelConstraints, fields(definition).argLevelConstraints)
          }
          addArgLevelParams(&node.argLevelParams, bodyFields.argLevelParams)
          for definition in definitions {
            let params: [SymbolNode]
            if case .opDef(let opDef) = definition {
              params = (opDef.params ?? []).map(SymbolNode.formalParam)
            } else {
              params = []
            }
            addArgLevelParams(
              &node.argLevelParams,
              fields(definition).argLevelParams,
              { argLevelParam in !isOccurring(argLevelParam, params) })
          }
          for instance in node.instances {
            addArgLevelParams(&node.argLevelParams, instance.argLevelParams)
          }
          return node.levelCorrect
        case .label(let node):
          if node.levelChecked >= iteration { return true }
          node.levelChecked = iteration
          for param in node.params {
            _ = checkLevel(.symbol(.formalParam(param)), iteration, check)
          }
          let isCorrect = checkLevel(.levelNode(node.body), iteration, check)
          let bodyFields = fields(node.body)
          node.level = bodyFields.level
          shareLevels(node, bodyFields)
          node.nonLeibnizParams = bodyFields.nonLeibnizParams
          return isCorrect
        case .at(let node):
          if node.levelChecked >= iteration { return true }
          node.levelChecked = iteration
          let args = node.except.operands
          guard let first = args.first ?? nil else { return true }
          _ = checkLevel(.levelNode(.expr(first)), iteration, check)
          node.level = fields(first).level
          var parts: [ExprOrOpArgNode] = [first]
          for index in 1..<max(1, args.count) {
            let argument = args[index]
            guard let argument = argument else { continue }
            _ = checkLevel(.levelNode(.expr(argument)), iteration, check)
            if case .expr(.opAppl(let appl)) = argument, appl === node.component { break }
            node.level = max(node.level, fields(argument).level)
            parts.append(argument)
          }
          for part in parts { mergeLevels(node, fields(part)) }
          return true
        case .substIn(let node):
          if node.levelChecked >= iteration { return node.levelCorrect }
          node.levelChecked = iteration
          node.levelCorrect = true
          let body = node.body
          let bodyFields = fields(body)
          if !checkLevel(.levelNode(body), iteration, check) { node.levelCorrect = false }
          for subst in node.substs {
            if !checkLevel(.levelNode(.expr(subst.expr)), iteration, check) {
              node.levelCorrect = false
            }
          }
          var level = bodyFields.level
          for subst in node.substs {
            if bodyFields.levelParams.contains(.opDecl(subst.op)) {
              level = max(level, fields(subst.expr).level)
            }
          }
          node.level = level
          for param in bodyFields.levelParams {
            addAll(&node.levelParams, getSubstitutedParams(param, node.substs, false))
          }
          node.appliedParams = getSubstitutedAppliedParams(node)
          if node.isAPSubstIn {
            for param in bodyFields.allParams {
              addAll(&node.allParams, getSubstitutedParams(param, node.substs, true))
            }
            node.nonLeibnizParams = bodyFields.nonLeibnizParams
            for subst in node.substs {
              if bodyFields.allParams.contains(.opDecl(subst.op)) {
                addSubstitutedNonLeibnizParams(node, bodyFields, subst)
              }
            }
          } else {
            node.allParams = bodyFields.allParams
            node.nonLeibnizParams = bodyFields.nonLeibnizParams
            for subst in node.substs {
              if !node.allParams.contains(.opDecl(subst.op)) { continue }
              node.allParams.remove(.opDecl(subst.op))
              addAll(&node.allParams, fields(subst.expr).allParams)
              addSubstitutedNonLeibnizParams(node, bodyFields, subst)
            }
          }
          addRequiredLeibnizArgs(
            node,
            bodyFields.requiredLeibnizArgs.values.filter { required in
              getSubstitute(required.param, node.substs) == nil
            })
          for subst in node.substs {
            addRequiredLeibnizArgs(node, Array(fields(subst.expr).requiredLeibnizArgs.values))
            addRequiredLeibnizArgs(
              node, getSubstitutedLeibnizArgs(node.instantiatedModule, subst))
          }
          let isConstant = isConstantModule(node.instantiatedModule, check)
          node.levelConstraints = getSubstitutedLevelConstraints(
            bodyFields, node.substs, isConstant, iteration, check)
          node.argLevelConstraints = getSubstitutedArgLevelConstraints(
            bodyFields, node.substs, iteration, check)
          node.argLevelParams = getSubstitutedArgLevelParams(
            bodyFields.argLevelParams, node.substs)
          return node.levelCorrect
        }
      }
    case .assumeProve(let node):
      if node.levelChecked >= iteration { return node.levelCorrect }
      node.levelChecked = iteration
      node.levelCorrect = true
      for assumption in node.assumptions {
        if !checkLevel(.levelNode(assumption), iteration, check) { node.levelCorrect = false }
      }
      _ = checkLevel(.levelNode(.expr(.expr(node.goal))), iteration, check)
      var level = fields(node.goal).level
      for assumption in node.assumptions {
        level = max(level, fields(assumption).level)
      }
      node.level = level
      let parts: [LevelFields] = [fields(node.goal)] + node.assumptions.map(fields)
      for part in parts {
        mergeLevels(node, part)
        addAll(&node.nonLeibnizParams, part.nonLeibnizParams)
      }
      if parts.contains(where: hasAppliedParams) {
        var applied = Set<SymbolNode>()
        for part in parts { addAll(&applied, part.appliedParams ?? part.levelParams) }
        node.appliedParams = applied
      }
      if node.levelCorrect {
        for param in node.levelParams {
          if case .opDecl(let decl) = param, decl.declKind == CONSTANT_DECL_KIND {
            putLevelConstraint(&node.levelConstraints, param, ACTION_LEVEL)
          }
        }
      }
      return node.levelCorrect
    case .newSymb(let node):
      if node.levelChecked >= iteration { return node.levelCorrect }
      node.levelChecked = iteration
      node.level = fields(.opDecl(node.declaration))!.level
      guard let set = node.set else { return node.levelCorrect }
      node.levelCorrect = checkLevel(.levelNode(.expr(.expr(set))), iteration, check)
      node.level = max(node.level, fields(set).level)
      if node.level == TEMPORAL_LEVEL {
        node.levelCorrect = false
        addError(check, node.location, "Level error:\nTemporal formula used as set.")
      }
      shareLevels(node, fields(set))
      node.nonLeibnizParams = fields(set).nonLeibnizParams
      return node.levelCorrect
    }
  }
}

private func symbol(for definition: AnyDefNode) -> SymbolNode {
  switch definition {
  case .opDef(let node): return .opDef(node)
  case .thmOrAssumpDef(let node): return .thmOrAssumpDef(node)
  }
}
