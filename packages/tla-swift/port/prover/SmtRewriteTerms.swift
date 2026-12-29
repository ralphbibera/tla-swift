/// tla-ts src/prover/smt/rewrite.ts

private struct NestedContext {
  var env: Env?
  var mode: SmtMode
  var wrappers: [(String) -> String]
}

private func encodeReference(
  _ encoder: SmtEncoder, _ binding: SmtBinding, _ args: [Expr], _ env: Env?, _ mode: SmtMode
) throws -> Term {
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
      } else if case .ix(let ixIndex) = arg.core {
        let argument = try getBinding(env, ixIndex)
        switch argument {
        case .operator(let symbol, _):
          operands.append((false, symbol))
        default:
          throw TlaUnsupportedError("an operator argument that isn't a LAMBDA")
        }
      } else if case .lambda(let params, let body) = arg.core {
        let bound = bindVariables(params.map(\.name), env, clearPolarity(mode))
        operands.append((false, try encodeIdv(encoder, body, bound.env, bound.mode)))
      } else {
        throw TlaUnsupportedError("an operator argument that isn't a LAMBDA")
      }
    }
    let firstOrder = operands.filter(\.isFirstOrder).map(\.text)
    let higherOrder = operands.filter { !$0.isFirstOrder }.map(\.text)
    let higherText = higherOrder.joined(separator: " ")
    let free = try getFree(higherText, mode.depth)
    let symbol = encoder.flattener.flatten(
      "", higherText, Site(depth: mode.depth, isOmitted: mode.isOmitted), { _, _ in [] },
      getSorts(firstOrder.count, free), name)
    return wrapIdv(call(symbol, firstOrder + free))
  case .unsupported(let reason):
    throw TlaUnsupportedError(reason)
  }
}

private func getPrimed(_ env: Env?, _ name: String) throws -> Term {
  if env == nil {
    throw TlaUnsupportedError("a primed declaration that isn't a variable")
  }
  var current: Env? = env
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
  _ encoder: SmtEncoder, _ name: String, _ args: [Expr], _ env: Env?, _ mode: SmtMode
) throws -> Term {
  if name == "IsAFcn" && args.count == 1 {
    return wrapBool("(\(funIsafcn) \(try encodeIdv(encoder, args[0], env, mode)))")
  }
  if args.isEmpty && name.hasSuffix("#prime") {
    return try getPrimed(env, String(decoding: name.utf16.dropLast(6), as: UTF16.self))
  }
  let anonymousName = args.isEmpty ? "Anon_OPAQUE_\(name)" : "Anon_\(name)"
  encoder.anonymous.set(anonymousName, args.count)
  var encoded: [String] = []
  for arg in args { encoded.append(try encodeIdv(encoder, arg, env, mode)) }
  return wrapIdv(call(tla(anonymousName), encoded))
}

private func encodeExcept(
  _ encoder: SmtEncoder, _ expression: Expr, _ env: Env?, _ mode: SmtMode
) throws -> String {
  guard case .except(let function, let specs) = expression.core else {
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
      // tlapm's Elab.desugar repeats the key in the value it updates, and Flatten counts both.
      let innerValue = trail.count > 1 ? try encodeKey() : key
      let inner = try update(
        "(\(funApp) \(value) \(innerValue))", Array(trail.dropFirst()))
      return "(\(funExcept) \(value) \(key) \(inner))"
    }
    base = try update(base, spec.trail)
  }
  return base
}

// Deviation from tlapm: it gives [a_b |-> x, c |-> y] and [a |-> x, b_c |-> y] the same symbol.
private func getRecordSuffix(_ encoder: SmtEncoder, _ fields: [String]) -> String {
  let joined = fields.joined(separator: "_")
  let known = encoder.recordFields.get(joined)
  let isShared =
    known.map {
      !$0.fields.joined(separator: " ").utf16.elementsEqual(fields.joined(separator: " ").utf16)
    } ?? false
  let suffix = isShared ? fields.map { "\($0)." }.joined() : joined
  if !encoder.recordFields.has(suffix) {
    encoder.recordFields.set(suffix, RecordFields(suffix: suffix, fields: fields))
  }
  return suffix
}

private func getCaseError(_ encoder: SmtEncoder) -> String {
  encoder.session.caseErrors += 1
  let name = "Anon_incomplete_case_error_\(encoder.session.caseErrors)"
  encoder.anonymous.set(name, 0)
  return tla(name)
}

private func encodeCase(
  _ encoder: SmtEncoder, _ expression: Expr, _ env: Env?, _ mode: SmtMode
) throws -> Term {
  guard case .caseOf(let arms, let otherExpr) = expression.core else {
    throw TlaUnsupportedError("a non-Case")
  }
  var bodies: [Term] = []
  for arm in arms { bodies.append(try encode(encoder, arm.body, env, mode)) }
  let other: Term
  if let otherExpr {
    other = try encode(encoder, otherExpr, env, mode)
  } else {
    other = wrapIdv(getCaseError(encoder))
  }
  let type = getType(other)
  let isUniform = bodies.allSatisfy { isSameType(getType($0), type) }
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
    return Term(isBool: false, text: "(\(castInt) \(integer))", integer: integer)
  }
  func convert(_ term: Term) -> String { isBool ? term.text : toIdv(term) }
  var text = convert(other)
  var index = arms.count - 1
  while index >= 0 {
    let condition = try encodeBool(encoder, arms[index].condition, env, mode)
    text = "(ite \(condition) \(convert(bodies[index])) \(text))"
    index -= 1
  }
  return Term(isBool: isBool, text: text, type: isUniform ? other.type : nil)
}

func declareConstant(
  _ encoder: SmtEncoder, _ hyp: FreshHyp, _ guarded: Expr?, _ rest: Sequent, _ env: Env?,
  _ mode: SmtMode
) throws -> (type: Type?, getGuard: (String) -> String?) {
  let domain: Term?
  if let guarded {
    domain = try encode(encoder, guarded, env, clearPolarity(mode))
  } else {
    domain = nil
  }
  let type: Type?
  if let domain, hyp.domainVisibility == .visible {
    type = getElementType(domain)
  } else {
    type = try searchDeclarationType(
      encoder, Expr(.sequent(rest)), true, env, mode)
  }
  return (
    type,
    { symbol in
      guard let domain else { return nil }
      return "(\(mem) \(toIdv(getTyped(symbol, type))) \(toIdv(domain)))"
    }
  )
}

private func hypKindName(_ hyp: Hyp) -> String {
  switch hyp.core {
  case .fresh: return "Fresh"
  case .flex: return "Flex"
  case .defn: return "Defn"
  case .fact: return "Fact"
  }
}

private func encodeSequent(
  _ encoder: SmtEncoder, _ sequent: Sequent, _ env: Env?, _ mode: SmtMode
) throws -> String {
  var state = NestedContext(env: env, mode: mode, wrappers: [])
  for (index, hyp) in sequent.context.enumerated() {
    switch hyp.core {
    case .fresh(let fresh):
      let (name, shape, level, domain) = (fresh.name, fresh.shape, fresh.level, fresh.domain)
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
      let restContext =
        index + 1 < sequent.context.count
        ? Array(sequent.context[(index + 1)...]) : []
      let rest = Sequent(context: restContext, active: sequent.active)
      let declared = try declareConstant(encoder, fresh, domain, rest, state.env, state.mode)
      let bound = bindVariables([name], state.env, state.mode, [declared.type])
      let variable = bound.variables[0]
      let guardText = declared.getGuard(variable)
      state.env = bound.env
      state.mode = bound.mode
      state.wrappers.append { body in
        let guarded = guardText.map { "(=> \($0) \(body))" } ?? body
        return "(forall (\(getBinders([variable]))) \(guarded))"
      }
    case .fact(let hypothesis):
      let fact: String?
      if hypothesis.visibility == .visible {
        fact = try encodeBool(encoder, hypothesis.expression, state.env, invert(state.mode))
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

private let emptyExprArgs: [Expr] = []
private let boolTrueTerm = Term(isBool: true, text: "true")
private let boolFalseTerm = Term(isBool: true, text: "false")
private let intLitTerms: [Term] = (0..<33).map { n in
  let s = String(n)
  return Term(isBool: false, text: "(\(castInt) \(s))", integer: s)
}

private func normalizeDecimalInt(_ raw: String) -> String {
  let units = Array(raw.utf16)
  let len = units.count
  if len == 1 { return raw }
  if units.first != 48 { return raw }
  var i = 1
  while i < len - 1 && units[i] == 48 { i += 1 }
  return String(decoding: units[i...], as: UTF16.self)
}

private func smtExprKindName(_ expression: Expr) -> String {
  switch expression.core {
  case .ix: return "Ix"
  case .opaque: return "Opaque"
  case .internal: return "Internal"
  case .lambda: return "Lambda"
  case .sequent: return "Sequent"
  case .bang: return "Bang"
  case .apply: return "Apply"
  case .with: return "With"
  case .ifThenElse: return "If"
  case .list: return "List"
  case .letIn: return "Let"
  case .quant: return "Quant"
  case .tquant: return "Tquant"
  case .choose: return "Choose"
  case .setSt: return "SetSt"
  case .setOf: return "SetOf"
  case .setEnum: return "SetEnum"
  case .product: return "Product"
  case .tuple: return "Tuple"
  case .fcn: return "Fcn"
  case .fcnApp: return "FcnApp"
  case .arrow: return "Arrow"
  case .rect: return "Rect"
  case .record: return "Record"
  case .except: return "Except"
  case .dot: return "Dot"
  case .sub: return "Sub"
  case .tsub: return "Tsub"
  case .fair: return "Fair"
  case .caseOf: return "Case"
  case .string: return "String"
  case .num: return "Num"
  case .at: return "At"
  case .parens: return "Parens"
  }
}

func encode(_ encoder: SmtEncoder, _ expression: Expr, _ env: Env?, _ mode: SmtMode) throws -> Term
{
  switch expression.core {
  case .ix(let index):
    return try encodeReference(encoder, try getBinding(env, index), emptyExprArgs, env, mode)
  case .internal(let builtin):
    switch builtin {
    case .true: return boolTrueTerm
    case .false: return boolFalseTerm
    case .boolean: return wrapIdv(boolSet, getTypedOnly(encoder, getSetType(bool)))
    case .string: return wrapIdv(strSet, getTypedOnly(encoder, getSetType(string)))
    case .nat: return wrapIdv(natSet, getTypedOnly(encoder, getSetType(int)))
    case .int: return wrapIdv(intSet, getTypedOnly(encoder, getSetType(int)))
    case .real, .infinity:
      throw TlaProverError("Encode.Standardize: Unexpected builtin '\(builtin.rawValue)'")
    default:
      throw TlaProverError("Type.Synthesize: Unexpected builtin")
    }
  case .apply(let operatorExpr, let args):
    if case .internal(let builtin) = operatorExpr.core {
      return try encodeBuiltin(encoder, builtin, args, env, mode)
    }
    if case .ix(let index) = operatorExpr.core {
      return try encodeReference(encoder, try getBinding(env, index), args, env, mode)
    }
    if case .opaque(let name) = operatorExpr.core {
      return try encodeOpaque(encoder, name, args, env, mode)
    }
    if case .lambda = operatorExpr.core {
      let normalized = try normalizeApply(operatorExpr, args)
      return try encode(
        encoder, Expr(normalized),
        env, mode)
    }
    throw TlaUnsupportedError("an application of \(smtExprKindName(operatorExpr))")
  case .sequent(let sequent):
    return wrapBool(try encodeSequent(encoder, sequent, env, mode))
  case .with(let inner, _), .parens(let inner, _):
    return try encode(encoder, inner, env, mode)
  case .ifThenElse(let conditionExpr, let consequentExpr, let alternativeExpr):
    let condition = try encodeBool(encoder, conditionExpr, env, mode)
    let consequent = try encode(encoder, consequentExpr, env, mode)
    let alternative = try encode(encoder, alternativeExpr, env, mode)
    if let consequentInt = consequent.integer, let alternativeInt = alternative.integer {
      let integer = "(ite \(resolveTriggers(condition, true)) \(consequentInt) \(alternativeInt))"
      return Term(isBool: false, text: "(\(castInt) \(integer))", integer: integer)
    }
    if consequent.isBool && alternative.isBool {
      return wrapBool("(ite \(condition) \(consequent.text) \(alternative.text))")
    }
    let type: Type? =
      encoder.encoding.isTyped
        && isSameType(getType(consequent), getType(alternative))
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
    return try encodeOpaque(encoder, name, emptyExprArgs, env, mode)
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
    let sym = len < setEnumSyms.count ? setEnumSyms[len] : tla("SetEnum_\(len)")
    let innerMode = clearPolarity(mode)
    if !encoder.encoding.isTyped {
      if len == 0 { return wrapIdv(sym) }
      if len == 1 {
        return wrapIdv("(\(sym) \(toIdv(try encode(encoder, raw[0], env, innerMode))))")
      }
      var args: [String] = []
      args.reserveCapacity(len)
      for i in 0..<len { args.append(toIdv(try encode(encoder, raw[i], env, innerMode))) }
      return wrapIdv("(\(sym) \(args.joined(separator: " ")))")
    }
    let elements = try raw.map { try encode(encoder, $0, env, innerMode) }
    let types = elements.map(getType)
    let firstType = types.first ?? idv
    let type: Type? =
      types.allSatisfy { isSameType($0, firstType) }
      ? getSetType(firstType) : nil
    return wrapIdv(call(sym, elements.map(toIdv)), type)
  case .product(let raw):
    let len = raw.count
    let sym = len < productSyms.count ? productSyms[len] : tla("Product_\(len)")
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
    let sym = len < tupleSyms.count ? tupleSyms[len] : tla("Tuple_\(len)")
    let innerMode = clearPolarity(mode)
    if !encoder.encoding.isTyped {
      if len == 0 { return wrapIdv(sym) }
      if len == 1 {
        return wrapIdv("(\(sym) \(toIdv(try encode(encoder, raw[0], env, innerMode))))")
      }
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
    return wrapIdv(call(sym, elements.map(toIdv)), .product(elements.map(getType)))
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
      let sym = argLen < tupleSyms.count ? tupleSyms[argLen] : tla("Tuple_\(argLen)")
      argument = call(sym, args)
    }
    let text = "(\(funApp) \(toIdv(encodedFunction)) \(argument))"
    if !encoder.encoding.isTyped { return wrapIdv(text) }
    guard let component = getComponentType(getType(encodedFunction), rawArgs) else {
      return wrapIdv(text)
    }
    return project(text, component)
  case .arrow(let domainExpr, let rangeExpr):
    let innerMode = clearPolarity(mode)
    let dom = try encode(encoder, domainExpr, env, innerMode)
    let rng = try encode(encoder, rangeExpr, env, innerMode)
    let text = "(\(funSet) \(toIdv(dom)) \(toIdv(rng)))"
    if !encoder.encoding.isTyped { return wrapIdv(text) }
    return wrapIdv(
      text,
      getSetResult(
        encoder, [dom, rng],
        { elements in
          getSetType(.fun(elements[0], elements[1]))
        }))
  case .record(let fields), .rect(let fields):
    let isRecord: Bool
    if case .record = expression.core { isRecord = true } else { isRecord = false }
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
    let recordType: Type = .record(
      names.enumerated().map { index, name in
        SmtRecordFieldType(name: name, type: getType(values[index]))
      })
    return wrapIdv(call(sym, values.map(toIdv)), isRecord ? recordType : nil)
  case .except:
    return wrapIdv(try encodeExcept(encoder, expression, env, mode))
  case .dot(let recordExpr, let field):
    let record = try encode(encoder, recordExpr, env, clearPolarity(mode))
    let text = "(\(funApp) \(toIdv(record)) \(tlaStrLit(field)))"
    if !encoder.encoding.isTyped { return wrapIdv(text) }
    guard let component = getFieldType(getType(record), field) else {
      return wrapIdv(text)
    }
    return project(text, component)
  case .caseOf:
    return try encodeCase(encoder, expression, env, mode)
  case .string(let value):
    return wrapIdv(tlaStrLit(value), getTypedOnly(encoder, string))
  case .num(let integer, let fraction):
    if !fraction.isEmpty { throw TlaUnsupportedError("a real number") }
    // Deviation from tlapm: int_of_string fails the obligation for a literal above 2^62 - 1.
    let normalized = normalizeDecimalInt(integer)
    if !encoder.encoding.isArithmetic { return wrapIdv(tla("IntLit_\(normalized)")) }
    if normalized.utf16.count <= 2, let n = Int(normalized), n >= 0, n < intLitTerms.count {
      return intLitTerms[n]
    }
    return Term(
      isBool: false, text: "(\(castInt) \(normalized))", integer: normalized)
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
    throw TlaUnsupportedError("the expression \(smtExprKindName(expression))")
  }
}

func getEntries(_ encoder: SmtEncoder, _ line: String) -> [Entry] {
  encoder.flattener.takeIntroduced().map { .flattened($0) }
    + [.string(removeUnprimable(resolveTriggers(line, false)))]
}

func createEncoder(_ session: EncodingSession, _ encoding: SmtEncoding) -> SmtEncoder {
  SmtEncoder(session: session, encoding: encoding)
}
