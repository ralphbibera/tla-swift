import Foundation

struct SmtEncoding {
  var isArithmetic: Bool = true
  var rewriteLevel: Int = 2
  var isSetExtensional: Bool = true
  var isTyped: Bool = true
}

final class SmtEncodingSession {
  var caseErrors: Int

  init(caseErrors: Int = 0) {
    self.caseErrors = caseErrors
  }
}

struct SmtMode {
  var isOmitted: Bool
  var polarity: SmtPolarity
  var at: String?
  var depth: Int
}

struct SmtTerm {
  var isBool: Bool
  var text: String
  var integer: String?
  var type: SmtType?

  init(isBool: Bool, text: String, integer: String? = nil, type: SmtType? = nil) {
    self.isBool = isBool
    self.text = text
    self.integer = integer
    self.type = type
  }
}

enum SmtBinding {
  case constant(symbol: String, type: SmtType?)
  case variable(name: String, symbol: String, primed: String, type: SmtType?, primedType: SmtType?)
  case `operator`(symbol: String, arity: Int)
  case secondOrder(name: String, shapes: [Int])
  case unsupported(reason: String)
}

final class SmtEnv {
  let base: [SmtBinding]?
  let baseLen: Int
  let binding: SmtBinding?
  let rest: SmtEnv?
  let localLen: Int

  init(
    base: [SmtBinding]?, baseLen: Int, binding: SmtBinding?, rest: SmtEnv?, localLen: Int
  ) {
    self.base = base
    self.baseLen = baseLen
    self.binding = binding
    self.rest = rest
    self.localLen = localLen
  }
}

func createBaseEnv(_ base: [SmtBinding]) -> SmtEnv {
  SmtEnv(base: base, baseLen: base.count, binding: nil, rest: nil, localLen: 0)
}

final class SmtEncoder {
  let session: SmtEncodingSession
  let encoding: SmtEncoding
  let flattener: SmtFlattener
  var anonymous: [String: Int] = [:]
  var recordFields: [String: SmtRecordFields] = [:]
  var setTypes: [String: SmtType] = [:]
  let context: SmtContext
  var declared: [String: SmtIdentifier] = [:]

  init(session: SmtEncodingSession, encoding: SmtEncoding) {
    self.session = session
    self.encoding = encoding
    self.flattener = createFlattener()
    self.context = createSmtContext()
  }
}

func createEncoder(_ session: SmtEncodingSession, _ encoding: SmtEncoding) -> SmtEncoder {
  SmtEncoder(session: session, encoding: encoding)
}

private struct SmtNestedContext {
  var env: SmtEnv?
  var mode: SmtMode
  var wrappers: [(String) -> String]
}

private let UNSUPPORTED_OPERANDS: Set<ObligationBuiltin> = [
  .prime, .strongPrime, .leadsto, .enabled, .unchanged, .cdot, .actplus, .boxTrue, .boxFalse,
  .diamond, .divides, .irregular,
]

private let ARITHMETIC_BUILTINS: Set<ObligationBuiltin> = [.plus, .minus, .times, .uminus]

private func getSetType(_ element: SmtType) -> SmtType { .set(element) }

private func getRecordFieldType(_ type: SmtType, _ field: String) -> SmtType? {
  if case .record(let fields) = type {
    return fields.first { $0.name == field }?.type
  }
  return nil
}

private func getFieldType(_ type: SmtType, _ field: String) -> SmtType? {
  if case .fun(let domain, let range) = type, case .string = domain { return range }
  return getRecordFieldType(type, field)
}

private func getComponentType(_ type: SmtType, _ args: [Expr]) -> SmtType? {
  if args.count != 1 { return nil }
  let arg = args[0]
  if case .string(let value) = arg.kind { return getRecordFieldType(type, value) }
  if case .num(let integer, let fraction) = arg.kind, fraction.isEmpty,
    case .product(let items) = type, let index = Int(integer), index >= 1, index <= items.count
  {
    return items[index - 1]
  }
  return nil
}

private func getBuiltinType(_ builtin: ObligationBuiltin, _ types: [SmtType]) -> SmtType? {
  guard let first = types.first else { return nil }
  switch builtin {
  case .range:
    return getSetType(INT)
  case .cup, .cap, .setminus:
    if types.count > 1, case .set = first, isSameType(first, types[1]) { return first }
    return nil
  case .union:
    if case .set(let element) = first, case .set = element { return element }
    return nil
  case .subset:
    if case .set = first { return getSetType(first) }
    return nil
  case .domain:
    if case .fun(let domain, _) = first { return getSetType(domain) }
    if case .product = first { return getSetType(INT) }
    if case .record = first { return getSetType(STRING) }
    return nil
  default:
    return nil
  }
}

private func toBool(_ term: SmtTerm) -> String {
  term.isBool ? term.text : "(= \(resolveTriggers(term.text, true)) \(TT_IDV))"
}

private func toIdv(_ term: SmtTerm) -> String {
  term.isBool ? "(\(CAST_BOOL) \(resolveTriggers(term.text, true)))" : term.text
}

private func wrapBool(_ text: String) -> SmtTerm { SmtTerm(isBool: true, text: text) }
private func wrapIdv(_ text: String, _ type: SmtType? = nil) -> SmtTerm {
  SmtTerm(isBool: false, text: text, type: type)
}
private func wrapInteger(_ text: String) -> SmtTerm {
  SmtTerm(isBool: false, text: "(\(CAST_INT) \(text))", integer: text)
}

private func getTypedOnly(_ encoder: SmtEncoder, _ type: SmtType?) -> SmtType? {
  encoder.encoding.isTyped ? type : nil
}

private func getTermType(_ term: SmtTerm) -> SmtType {
  if term.isBool { return BOOL }
  if term.integer != nil { return INT }
  return term.type ?? IDV
}

private func getTyped(_ symbol: String, _ type: SmtType?) -> SmtTerm {
  if case .int? = type { return wrapInteger(symbol) }
  if case .bool? = type { return wrapBool(symbol) }
  return wrapIdv(symbol, type)
}

private func project(_ text: String, _ type: SmtType) -> SmtTerm {
  if case .int = type {
    return SmtTerm(isBool: false, text: text, integer: "(\(PROJ_INT) \(text))")
  }
  return wrapIdv(text, { if case .bool = type { return nil } else { return type } }())
}

private func getElementType(_ term: SmtTerm) -> SmtType? {
  let type = getTermType(term)
  if case .set(let element) = type { return element }
  return nil
}

private func getBinding(_ env: SmtEnv?, _ index: Int) throws -> SmtBinding {
  if env == nil || index < 1 {
    throw TlaUnsupportedError("a reference outside the obligation")
  }
  let current = env!
  if index <= current.localLen {
    var found: SmtEnv? = current
    var step = 1
    while step < index && found != nil {
      found = found!.rest
      step += 1
    }
    guard let binding = found?.binding else {
      throw TlaUnsupportedError("a reference outside the obligation")
    }
    return binding
  }
  let baseIndex = current.baseLen - (index - current.localLen)
  guard let base = current.base, baseIndex >= 0, baseIndex < current.baseLen else {
    throw TlaUnsupportedError("a reference outside the obligation")
  }
  return base[baseIndex]
}

func push(_ env: SmtEnv?, _ binding: SmtBinding) -> SmtEnv {
  SmtEnv(
    base: env?.base, baseLen: env?.baseLen ?? 0, binding: binding, rest: env,
    localLen: (env?.localLen ?? 0) + 1)
}

private let UNTYPED_DECL_BINDING: SmtBinding = .unsupported(reason: "a declaration without a type")

private func inferType(
  _ encoder: SmtEncoder, _ expression: Expr, _ env: SmtEnv?, _ mode: SmtMode, _ depth: Int
) throws -> SmtType? {
  var inner = env
  for _ in 0..<depth {
    inner = push(inner, UNTYPED_DECL_BINDING)
  }
  do {
    let innerEncoder = createEncoder(
      SmtEncodingSession(caseErrors: encoder.session.caseErrors), encoder.encoding)
    return getTermType(try encode(innerEncoder, expression, inner, mode))
  } catch is TlaUnsupportedError {
    return nil
  } catch is TlaProverError {
    return nil
  } catch is TlaProofError {
    return nil
  }
}

func searchDeclarationType(
  _ encoder: SmtEncoder, _ expression: Expr, _ isPositive: Bool, _ env: SmtEnv?, _ mode: SmtMode,
  _ primed: String? = nil
) -> SmtType? {
  if !encoder.encoding.isTyped { return nil }
  let search = SmtSearch(
    infer: { inner, depth in
      try? inferType(
        encoder, inner, env, mode, primed == nil ? depth + 1 : depth)
    },
    isTarget: { inner, depth in
      if let primed {
        if case .opaque(let name) = inner.kind { return name == primed }
        return false
      }
      if case .ix(let index) = inner.kind { return index == depth + 1 }
      return false
    })
  return searchType(search, isPositive, expression)
}

private let freeVariableRegex = try! NSRegularExpression(pattern: "[^\\s()]+#\\d+")

private func getFree(_ text: String, _ depth: Int) -> [String] {
  let ns = text as NSString
  let matches = freeVariableRegex.matches(in: text, range: NSRange(location: 0, length: ns.length))
  var seen = Set<String>()
  var found: [String] = []
  for match in matches {
    let token = ns.substring(with: match.range)
    if getDepth(token) < depth && !seen.contains(token) {
      seen.insert(token)
      found.append(token)
    }
  }
  return found.enumerated().sorted { left, right in
    let leftDepth = getDepth(left.element)
    let rightDepth = getDepth(right.element)
    return leftDepth != rightDepth ? leftDepth < rightDepth : left.offset < right.offset
  }.map(\.element)
}

func getUniqueName(_ encoder: SmtEncoder, _ name: String) -> String {
  let identifier = encoder.context.adjoinPermanent(name)
  encoder.declared[identifier.name] = identifier
  return identifier.name
}

private func clearPolarity(_ mode: SmtMode) -> SmtMode {
  if mode.polarity == .neither { return mode }
  var copy = mode
  copy.polarity = .neither
  return copy
}

private func invertMode(_ mode: SmtMode) -> SmtMode {
  var copy = mode
  switch mode.polarity {
  case .positive: copy.polarity = .negative
  case .negative: copy.polarity = .positive
  case .neither: copy.polarity = .neither
  }
  return copy
}

private func encodeIdv(
  _ encoder: SmtEncoder, _ expression: Expr, _ env: SmtEnv?, _ mode: SmtMode
) throws -> String {
  toIdv(try encode(encoder, expression, env, clearPolarity(mode)))
}

func encodeBool(
  _ encoder: SmtEncoder, _ expression: Expr, _ env: SmtEnv?, _ mode: SmtMode
) throws -> String {
  toBool(try encode(encoder, expression, env, mode))
}

private func encodeDomains(
  _ encoder: SmtEncoder, _ bounds: [ObligationBound], _ env: SmtEnv?, _ mode: SmtMode
) throws -> [SmtTerm?] {
  var domains: [Expr?] = []
  for bound in bounds {
    switch bound.domain {
    case .ditto:
      domains.append(domains.last ?? nil)
    case .noDomain:
      domains.append(nil)
    case .domain(let expression):
      domains.append(expression)
    }
  }
  return try domains.map { domain in
    guard let domain else { return nil }
    return try encode(encoder, domain, env, clearPolarity(mode))
  }
}

private func getDomains(
  _ encoder: SmtEncoder, _ bounds: [ObligationBound], _ env: SmtEnv?, _ mode: SmtMode,
  _ construct: String
) throws -> [SmtTerm] {
  try encodeDomains(encoder, bounds, env, mode).map { domain in
    guard let domain else { throw TlaUnsupportedError("\(construct) without a domain") }
    return domain
  }
}

private func getSetResult(
  _ encoder: SmtEncoder, _ domains: [SmtTerm], _ getResult: ([SmtType]) -> SmtType
) -> SmtType? {
  let elements = domains.map(getElementType)
  guard encoder.encoding.isTyped, elements.allSatisfy({ $0 != nil }) else { return nil }
  return getResult(elements.compactMap { $0 })
}

private func bindVariables(
  _ names: [String], _ env: SmtEnv?, _ mode: SmtMode, _ types: [SmtType?] = []
) -> (variables: [String], env: SmtEnv?, mode: SmtMode) {
  let variables = names.enumerated().map { index, name in
    getVariable(name, mode.depth + index, getSort(index < types.count ? types[index] : nil))
  }
  var inner = env
  for (index, symbol) in variables.enumerated() {
    let type = index < types.count ? types[index] : nil
    inner = push(inner, .constant(symbol: symbol, type: type))
  }
  var nextMode = mode
  nextMode.depth += names.count
  return (variables, inner, nextMode)
}

private func getBoundTypes(
  _ encoder: SmtEncoder, _ expression: Expr, _ domains: [SmtTerm?], _ env: SmtEnv?,
  _ mode: SmtMode
) throws -> [SmtType?] {
  guard case .quant(let quantifier, let bounds, let body) = expression.kind else { return [] }
  var types: [SmtType?] = []
  var last: SmtType?
  for (index, bound) in bounds.enumerated() {
    let domain = domains[index]
    func next(_ type: SmtType?) -> SmtType? {
      types.append(type)
      last = type
      return type
    }
    let type: SmtType?
    switch bound.domain {
    case .domain:
      if let domain {
        type = getElementType(domain)
        _ = next(type)
      } else {
        type = try getDeclarationBoundType(
          encoder, expression, quantifier, bounds, body, index, env, mode, types)
        _ = next(type)
      }
    case .ditto:
      if let last {
        type = last
        _ = next(type)
      } else {
        type = try getDeclarationBoundType(
          encoder, expression, quantifier, bounds, body, index, env, mode, types)
        _ = next(type)
      }
    case .noDomain:
      type = try getDeclarationBoundType(
        encoder, expression, quantifier, bounds, body, index, env, mode, types)
      _ = next(type)
    }
  }
  return types
}

private func getDeclarationBoundType(
  _ encoder: SmtEncoder, _ expression: Expr, _ quantifier: ObligationQuantifier,
  _ bounds: [ObligationBound], _ body: Expr, _ index: Int, _ env: SmtEnv?, _ mode: SmtMode,
  _ types: [SmtType?]
) throws -> SmtType? {
  let rest = Array(bounds[(index + 1)...])
  let scope: Expr
  if rest.isEmpty {
    scope = body
  } else {
    scope = Expr(.quant(quantifier, rest, body))
  }
  let names = Array(bounds[..<index]).map(\.name)
  let outer = bindVariables(names, env, mode, types)
  return searchDeclarationType(encoder, scope, quantifier == .forall, outer.env, outer.mode)
}

private func encodeQuantifier(
  _ encoder: SmtEncoder, _ expression: Expr, _ env: SmtEnv?, _ mode: SmtMode
) throws -> String {
  guard case .quant(let quantifier, let bounds, let bodyExpression) = expression.kind else {
    throw TlaUnsupportedError("a non-quantifier")
  }
  let domains = try encodeDomains(encoder, bounds, env, mode)
  let types = encoder.encoding.isTyped
    ? try getBoundTypes(encoder, expression, domains, env, mode) : []
  let bound = bindVariables(bounds.map(\.name), env, mode, types)
  let body = try encodeBool(encoder, bodyExpression, bound.env, bound.mode)
  var guards: [String] = []
  for (index, variable) in bound.variables.enumerated() {
    guard let domain = domains[index] else { continue }
    guards.append("(\(MEM) \(toIdv(getTyped(variable, index < types.count ? types[index] : nil))) \(toIdv(domain)))")
  }
  let binders = getBinders(bound.variables)
  if quantifier == .forall {
    let guarded = guards.isEmpty ? body : "(=> \(conjoin(guards)) \(body))"
    return "(forall (\(binders)) \(guarded))"
  }
  return "(exists (\(binders)) \(conjoin(guards + [body])))"
}

private func getSorts(_ count: Int, _ free: [String]) -> [String] {
  Array(repeating: "Idv", count: count)
    + free.map { getVariableSort($0) ?? "Idv" }
}

private func encodeSetSt(
  _ encoder: SmtEncoder, _ expression: Expr, _ env: SmtEnv?, _ mode: SmtMode
) throws -> SmtTerm {
  guard case .setSt(let name, let domainExpr, let bodyExpr) = expression.kind else {
    throw TlaUnsupportedError("a non-SetSt")
  }
  let domain = try encode(encoder, domainExpr, env, clearPolarity(mode))
  let bound = bindVariables([name], env, clearPolarity(mode))
  let body = try encodeBool(encoder, bodyExpr, bound.env, bound.mode)
  let free = getFree(body, mode.depth)
  let symbol = encoder.flattener.flatten(
    "SetSt", body, SmtSite(depth: mode.depth, isOmitted: mode.isOmitted),
    { name, _ in getSetStAxioms(name, free, body, bound.variables[0]) },
    getSorts(1, free))
  return wrapIdv(
    call(symbol, [toIdv(domain)] + free),
    getSetResult(encoder, [domain], { elements in getSetType(elements[0]) }))
}

private func encodeSetOf(
  _ encoder: SmtEncoder, _ expression: Expr, _ env: SmtEnv?, _ mode: SmtMode
) throws -> SmtTerm {
  guard case .setOf(let elementExpr, let bounds) = expression.kind else {
    throw TlaUnsupportedError("a non-SetOf")
  }
  let domains = try getDomains(encoder, bounds, env, mode, "a set of values")
  let bound = bindVariables(bounds.map(\.name), env, clearPolarity(mode))
  let element = try encode(encoder, elementExpr, bound.env, clearPolarity(bound.mode))
  let text = toIdv(element)
  let free = getFree(text, mode.depth)
  let count = domains.count
  let symbol = encoder.flattener.flatten(
    "SetOf_\(count)", text, SmtSite(depth: mode.depth, isOmitted: mode.isOmitted),
    { name, _ in getSetOfAxioms(name, free, text, bound.variables) },
    getSorts(count, free))
  return wrapIdv(
    call(symbol, domains.map(toIdv) + free),
    getSetResult(encoder, domains, { _ in getSetType(getTermType(element)) }))
}

private func encodeFunction(
  _ encoder: SmtEncoder, _ expression: Expr, _ env: SmtEnv?, _ mode: SmtMode
) throws -> SmtTerm {
  guard case .fcn(let bounds, let bodyExpr) = expression.kind else {
    throw TlaUnsupportedError("a non-Fcn")
  }
  let terms = try getDomains(encoder, bounds, env, mode, "a function")
  let domains = terms.map(toIdv)
  let domain = domains.count == 1
    ? domains[0] : call(tla("Product_\(domains.count)"), domains)
  let variable = getVariable(domains.count == 1 ? bounds[0].name : "x", mode.depth)
  var inner = clearPolarity(mode)
  inner.depth += 1
  let components = bindVariables(
    domains.count == 1 ? [] : bounds.map(\.name), env, inner)
  let bodyEnv: SmtEnv?
  if domains.count == 1 {
    bodyEnv = push(env, .constant(symbol: variable, type: nil))
  } else {
    bodyEnv = components.env
  }
  let term = try encode(encoder, bodyExpr, bodyEnv, clearPolarity(components.mode))
  let body = toIdv(term)
  let definitions = components.variables.enumerated().map { index, component in
    "(\(component) (\(FUN_APP) \(variable) \(getNumeral(index + 1, encoder.encoding.isArithmetic))))"
  }
  let value = domains.count == 1
    ? body : "(let (\(definitions.reversed().joined(separator: " "))) \(body))"
  let free = getFree(value, mode.depth)
  let flattenVisit = domains.count == 1
    ? body : "(let (\(definitions.joined(separator: " "))) \(body))"
  let symbol = encoder.flattener.flatten(
    "FunFcn", flattenVisit, SmtSite(depth: mode.depth, isOmitted: mode.isOmitted),
    { name, axioms in getFunctionAxioms(name, free, value, variable, axioms) },
    getSorts(1, free))
  let setResult = getSetResult(encoder, terms) { elements in
    let domainType: SmtType = elements.count == 1 ? elements[0] : .product(elements)
    return .fun(domainType, getTermType(term))
  }
  return wrapIdv(call(symbol, [domain] + free), setResult)
}

private func encodeChoose(
  _ encoder: SmtEncoder, _ expression: Expr, _ env: SmtEnv?, _ mode: SmtMode
) throws -> SmtTerm {
  guard case .choose(let name, let domainExpr, let bodyExpr) = expression.kind else {
    throw TlaUnsupportedError("a non-Choose")
  }
  let bound = bindVariables([name], env, clearPolarity(mode))
  let variable = bound.variables[0]
  let domain: String?
  if let domainExpr {
    domain = "(\(MEM) \(variable) \(try encodeIdv(encoder, domainExpr, env, mode)))"
  } else {
    domain = nil
  }
  let predicate = try encodeBool(encoder, bodyExpr, bound.env, bound.mode)
  let body = domain == nil ? predicate : conjoin([domain!, predicate])
  let free = getFree(body, mode.depth)
  let symbol = encoder.flattener.flatten(
    "Choose", body, SmtSite(depth: mode.depth, isOmitted: mode.isOmitted),
    { name, _ in getChooseAxioms(name, free, body, variable) },
    getSorts(0, free))
  return wrapIdv(call(symbol, free))
}

private func encodeEquality(
  _ encoder: SmtEncoder, _ args: [Expr], _ env: SmtEnv?, _ mode: SmtMode, _ isNegated: Bool
) throws -> String {
  let left = try encode(encoder, args[0], env, clearPolarity(mode))
  let right = try encode(encoder, args[1], env, clearPolarity(mode))
  let type = getTermType(left)
  let polarity: SmtPolarity? = encoder.encoding.isSetExtensional ? mode.polarity : nil
  if !encoder.encoding.isTyped || !isSameType(type, getTermType(right)) {
    return getEquality(toIdv(left), toIdv(right), polarity, isNegated)
  }
  if case .int = type {
    let operands = [left, right].map { $0.integer ?? $0.text }.joined(separator: " ")
    return isNegated ? "(distinct \(operands))" : "(= \(operands))"
  }
  if case .bool = type {
    let operands = [left, right].map { $0.integer ?? $0.text }.joined(separator: " ")
    return isNegated ? "(distinct \(operands))" : "(= \(operands))"
  }
  if case .set = type {
    let name = "TrigEq_\(getTypeName(type))"
    encoder.setTypes[name] = type
    return getEquality(left.text, right.text, polarity, isNegated, tla(name))
  }
  return getEquality(left.text, right.text, polarity, isNegated)
}

private func getSelectionTest(
  _ encoder: SmtEncoder, _ test: Expr, _ env: SmtEnv?, _ mode: SmtMode
) throws -> (body: String, variable: String) {
  var lambdaBody: Expr?
  var lambdaName: String?
  if case .lambda(let params, let body) = test.kind, params.count == 1 {
    lambdaName = params[0].name
    lambdaBody = body
  }
  let bound = bindVariables([lambdaName ?? "x1"], env, clearPolarity(mode))
  let bodyExpression: Expr
  if let lambdaBody {
    bodyExpression = lambdaBody
  } else {
    let shifted = try shiftExpr(1, test)
    bodyExpression = Expr(.apply(shifted, [Expr(.ix(1))]))
  }
  let body = try encodeBool(encoder, bodyExpression, bound.env, bound.mode)
  return (body, bound.variables[0])
}

private func encodeBuiltin(
  _ encoder: SmtEncoder, _ builtin: ObligationBuiltin, _ args: [Expr], _ env: SmtEnv?,
  _ mode: SmtMode
) throws -> SmtTerm {
  func getTerms() throws -> [SmtTerm] {
    try args.map { try encode(encoder, $0, env, clearPolarity(mode)) }
  }
  func encodeArgs() throws -> [String] {
    try getTerms().map(toIdv)
  }
  switch builtin {
  case .conj:
    var items: [String] = []
    for arg in args { items.append(try encodeBool(encoder, arg, env, mode)) }
    return wrapBool(conjoin(items))
  case .disj:
    var items: [String] = []
    for arg in args { items.append(try encodeBool(encoder, arg, env, mode)) }
    return wrapBool(disjoin(items))
  case .implies:
    return wrapBool(
      "(=> \(try encodeBool(encoder, args[0], env, invertMode(mode))) \(try encodeBool(encoder, args[1], env, mode)))")
  case .equiv:
    let items = try args.map { try encodeBool(encoder, $0, env, clearPolarity(mode)) }
    return wrapBool("(= \(items.joined(separator: " ")))")
  case .neg:
    return wrapBool("(not \(try encodeBool(encoder, args[0], env, invertMode(mode))))")
  case .eq:
    return wrapBool(try encodeEquality(encoder, args, env, mode, false))
  case .neq:
    return wrapBool(try encodeEquality(encoder, args, env, mode, true))
  case .mem:
    return wrapBool(call(MEM, try encodeArgs()))
  case .notmem:
    return wrapBool("(not \(call(MEM, try encodeArgs())))")
  case .subseteq:
    return wrapBool(call(SUBSET_EQ, try encodeArgs()))
  case .lteq, .gteq, .lt, .gt:
    let terms = try getTerms()
    let integers = terms.compactMap(\.integer)
    if encoder.encoding.isTyped && integers.count == 2 {
      return wrapBool(call(tla("TInt\(builtin.rawValue)"), integers))
    }
    func order(_ operands: [String]) -> [String] {
      builtin == .lteq || builtin == .lt ? operands : operands.reversed()
    }
    let operands = order(terms.map(toIdv))
    if builtin == .lteq || builtin == .gteq {
      return wrapBool(call(INT_LTEQ, operands))
    }
    let distinctOperands = order(try encodeArgs())
    return wrapBool(
      "(and \(call(INT_LTEQ, operands)) (distinct \(distinctOperands.joined(separator: " "))))")
  case .selectSeq:
    let test = try getSelectionTest(encoder, args[1], env, mode)
    let free = getFree(test.body, mode.depth)
    let symbol = encoder.flattener.flatten(
      "SelectSeq", test.body, SmtSite(depth: mode.depth, isOmitted: mode.isOmitted),
      { name, _ in
        getSelectSeqAxioms(
          name, free, test.body, test.variable, encoder.encoding.isArithmetic)
      },
      getSorts(1, free))
    return wrapIdv(call(symbol, [try encodeIdv(encoder, args[0], env, mode)] + free))
  case .unprimable:
    var term = try encode(encoder, args[0], env, clearPolarity(mode))
    term.text = "(\(UNPRIMABLE) \(term.text))"
    return term
  default:
    guard let symbol = BUILTIN_SYMBOLS[builtin] else {
      if UNSUPPORTED_OPERANDS.contains(builtin) {
        let label = builtin.rawValue.hasPrefix("Box") ? "Box" : builtin.rawValue
        throw TlaProverError("Type.Synthesize: Unsupported builtin \(label)")
      }
      throw TlaProverError("Type.Synthesize: Unexpected left operand")
    }
    let terms = try getTerms()
    if !encoder.encoding.isTyped {
      return wrapIdv(call(symbol, terms.map(toIdv)))
    }
    let integers = terms.compactMap(\.integer)
    if ARITHMETIC_BUILTINS.contains(builtin) && integers.count == terms.count {
      return wrapInteger(call(tla("TInt\(builtin.rawValue)"), integers))
    }
    return wrapIdv(
      call(symbol, terms.map(toIdv)),
      getBuiltinType(builtin, terms.map(getTermType)))
  }
}

private func encodeReference(
  _ encoder: SmtEncoder, _ binding: SmtBinding, _ args: [Expr], _ env: SmtEnv?, _ mode: SmtMode
) throws -> SmtTerm {
  switch binding {
  case .constant(let symbol, let type):
    if !args.isEmpty { throw TlaUnsupportedError("an applied constant") }
    return getTyped(symbol, type)
  case .variable(_, let symbol, _, let type, _):
    if !args.isEmpty { throw TlaUnsupportedError("an applied variable") }
    return getTyped(symbol, type)
  case .operator(let symbol, let arity):
    if args.isEmpty && arity > 0 {
      throw TlaProverError("Type.Synthesize: Impossible operator conversion")
    }
    if args.count != arity {
      throw TlaUnsupportedError("an operator applied to the wrong number of arguments")
    }
    var encoded: [String] = []
    for arg in args { encoded.append(try encodeIdv(encoder, arg, env, mode)) }
    return wrapIdv(call(symbol, encoded))
  case .secondOrder(let name, let shapes):
    if args.count != shapes.count {
      throw TlaUnsupportedError("an operator applied to the wrong number of arguments")
    }
    var operands: [(isFirstOrder: Bool, text: String)] = []
    for (index, arg) in args.enumerated() {
      if shapes[index] == 0 {
        operands.append((true, try encodeIdv(encoder, arg, env, mode)))
      } else if case .ix(let ixIndex) = arg.kind {
        let argument = try getBinding(env, ixIndex)
        switch argument {
        case .operator(let symbol, _):
          operands.append((false, symbol))
        default:
          throw TlaUnsupportedError("an operator argument that isn't a LAMBDA")
        }
      } else if case .lambda(let params, let body) = arg.kind {
        let bound = bindVariables(params.map(\.name), env, clearPolarity(mode))
        operands.append((false, try encodeIdv(encoder, body, bound.env, bound.mode)))
      } else {
        throw TlaUnsupportedError("an operator argument that isn't a LAMBDA")
      }
    }
    let firstOrder = operands.filter(\.isFirstOrder).map(\.text)
    let higherOrder = operands.filter { !$0.isFirstOrder }.map(\.text)
    let higherText = higherOrder.joined(separator: " ")
    let free = getFree(higherText, mode.depth)
    let symbol = encoder.flattener.flatten(
      "", higherText, SmtSite(depth: mode.depth, isOmitted: mode.isOmitted), { _, _ in [] },
      getSorts(firstOrder.count, free), name)
    return wrapIdv(call(symbol, firstOrder + free))
  case .unsupported(let reason):
    throw TlaUnsupportedError(reason)
  }
}

private func getPrimed(_ env: SmtEnv?, _ name: String) throws -> SmtTerm {
  if env == nil {
    throw TlaUnsupportedError("a primed declaration that isn't a variable")
  }
  var current: SmtEnv? = env
  while let cur = current, cur.localLen > 0 {
    if case .variable(let varName, _, let primed, _, let primedType)? = cur.binding,
      varName == name
    {
      return getTyped(primed, primedType)
    }
    current = cur.rest
  }
  if let base = env?.base {
    var i = (env?.baseLen ?? 0) - 1
    while i >= 0 {
      if case .variable(let varName, _, let primed, _, let primedType) = base[i],
        varName == name
      {
        return getTyped(primed, primedType)
      }
      i -= 1
    }
  }
  throw TlaUnsupportedError("a primed declaration that isn't a variable")
}

private func encodeOpaque(
  _ encoder: SmtEncoder, _ name: String, _ args: [Expr], _ env: SmtEnv?, _ mode: SmtMode
) throws -> SmtTerm {
  if name == "IsAFcn" && args.count == 1 {
    return wrapBool("(\(FUN_ISAFCN) \(try encodeIdv(encoder, args[0], env, mode)))")
  }
  if args.isEmpty && name.hasSuffix("#prime") {
    return try getPrimed(env, String(name.dropLast(6)))
  }
  let anonymousName = args.isEmpty ? "Anon_OPAQUE_\(name)" : "Anon_\(name)"
  encoder.anonymous[anonymousName] = args.count
  var encoded: [String] = []
  for arg in args { encoded.append(try encodeIdv(encoder, arg, env, mode)) }
  return wrapIdv(call(tla(anonymousName), encoded))
}

private func encodeExcept(
  _ encoder: SmtEncoder, _ expression: Expr, _ env: SmtEnv?, _ mode: SmtMode
) throws -> String {
  guard case .except(let function, let specs) = expression.kind else {
    throw TlaUnsupportedError("a non-Except")
  }
  var base = try encodeIdv(encoder, function, env, mode)
  for spec in specs {
    func update(_ value: String, _ trail: [ExceptPoint]) throws -> String {
      if trail.isEmpty {
        var nextMode = mode
        nextMode.at = value
        return try encodeIdv(encoder, spec.value, env, nextMode)
      }
      let point = trail[0]
      func encodeKey() throws -> String {
        switch point {
        case .dot(let field): return tla("StrLit_\(field)")
        case .apply(let inner): return try encodeIdv(encoder, inner, env, mode)
        }
      }
      let key = try encodeKey()
      let innerValue = trail.count > 1 ? try encodeKey() : key
      let inner = try update(
        "(\(FUN_APP) \(value) \(innerValue))", Array(trail.dropFirst()))
      return "(\(FUN_EXCEPT) \(value) \(key) \(inner))"
    }
    base = try update(base, spec.trail)
  }
  return base
}

private func getRecordSuffix(_ encoder: SmtEncoder, _ fields: [String]) -> String {
  let joined = fields.joined(separator: "_")
  let known = encoder.recordFields[joined]
  let isShared = known != nil && known!.fields.joined(separator: " ") != fields.joined(separator: " ")
  let suffix = isShared ? fields.map { "\($0)." }.joined() : joined
  if encoder.recordFields[suffix] == nil {
    encoder.recordFields[suffix] = SmtRecordFields(suffix: suffix, fields: fields)
  }
  return suffix
}

private func getCaseError(_ encoder: SmtEncoder) -> String {
  encoder.session.caseErrors += 1
  let name = "Anon_incomplete_case_error_\(encoder.session.caseErrors)"
  encoder.anonymous[name] = 0
  return tla(name)
}

private func encodeCase(
  _ encoder: SmtEncoder, _ expression: Expr, _ env: SmtEnv?, _ mode: SmtMode
) throws -> SmtTerm {
  guard case .caseExpr(let arms, let otherExpr) = expression.kind else {
    throw TlaUnsupportedError("a non-Case")
  }
  var bodies: [SmtTerm] = []
  for arm in arms { bodies.append(try encode(encoder, arm.body, env, mode)) }
  let other: SmtTerm
  if let otherExpr {
    other = try encode(encoder, otherExpr, env, mode)
  } else {
    other = wrapIdv(getCaseError(encoder))
  }
  let type = getTermType(other)
  let isUniform = bodies.allSatisfy { isSameType(getTermType($0), type) }
  var isBool = false
  if case .bool = type { isBool = isUniform }
  if isUniform, case .int = type {
    var integer = other.integer ?? ""
    var index = arms.count - 1
    while index >= 0 {
      let condition = try encodeBool(encoder, arms[index].condition, env, clearPolarity(mode))
      integer = "(ite \(condition) \(bodies[index].integer ?? "") \(integer))"
      index -= 1
    }
    return SmtTerm(isBool: false, text: "(\(CAST_INT) \(integer))", integer: integer)
  }
  func convert(_ term: SmtTerm) -> String { isBool ? term.text : toIdv(term) }
  var text = convert(other)
  var index = arms.count - 1
  while index >= 0 {
    let condition = try encodeBool(encoder, arms[index].condition, env, mode)
    text = "(ite \(condition) \(convert(bodies[index])) \(text))"
    index -= 1
  }
  return SmtTerm(isBool: isBool, text: text, type: isUniform ? other.type : nil)
}

func declareConstant(
  _ encoder: SmtEncoder, _ hyp: Hyp, _ guarded: Expr?, _ rest: Sequent, _ env: SmtEnv?,
  _ mode: SmtMode
) throws -> (type: SmtType?, getGuard: (String) -> String?) {
  let domain: SmtTerm?
  if let guarded {
    domain = try encode(encoder, guarded, env, clearPolarity(mode))
  } else {
    domain = nil
  }
  var domainVisibility: ObligationVisibility = .hidden
  if case .fresh(_, _, _, _, let visibility) = hyp.kind { domainVisibility = visibility }
  let type: SmtType?
  if let domain, domainVisibility == .visible {
    type = getElementType(domain)
  } else {
    type = searchDeclarationType(
      encoder, Expr(.sequent(rest)), true, env, mode)
  }
  return (
    type,
    { symbol in
      guard let domain else { return nil }
      return "(\(MEM) \(toIdv(getTyped(symbol, type))) \(toIdv(domain)))"
    }
  )
}

private func hypKindName(_ hyp: Hyp) -> String {
  switch hyp.kind {
  case .fresh: return "Fresh"
  case .flex: return "Flex"
  case .defn: return "Defn"
  case .fact: return "Fact"
  }
}

private func encodeSequent(
  _ encoder: SmtEncoder, _ sequent: Sequent, _ env: SmtEnv?, _ mode: SmtMode
) throws -> String {
  var state = SmtNestedContext(env: env, mode: mode, wrappers: [])
  for (index, hyp) in sequent.context.enumerated() {
    switch hyp.kind {
    case .fresh(let name, let shape, let level, let domain, _):
      if shape > 0 {
        if !state.mode.isOmitted { throw TlaUnsupportedError("a second-order ASSUME") }
        let variable = getVariable(name, state.mode.depth)
        state.env = push(state.env, .operator(symbol: variable, arity: shape))
        state.mode.depth += 1
        state.wrappers.append { body in "(forall ((\(variable) Idv)) \(body))" }
        continue
      }
      if level != .constant {
        throw TlaUnsupportedError("a NEW declaration that isn't constant")
      }
      let restContext = index + 1 < sequent.context.count
        ? Array(sequent.context[(index + 1)...]) : []
      let rest = Sequent(context: restContext, active: sequent.active)
      let declared = try declareConstant(encoder, hyp, domain, rest, state.env, state.mode)
      let bound = bindVariables([name], state.env, state.mode, [declared.type])
      let variable = bound.variables[0]
      let guardText = declared.getGuard(variable)
      state.env = bound.env
      state.mode = bound.mode
      state.wrappers.append { body in
        let guarded = guardText != nil ? "(=> \(guardText!) \(body))" : body
        return "(forall (\(getBinders([variable]))) \(guarded))"
      }
    case .fact(let expression, let visibility, _, _):
      let fact: String?
      if visibility == .visible {
        fact = try encodeBool(encoder, expression, state.env, invertMode(state.mode))
      } else {
        fact = nil
      }
      state.env = push(state.env, .unsupported(reason: "a reference to a fact"))
      if let fact {
        state.wrappers.append { body in "(=> \(fact) \(body))" }
      }
    default:
      throw TlaUnsupportedError("a \(hypKindName(hyp)) in a nested ASSUME")
    }
  }
  var body = try encodeBool(encoder, sequent.active, state.env, state.mode)
  for wrapper in state.wrappers.reversed() {
    body = wrapper(body)
  }
  return body
}

private let EMPTY_EXPR_ARGS: [Expr] = []
private let BOOL_TRUE_TERM = SmtTerm(isBool: true, text: "true")
private let BOOL_FALSE_TERM = SmtTerm(isBool: true, text: "false")
private let INT_LIT_TERMS: [SmtTerm] = (0..<33).map { n in
  let s = String(n)
  return SmtTerm(isBool: false, text: "(\(CAST_INT) \(s))", integer: s)
}

private func normalizeDecimalInt(_ raw: String) -> String {
  let units = Array(raw.utf16)
  let len = units.count
  if len == 1 { return raw }
  if units[0] != 48 { return raw }
  var i = 1
  while i < len - 1 && units[i] == 48 { i += 1 }
  return String(decoding: units[i...], as: UTF16.self)
}

func encode(_ encoder: SmtEncoder, _ expression: Expr, _ env: SmtEnv?, _ mode: SmtMode) throws -> SmtTerm {
  switch expression.kind {
  case .ix(let index):
    return try encodeReference(encoder, try getBinding(env, index), EMPTY_EXPR_ARGS, env, mode)
  case .internal(let builtin):
    switch builtin {
    case .true: return BOOL_TRUE_TERM
    case .false: return BOOL_FALSE_TERM
    case .boolean: return wrapIdv(BOOL_SET, getTypedOnly(encoder, getSetType(BOOL)))
    case .string: return wrapIdv(STR_SET, getTypedOnly(encoder, getSetType(STRING)))
    case .nat: return wrapIdv(NAT_SET, getTypedOnly(encoder, getSetType(INT)))
    case .int: return wrapIdv(INT_SET, getTypedOnly(encoder, getSetType(INT)))
    case .real, .infinity:
      throw TlaProverError("Encode.Standardize: Unexpected builtin '\(builtin.rawValue)'")
    default:
      throw TlaProverError("Type.Synthesize: Unexpected builtin")
    }
  case .apply(let operatorExpr, let args):
    if case .internal(let builtin) = operatorExpr.kind {
      return try encodeBuiltin(encoder, builtin, args, env, mode)
    }
    if case .ix(let index) = operatorExpr.kind {
      return try encodeReference(encoder, try getBinding(env, index), args, env, mode)
    }
    if case .opaque(let name) = operatorExpr.kind {
      return try encodeOpaque(encoder, name, args, env, mode)
    }
    if case .lambda = operatorExpr.kind {
      let normalized = try normalizeApply(operatorExpr, args)
      return try encode(
        encoder, Expr(normalized, location: expression.location, isAtomic: expression.isAtomic),
        env, mode)
    }
    throw TlaUnsupportedError("an application of an expression")
  case .sequent(let sequent):
    return wrapBool(try encodeSequent(encoder, sequent, env, mode))
  case .with(let inner, _), .parens(let inner, _):
    return try encode(encoder, inner, env, mode)
  case .ifExpr(let conditionExpr, let consequentExpr, let alternativeExpr):
    let condition = try encodeBool(encoder, conditionExpr, env, mode)
    let consequent = try encode(encoder, consequentExpr, env, mode)
    let alternative = try encode(encoder, alternativeExpr, env, mode)
    if let ci = consequent.integer, let ai = alternative.integer {
      let integer = "(ite \(resolveTriggers(condition, true)) \(ci) \(ai))"
      return SmtTerm(isBool: false, text: "(\(CAST_INT) \(integer))", integer: integer)
    }
    if consequent.isBool && alternative.isBool {
      return wrapBool("(ite \(condition) \(consequent.text) \(alternative.text))")
    }
    let type: SmtType? = encoder.encoding.isTyped
      && isSameType(getTermType(consequent), getTermType(alternative))
      ? consequent.type : nil
    return wrapIdv("(ite \(condition) \(toIdv(consequent)) \(toIdv(alternative)))", type)
  case .list(let bullet, let rawItems):
    let len = rawItems.count
    if len == 2 {
      let a = try encodeBool(encoder, rawItems[0], env, mode)
      let b = try encodeBool(encoder, rawItems[1], env, mode)
      return wrapBool(bullet == .or ? "(or \(a) \(b))" : "(and \(a) \(b))")
    }
    var items: [String] = []
    items.reserveCapacity(len)
    for i in 0..<len { items.append(try encodeBool(encoder, rawItems[i], env, mode)) }
    return wrapBool(bullet == .or ? disjoin(items) : conjoin(items))
  case .opaque(let name):
    return try encodeOpaque(encoder, name, EMPTY_EXPR_ARGS, env, mode)
  case .quant:
    return wrapBool(try encodeQuantifier(encoder, expression, env, mode))
  case .choose:
    return try encodeChoose(encoder, expression, env, mode)
  case .setSt:
    return try encodeSetSt(encoder, expression, env, mode)
  case .setOf:
    return try encodeSetOf(encoder, expression, env, mode)
  case .setEnum(let raw):
    let len = raw.count
    let sym = len < SET_ENUM_SYMS.count ? SET_ENUM_SYMS[len] : tla("SetEnum_\(len)")
    let innerMode = clearPolarity(mode)
    if !encoder.encoding.isTyped {
      if len == 0 { return wrapIdv(sym) }
      if len == 1 { return wrapIdv("(\(sym) \(toIdv(try encode(encoder, raw[0], env, innerMode))))") }
      var args: [String] = []
      args.reserveCapacity(len)
      for i in 0..<len { args.append(toIdv(try encode(encoder, raw[i], env, innerMode))) }
      return wrapIdv("(\(sym) \(args.joined(separator: " ")))")
    }
    let elements = try raw.map { try encode(encoder, $0, env, innerMode) }
    let types = elements.map(getTermType)
    let firstType = types.first ?? IDV
    let type: SmtType? = types.allSatisfy { isSameType($0, firstType) }
      ? getSetType(firstType) : nil
    return wrapIdv(call(sym, elements.map(toIdv)), type)
  case .product(let raw):
    let len = raw.count
    let sym = len < PRODUCT_SYMS.count ? PRODUCT_SYMS[len] : tla("Product_\(len)")
    let innerMode = clearPolarity(mode)
    if !encoder.encoding.isTyped {
      var args: [String] = []
      args.reserveCapacity(len)
      for i in 0..<len { args.append(toIdv(try encode(encoder, raw[i], env, innerMode))) }
      return wrapIdv(call(sym, args))
    }
    let factors = try raw.map { try encode(encoder, $0, env, innerMode) }
    return wrapIdv(
      call(sym, factors.map(toIdv)),
      getSetResult(encoder, factors, { items in getSetType(.product(items)) }))
  case .tuple(let raw):
    let len = raw.count
    let sym = len < TUPLE_SYMS.count ? TUPLE_SYMS[len] : tla("Tuple_\(len)")
    let innerMode = clearPolarity(mode)
    if !encoder.encoding.isTyped {
      if len == 0 { return wrapIdv(sym) }
      if len == 1 { return wrapIdv("(\(sym) \(toIdv(try encode(encoder, raw[0], env, innerMode))))") }
      if len == 2 {
        let a = toIdv(try encode(encoder, raw[0], env, innerMode))
        let b = toIdv(try encode(encoder, raw[1], env, innerMode))
        return wrapIdv("(\(sym) \(a) \(b))")
      }
      var args: [String] = []
      args.reserveCapacity(len)
      for i in 0..<len { args.append(toIdv(try encode(encoder, raw[i], env, innerMode))) }
      return wrapIdv("(\(sym) \(args.joined(separator: " ")))")
    }
    let elements = try raw.map { try encode(encoder, $0, env, innerMode) }
    return wrapIdv(
      call(sym, elements.map(toIdv)), .product(elements.map(getTermType)))
  case .fcn:
    return try encodeFunction(encoder, expression, env, mode)
  case .fcnApp(let functionExpr, let rawArgs):
    let encodedFunction = try encode(encoder, functionExpr, env, clearPolarity(mode))
    let argLen = rawArgs.count
    let argument: String
    if argLen == 1 {
      argument = try encodeIdv(encoder, rawArgs[0], env, mode)
    } else {
      var args: [String] = []
      args.reserveCapacity(argLen)
      for i in 0..<argLen { args.append(try encodeIdv(encoder, rawArgs[i], env, mode)) }
      let sym = argLen < TUPLE_SYMS.count ? TUPLE_SYMS[argLen] : tla("Tuple_\(argLen)")
      argument = call(sym, args)
    }
    let text = "(\(FUN_APP) \(toIdv(encodedFunction)) \(argument))"
    if !encoder.encoding.isTyped { return wrapIdv(text) }
    guard let component = getComponentType(getTermType(encodedFunction), rawArgs) else {
      return wrapIdv(text)
    }
    return project(text, component)
  case .arrow(let domainExpr, let rangeExpr):
    let innerMode = clearPolarity(mode)
    let dom = try encode(encoder, domainExpr, env, innerMode)
    let rng = try encode(encoder, rangeExpr, env, innerMode)
    let text = "(\(FUN_SET) \(toIdv(dom)) \(toIdv(rng)))"
    if !encoder.encoding.isTyped { return wrapIdv(text) }
    return wrapIdv(
      text,
      getSetResult(encoder, [dom, rng], { elements in
        getSetType(.fun(elements[0], elements[1]))
      }))
  case .record(let fields), .rect(let fields):
    let isRecord: Bool
    if case .record = expression.kind { isRecord = true } else { isRecord = false }
    let names = fields.map(\.name)
    let suffix = getRecordSuffix(encoder, names)
    let innerMode = clearPolarity(mode)
    let sym = tla("\(isRecord ? "Record" : "RecordSet")_\(suffix)")
    if !encoder.encoding.isTyped {
      var vals: [String] = []
      vals.reserveCapacity(fields.count)
      for field in fields {
        vals.append(toIdv(try encode(encoder, field.value, env, innerMode)))
      }
      return wrapIdv(call(sym, vals))
    }
    let values = try fields.map { try encode(encoder, $0.value, env, innerMode) }
    let recordType: SmtType = .record(
      names.enumerated().map { index, name in
        SmtRecordFieldType(name: name, type: getTermType(values[index]))
      })
    return wrapIdv(call(sym, values.map(toIdv)), isRecord ? recordType : nil)
  case .except:
    return wrapIdv(try encodeExcept(encoder, expression, env, mode))
  case .dot(let recordExpr, let field):
    let record = try encode(encoder, recordExpr, env, clearPolarity(mode))
    let text = "(\(FUN_APP) \(toIdv(record)) \(tlaStrLit(field)))"
    if !encoder.encoding.isTyped { return wrapIdv(text) }
    guard let component = getFieldType(getTermType(record), field) else {
      return wrapIdv(text)
    }
    return project(text, component)
  case .caseExpr:
    return try encodeCase(encoder, expression, env, mode)
  case .string(let value):
    return wrapIdv(tlaStrLit(value), getTypedOnly(encoder, STRING))
  case .num(let integer, let fraction):
    if !fraction.isEmpty { throw TlaUnsupportedError("a real number") }
    let normalized = normalizeDecimalInt(integer)
    if !encoder.encoding.isArithmetic { return wrapIdv(tla("IntLit_\(normalized)")) }
    if normalized.count <= 2, let n = Int(normalized), n >= 0, n < INT_LIT_TERMS.count {
      return INT_LIT_TERMS[n]
    }
    return SmtTerm(
      isBool: false, text: "(\(CAST_INT) \(normalized))", integer: normalized)
  case .at:
    guard let at = mode.at else { throw TlaUnsupportedError("@ outside EXCEPT") }
    return wrapIdv(at)
  case .tquant, .tsub, .fair:
    throw TlaProverError("Backend.Smtlib: Unsupported expression")
  case .lambda:
    throw TlaProverError("Type.Synthesize: Unexpected Lambda constructor")
  case .bang:
    throw TlaProverError("Type.Synthesize: Unexpected Bang constructor")
  default:
    throw TlaUnsupportedError("the expression")
  }
}

func getEntries(_ encoder: SmtEncoder, _ line: String) -> [SmtEntry] {
  encoder.flattener.takeIntroduced().map { .flattened($0) }
    + [.string(removeUnprimable(resolveTriggers(line, false)))]
}
