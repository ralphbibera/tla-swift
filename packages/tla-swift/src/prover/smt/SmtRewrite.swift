/// tla-ts src/prover/smt/rewrite.ts

// The options of Smtlib.preprocess that tlapm's --debug flags set.
struct SmtEncoding {
  var isArithmetic: Bool = true
  var rewriteLevel: Int = 2
  var isSetExtensional: Bool = true
  var isTyped: Bool = true
  /// Whether to look first for values that make a theorem false.
  var isRefuted: Bool = false
}

final class EncodingSession {
  var caseErrors: Int

  init(caseErrors: Int = 0) {
    self.caseErrors = caseErrors
  }
}

struct SmtMode {
  var isOmitted: Bool
  var polarity: Polarity
  var at: String?
  var depth: Int
}

struct Term {
  var isBool: Bool
  var text: String
  var integer: String?
  var type: Type?

  init(isBool: Bool, text: String, integer: String? = nil, type: Type? = nil) {
    self.isBool = isBool
    self.text = text
    self.integer = integer
    self.type = type
  }
}

enum SmtBinding {
  case constant(symbol: String, type: Type?)
  case variable(name: String, symbol: String, primed: String, type: Type?, primedType: Type?)
  case `operator`(symbol: String, arity: Int)
  case secondOrder(name: String, shapes: [Int])
  case unsupported(reason: String)
}

final class Env {
  let base: [SmtBinding]?
  let baseLen: Int
  let binding: SmtBinding?
  let rest: Env?
  let localLen: Int

  init(
    base: [SmtBinding]?, baseLen: Int, binding: SmtBinding?, rest: Env?, localLen: Int
  ) {
    self.base = base
    self.baseLen = baseLen
    self.binding = binding
    self.rest = rest
    self.localLen = localLen
  }
}

func createBaseEnv(_ base: [SmtBinding]) -> Env {
  Env(base: base, baseLen: base.count, binding: nil, rest: nil, localLen: 0)
}

struct SmtEncoder {
  let session: EncodingSession
  let encoding: SmtEncoding
  let flattener: Flattener
  let anonymous = OrderedMap<String, Int>()
  let recordFields = OrderedMap<String, RecordFields>()
  let setTypes = OrderedMap<String, Type>()
  let context: SmtContext
  let declared = OrderedMap<String, Identifier>()

  init(session: EncodingSession, encoding: SmtEncoding) {
    self.session = session
    self.encoding = encoding
    self.flattener = createFlattener()
    self.context = smtCreateContext()
  }
}

private let unsupportedOperands: Set<ProofBuiltin> = [
  .prime, .strongPrime, .leadsto, .enabled, .unchanged, .cdot, .actplus, .boxTrue, .boxFalse,
  .diamond, .divides, .irregular,
]

private let arithmetic: Set<ProofBuiltin> = [.plus, .minus, .times, .uminus]

func getSetType(_ element: Type) -> Type { .set(element) }

private func getRecordFieldType(_ type: Type, _ field: String) -> Type? {
  if case .record(let fields) = type {
    return fields.first { $0.name == field }?.type
  }
  return nil
}

func getFieldType(_ type: Type, _ field: String) -> Type? {
  if case .fun(let domain, let range) = type, case .string = domain { return range }
  return getRecordFieldType(type, field)
}

func getComponentType(_ type: Type, _ args: [Expr]) -> Type? {
  if args.count != 1 { return nil }
  let arg = args[0]
  if case .string(let value) = arg.core { return getRecordFieldType(type, value) }
  if case .num(let integer, let fraction) = arg.core, fraction.isEmpty,
    case .product(let items) = type, let index = Int(integer), index >= 1, index <= items.count
  {
    return items[index - 1]
  }
  return nil
}

private func getBuiltinType(_ builtin: ProofBuiltin, _ types: [Type]) -> Type? {
  guard let first = types.first else { return nil }
  switch builtin {
  case .range:
    return getSetType(int)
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
    if case .product = first { return getSetType(int) }
    if case .record = first { return getSetType(string) }
    return nil
  default:
    return nil
  }
}

private func toBool(_ term: Term) -> String {
  term.isBool ? term.text : "(= \(resolveTriggers(term.text, true)) \(ttIdv))"
}

func toIdv(_ term: Term) -> String {
  term.isBool ? "(\(castBool) \(resolveTriggers(term.text, true)))" : term.text
}

func wrapBool(_ text: String) -> Term { Term(isBool: true, text: text) }
func wrapIdv(_ text: String, _ type: Type? = nil) -> Term {
  Term(isBool: false, text: text, type: type)
}
private func wrapInteger(_ text: String) -> Term {
  Term(isBool: false, text: "(\(castInt) \(text))", integer: text)
}

func getTypedOnly(_ encoder: SmtEncoder, _ type: Type?) -> Type? {
  encoder.encoding.isTyped ? type : nil
}

func getType(_ term: Term) -> Type {
  if term.isBool { return bool }
  if term.integer != nil { return int }
  return term.type ?? idv
}

func getTyped(_ symbol: String, _ type: Type?) -> Term {
  if case .int? = type { return wrapInteger(symbol) }
  if case .bool? = type { return wrapBool(symbol) }
  return wrapIdv(symbol, type)
}

// Deviation from tlapm: it leaves a Bool component an Idv that it then uses as a Bool.
func project(_ text: String, _ type: Type) -> Term {
  if case .int = type {
    return Term(isBool: false, text: text, integer: "(\(projInt) \(text))")
  }
  return wrapIdv(text, { if case .bool = type { return nil } else { return type } }())
}

func getElementType(_ term: Term) -> Type? {
  let type = getType(term)
  if case .set(let element) = type { return element }
  return nil
}

func getBinding(_ env: Env?, _ index: Int) throws -> SmtBinding {
  guard let current = env, index >= 1 else {
    throw TlaUnsupportedError("a reference outside the obligation")
  }
  if index <= current.localLen {
    var found: Env? = current
    var step = 1
    while step < index && found != nil {
      found = found?.rest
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

func push(_ env: Env?, _ binding: SmtBinding) -> Env {
  Env(
    base: env?.base, baseLen: env?.baseLen ?? 0, binding: binding, rest: env,
    localLen: (env?.localLen ?? 0) + 1)
}

private let untypedDeclBinding: SmtBinding = .unsupported(reason: "a declaration without a type")

private func inferType(
  _ encoder: SmtEncoder, _ expression: Expr, _ env: Env?, _ mode: SmtMode, _ depth: Int
) throws -> Type? {
  var inner = env
  for _ in 0..<depth {
    inner = push(inner, untypedDeclBinding)
  }
  do {
    let innerEncoder = createEncoder(
      EncodingSession(caseErrors: encoder.session.caseErrors), encoder.encoding)
    return getType(try encode(innerEncoder, expression, inner, mode))
  } catch is TlaError {
    return nil
  }
}

func searchDeclarationType(
  _ encoder: SmtEncoder, _ expression: Expr, _ isPositive: Bool, _ env: Env?, _ mode: SmtMode,
  _ primed: String? = nil
) throws -> Type? {
  if !encoder.encoding.isTyped { return nil }
  let search = SmtTypeSearch(
    infer: { inner, depth in
      try inferType(
        encoder, inner, env, mode, primed == nil ? depth + 1 : depth)
    },
    isTarget: { inner, depth in
      if let primed {
        if case .opaque(let name) = inner.core { return name == primed }
        return false
      }
      if case .ix(let index) = inner.core { return index == depth + 1 }
      return false
    })
  return try searchType(search, isPositive, expression)
}

func getFree(_ text: String, _ depth: Int) throws -> [String] {
  let units = Array(text.utf16)
  let variables = OrderedSet(
    getVariableMatches(units).map { match in
      String(decoding: units[match.start..<match.end], as: UTF16.self)
    })
  return try ArraySort.sort(variables.filter { getDepth($0) < depth }) {
    getDepth($0) - getDepth($1)
  }
}

func getUniqueName(_ encoder: SmtEncoder, _ name: String) -> String {
  let identifier = encoder.context.adjoinPermanent(name)
  encoder.declared.set(identifier.name, identifier)
  return identifier.name
}

func clearPolarity(_ mode: SmtMode) -> SmtMode {
  if mode.polarity == .neither { return mode }
  var copy = mode
  copy.polarity = .neither
  return copy
}

func invert(_ mode: SmtMode) -> SmtMode {
  var copy = mode
  switch mode.polarity {
  case .positive: copy.polarity = .negative
  case .negative: copy.polarity = .positive
  case .neither: copy.polarity = .neither
  }
  return copy
}

func encodeIdv(
  _ encoder: SmtEncoder, _ expression: Expr, _ env: Env?, _ mode: SmtMode
) throws -> String {
  toIdv(try encode(encoder, expression, env, clearPolarity(mode)))
}

func encodeBool(
  _ encoder: SmtEncoder, _ expression: Expr, _ env: Env?, _ mode: SmtMode
) throws -> String {
  toBool(try encode(encoder, expression, env, mode))
}

// tlapm's Rewrite encodes each Ditto's copy of a domain, so each copy flattens again.
private func encodeDomains(
  _ encoder: SmtEncoder, _ bounds: [ProofBound], _ env: Env?, _ mode: SmtMode
) throws -> [Term?] {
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
  _ encoder: SmtEncoder, _ bounds: [ProofBound], _ env: Env?, _ mode: SmtMode,
  _ construct: String
) throws -> [Term] {
  try encodeDomains(encoder, bounds, env, mode).map { domain in
    guard let domain else { throw TlaUnsupportedError("\(construct) without a domain") }
    return domain
  }
}

func getSetResult(
  _ encoder: SmtEncoder, _ domains: [Term], _ getResult: ([Type]) -> Type
) -> Type? {
  let elements = domains.map(getElementType)
  guard encoder.encoding.isTyped, elements.allSatisfy({ $0 != nil }) else { return nil }
  return getResult(elements.compactMap { $0 })
}

func bindVariables(
  _ names: [String], _ env: Env?, _ mode: SmtMode, _ types: [Type?] = []
) -> (variables: [String], env: Env?, mode: SmtMode) {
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

// Deviation from tlapm: it types a Ditto without a cast or as Set(t), and Z3 rejects either.
private func getBoundTypes(
  _ encoder: SmtEncoder, _ expression: Expr, _ domains: [Term?], _ env: Env?,
  _ mode: SmtMode
) throws -> [Type?] {
  guard case .quant(let quantifier, let bounds, let body) = expression.core else { return [] }
  var types: [Type?] = []
  var last: Type?
  for (index, bound) in bounds.enumerated() {
    let domain = domains[index]
    func next(_ type: Type?) -> Type? {
      types.append(type)
      last = type
      return type
    }
    let type: Type?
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
  _ encoder: SmtEncoder, _ expression: Expr, _ quantifier: ProofQuantifier,
  _ bounds: [ProofBound], _ body: Expr, _ index: Int, _ env: Env?, _ mode: SmtMode,
  _ types: [Type?]
) throws -> Type? {
  let rest = Array(bounds[(index + 1)...])
  let scope: Expr
  if rest.isEmpty {
    scope = body
  } else {
    scope = expression.with(.quant(quantifier, bounds: rest, body: body))
  }
  let names = Array(bounds[..<index]).map(\.name)
  let outer = bindVariables(names, env, mode, types)
  return try searchDeclarationType(encoder, scope, quantifier == .forall, outer.env, outer.mode)
}

func encodeQuantifier(
  _ encoder: SmtEncoder, _ expression: Expr, _ env: Env?, _ mode: SmtMode
) throws -> String {
  guard case .quant(let quantifier, let bounds, let bodyExpression) = expression.core else {
    throw TlaUnsupportedError("a non-quantifier")
  }
  let domains = try encodeDomains(encoder, bounds, env, mode)
  let types =
    encoder.encoding.isTyped
    ? try getBoundTypes(encoder, expression, domains, env, mode) : []
  let bound = bindVariables(bounds.map(\.name), env, mode, types)
  let body = try encodeBool(encoder, bodyExpression, bound.env, bound.mode)
  var guards: [String] = []
  for (index, variable) in bound.variables.enumerated() {
    guard let domain = domains[index] else { continue }
    guards.append(
      "(\(mem) \(toIdv(getTyped(variable, index < types.count ? types[index] : nil))) \(toIdv(domain)))"
    )
  }
  let binders = getBinders(bound.variables)
  if quantifier == .forall {
    let guarded = guards.isEmpty ? body : "(=> \(conjoin(guards)) \(body))"
    return "(forall (\(binders)) \(guarded))"
  }
  return "(exists (\(binders)) \(conjoin(guards + [body])))"
}

func getSorts(_ count: Int, _ free: [String]) -> [String] {
  Array(repeating: "Idv", count: count)
    + free.map { getVariableSort($0) ?? "Idv" }
}

func encodeSetSt(
  _ encoder: SmtEncoder, _ expression: Expr, _ env: Env?, _ mode: SmtMode
) throws -> Term {
  guard case .setSt(let name, let domainExpr, let bodyExpr) = expression.core else {
    throw TlaUnsupportedError("a non-SetSt")
  }
  let domain = try encode(encoder, domainExpr, env, clearPolarity(mode))
  let bound = bindVariables([name], env, clearPolarity(mode))
  let body = try encodeBool(encoder, bodyExpr, bound.env, bound.mode)
  let free = try getFree(body, mode.depth)
  let symbol = encoder.flattener.flatten(
    "SetSt", body, Site(depth: mode.depth, isOmitted: mode.isOmitted),
    { name, _ in getSetStAxioms(name, free, body, bound.variables[0]) },
    getSorts(1, free))
  return wrapIdv(
    call(symbol, [toIdv(domain)] + free),
    getSetResult(encoder, [domain], { elements in getSetType(elements[0]) }))
}

func encodeSetOf(
  _ encoder: SmtEncoder, _ expression: Expr, _ env: Env?, _ mode: SmtMode
) throws -> Term {
  guard case .setOf(let elementExpr, let bounds) = expression.core else {
    throw TlaUnsupportedError("a non-SetOf")
  }
  let domains = try getDomains(encoder, bounds, env, mode, "a set of values")
  let bound = bindVariables(bounds.map(\.name), env, clearPolarity(mode))
  let element = try encode(encoder, elementExpr, bound.env, clearPolarity(bound.mode))
  let text = toIdv(element)
  let free = try getFree(text, mode.depth)
  let count = domains.count
  let symbol = encoder.flattener.flatten(
    "SetOf_\(count)", text, Site(depth: mode.depth, isOmitted: mode.isOmitted),
    { name, _ in getSetOfAxioms(name, free, text, bound.variables) },
    getSorts(count, free))
  return wrapIdv(
    call(symbol, domains.map(toIdv) + free),
    getSetResult(encoder, domains, { _ in getSetType(getType(element)) }))
}

// Deviation from tlapm: it builds each component from Ix 1, which is the previous component.
func encodeFunction(
  _ encoder: SmtEncoder, _ expression: Expr, _ env: Env?, _ mode: SmtMode
) throws -> Term {
  guard case .fcn(let bounds, let bodyExpr) = expression.core else {
    throw TlaUnsupportedError("a non-Fcn")
  }
  let terms = try getDomains(encoder, bounds, env, mode, "a function")
  let domains = terms.map(toIdv)
  let domain =
    domains.count == 1
    ? domains[0] : call(tla("Product_\(domains.count)"), domains)
  let variable = getVariable(domains.count == 1 ? bounds[0].name : "x", mode.depth)
  var inner = clearPolarity(mode)
  inner.depth += 1
  let components = bindVariables(
    domains.count == 1 ? [] : bounds.map(\.name), env, inner)
  let bodyEnv: Env?
  if domains.count == 1 {
    bodyEnv = push(env, .constant(symbol: variable, type: nil))
  } else {
    bodyEnv = components.env
  }
  let term = try encode(encoder, bodyExpr, bodyEnv, clearPolarity(components.mode))
  let body = toIdv(term)
  let definitions = components.variables.enumerated().map { index, component in
    "(\(component) (\(funApp) \(variable) \(getNumeral(index + 1, encoder.encoding.isArithmetic))))"
  }
  // tlapm prints a LET's definitions last first, and N_axiomatize visits them in order.
  let value =
    domains.count == 1
    ? body : "(let (\(definitions.reversed().joined(separator: " "))) \(body))"
  let free = try getFree(value, mode.depth)
  let flattenVisit =
    domains.count == 1
    ? body : "(let (\(definitions.joined(separator: " "))) \(body))"
  let symbol = encoder.flattener.flatten(
    "FunFcn", flattenVisit, Site(depth: mode.depth, isOmitted: mode.isOmitted),
    { name, axioms in getFunctionAxioms(name, free, value, variable, axioms) },
    getSorts(1, free))
  let setResult = getSetResult(encoder, terms) { elements in
    let domainType: Type = elements.count == 1 ? elements[0] : .product(elements)
    return .fun(domainType, getType(term))
  }
  return wrapIdv(call(symbol, [domain] + free), setResult)
}

// Deviation from tlapm: it sorts this variable Int in the body but Idv in ChooseDef.
func encodeChoose(
  _ encoder: SmtEncoder, _ expression: Expr, _ env: Env?, _ mode: SmtMode
) throws -> Term {
  guard case .choose(let name, let domainExpr, let bodyExpr) = expression.core else {
    throw TlaUnsupportedError("a non-Choose")
  }
  let bound = bindVariables([name], env, clearPolarity(mode))
  let variable = bound.variables[0]
  let domain: String?
  if let domainExpr {
    domain = "(\(mem) \(variable) \(try encodeIdv(encoder, domainExpr, env, mode)))"
  } else {
    domain = nil
  }
  let predicate = try encodeBool(encoder, bodyExpr, bound.env, bound.mode)
  let body = domain.map { conjoin([$0, predicate]) } ?? predicate
  let free = try getFree(body, mode.depth)
  let symbol = encoder.flattener.flatten(
    "Choose", body, Site(depth: mode.depth, isOmitted: mode.isOmitted),
    { name, _ in getChooseAxioms(name, free, body, variable) },
    getSorts(0, free))
  return wrapIdv(call(symbol, free))
}

private func encodeEquality(
  _ encoder: SmtEncoder, _ args: [Expr], _ env: Env?, _ mode: SmtMode, _ isNegated: Bool
) throws -> String {
  let left = try encode(encoder, args[0], env, clearPolarity(mode))
  let right = try encode(encoder, args[1], env, clearPolarity(mode))
  let type = getType(left)
  let polarity: Polarity? = encoder.encoding.isSetExtensional ? mode.polarity : nil
  if !encoder.encoding.isTyped || !isSameType(type, getType(right)) {
    return smtGetEquality(toIdv(left), toIdv(right), polarity, isNegated)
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
    encoder.setTypes.set(name, type)
    return smtGetEquality(left.text, right.text, polarity, isNegated, tla(name))
  }
  return smtGetEquality(left.text, right.text, polarity, isNegated)
}

private func getSelectionTest(
  _ encoder: SmtEncoder, _ test: Expr, _ env: Env?, _ mode: SmtMode
) throws -> (body: String, variable: String) {
  var lambdaBody: Expr?
  var lambdaName: String?
  if case .lambda(let params, let body) = test.core, params.count == 1 {
    lambdaName = params[0].name
    lambdaBody = body
  }
  let bound = bindVariables([lambdaName ?? "x1"], env, clearPolarity(mode))
  let bodyExpression: Expr
  if let lambdaBody {
    bodyExpression = lambdaBody
  } else {
    let shifted = try shiftExpr(1, test)
    bodyExpression = Expr(.apply(operator: shifted, args: [Expr(.ix(1))]))
  }
  let body = try encodeBool(encoder, bodyExpression, bound.env, bound.mode)
  return (body, bound.variables[0])
}

func encodeBuiltin(
  _ encoder: SmtEncoder, _ builtin: ProofBuiltin, _ args: [Expr], _ env: Env?,
  _ mode: SmtMode
) throws -> Term {
  func getTerms() throws -> [Term] {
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
      "(=> \(try encodeBool(encoder, args[0], env, invert(mode))) \(try encodeBool(encoder, args[1], env, mode)))"
    )
  case .equiv:
    let items = try args.map { try encodeBool(encoder, $0, env, clearPolarity(mode)) }
    return wrapBool("(= \(items.joined(separator: " ")))")
  case .neg:
    return wrapBool("(not \(try encodeBool(encoder, args[0], env, invert(mode))))")
  case .eq:
    return wrapBool(try encodeEquality(encoder, args, env, mode, false))
  case .neq:
    return wrapBool(try encodeEquality(encoder, args, env, mode, true))
  case .mem:
    return wrapBool(call(mem, try encodeArgs()))
  case .notmem:
    return wrapBool("(not \(call(mem, try encodeArgs())))")
  case .subseteq:
    return wrapBool(call(subsetEq, try encodeArgs()))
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
      return wrapBool(call(intLteq, operands))
    }
    // tlapm's Rewrite copies the operands before Flatten, which flattens each copy again.
    let distinctOperands = order(try encodeArgs())
    return wrapBool(
      "(and \(call(intLteq, operands)) (distinct \(distinctOperands.joined(separator: " "))))")
  case .selectSeq:
    let test = try getSelectionTest(encoder, args[1], env, mode)
    let free = try getFree(test.body, mode.depth)
    let symbol = encoder.flattener.flatten(
      "SelectSeq", test.body, Site(depth: mode.depth, isOmitted: mode.isOmitted),
      { name, _ in
        getSelectSeqAxioms(
          name, free, test.body, test.variable, encoder.encoding.isArithmetic)
      },
      getSorts(1, free))
    return wrapIdv(call(symbol, [try encodeIdv(encoder, args[0], env, mode)] + free))
  case .unprimable:
    var term = try encode(encoder, args[0], env, clearPolarity(mode))
    term.text = "(\(unprimable) \(term.text))"
    return term
  default:
    guard let symbol = builtinSymbols[builtin] else {
      if unsupportedOperands.contains(builtin) {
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
    if arithmetic.contains(builtin) && integers.count == terms.count {
      return wrapInteger(call(tla("TInt\(builtin.rawValue)"), integers))
    }
    return wrapIdv(
      call(symbol, terms.map(toIdv)),
      getBuiltinType(builtin, terms.map(getType)))
  }
}
