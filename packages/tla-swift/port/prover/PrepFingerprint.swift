/// tla-ts src/prover/prep/fingerprint.ts

private let builtinNumbers: [ProofBuiltin] = [
  .true,
  .false,
  .implies,
  .equiv,
  .conj,
  .disj,
  .neg,
  .eq,
  .neq,
  .string,
  .boolean,
  .subset,
  .union,
  .domain,
  .subseteq,
  .mem,
  .notmem,
  .setminus,
  .cap,
  .cup,
  .prime,
  .strongPrime,
  .leadsto,
  .enabled,
  .unchanged,
  .cdot,
  .actplus,
  .diamond,
  .nat,
  .int,
  .real,
  .plus,
  .minus,
  .uminus,
  .times,
  .ratio,
  .quotient,
  .remainder,
  .exp,
  .infinity,
  .lteq,
  .lt,
  .gteq,
  .gt,
  .divides,
  .range,
  .seq,
  .len,
  .bSeq,
  .cat,
  .append,
  .head,
  .tail,
  .subSeq,
  .selectSeq,
  .oneArg,
  .extend,
  .print,
  .printT,
  .assert,
  .javaTime,
  .tlcGet,
  .tlcSet,
  .permutations,
  .sortSeq,
  .randomElement,
  .any,
  .toString,
  .unprimable,
  .irregular,
]

private let bullets: [Bullet: Int] = [.and: 0, .or: 1, .refs: 2]

private let quantifiers: [ProofQuantifier: Int] = [.forall: 0, .exists: 1]

private let modals: [Modal: Int] = [.box: 0, .dia: 1]

private let fairnessNumbers: [Fairness: Int] = [.weak: 0, .strong: 1]

// Flat integer encoding for fingerprint stack entries:
//   -1..-8  : unreferenced Hyp with label hypLabels[-tag]
//   -9      : Pragma
//   -10     : None
//   -11     : unreferenced Var
//   <= -16  : VarIndex(index = -tag - 15)
//   > 0     : HypIndex(index = tag >>> 1, isEnabledOnly = (tag & 1) === 1)
private let hypCon = -1
private let hypVar = -2
private let hypHyp = -3
private let identPragma = -9
private let identNone = -10
private let identVar = -11

private let hypLabels = [
  "", "CON", "VAR", "HYP", "CONSTANT", "STATE", "ACTION", "TEMPORAL", "Unknown",
]

private let levelHypTag: [ProofLevel: Int] = [
  .constant: -4,
  .state: -5,
  .action: -6,
  .temporal: -7,
  .unknown: -8,
]

private let ocamlEscapes: [UInt8: String] = [
  0x22: "\\\"",
  0x5c: "\\\\",
  0x0a: "\\n",
  0x09: "\\t",
  0x0d: "\\r",
  0x08: "\\b",
]

private let builtinLabels: [ProofBuiltin: String] = {
  var labels: [ProofBuiltin: String] = [
    .boxTrue: "$Box",
    .boxFalse: "$FakeBox",
  ]
  for (index, builtin) in builtinNumbers.enumerated() {
    labels[builtin] = "$\(index)"
  }
  return labels
}()

private func quoteString(_ value: String) -> String {
  var isPlainAscii = true
  for unit in value.utf16 {
    if unit < 0x20 || unit > 0x7e || unit == 0x22 || unit == 0x5c {
      isPlainAscii = false
      break
    }
  }
  if isPlainAscii { return "\"\(value)\"" }
  let bytes = Array(value.utf8)
  var result = "\""
  for byte in bytes {
    if let escaped = ocamlEscapes[byte] {
      result += escaped
    } else if byte < 0x20 || byte > 0x7e {
      let digits = String(byte)
      result += "\\" + String(repeating: "0", count: max(0, 3 - digits.count)) + digits
    } else {
      result.append(Character(UnicodeScalar(byte)))
    }
  }
  return result + "\""
}

private func isMethodArgument(_ argument: Expr) -> Bool {
  switch argument.core {
  case .num, .string: return true
  default: return false
  }
}

enum LegacyResults: String {
  case all
  case failures
  case none
}

struct ProofFingerprint {
  var key: String
  var failureKey: String?
  var legacyResults: LegacyResults
}

private let hypStrs: [String] = (0..<513).map { "$HYP(\($0))" }
private let prmStrs: [String] = (0..<129).map { "$PRM(\($0))" }
private let numStrs: [String] = (0..<513).map { String($0) }

private final class FingerprintComputer {
  let isComment: Bool
  let hasFrontends: Bool
  let isEnabledAlone: Bool
  var legacyResults: LegacyResults = .all
  var stack: [Int] = []
  var nextHyp = 1
  var nextVariable = 1

  init(_ purposeIsComment: Bool, _ frontends: OrderedSet<Prover>?) {
    isComment = purposeIsComment
    hasFrontends = !purposeIsComment && (frontends?.size ?? 0) > 0
    isEnabledAlone =
      hasFrontends && frontends?.size == 1 && (frontends?.has("expandenabled") ?? false)
  }

  func getEntry(_ index: Int) throws -> Int {
    let pos = stack.count - index
    guard pos >= 0 && pos < stack.count else { throw TlapmBugError() }
    return stack[pos]
  }

  func popVariables(_ count: Int) throws -> [Int] {
    let base = stack.count - count
    guard base >= 0 else { throw TlapmBugError() }
    let entries = Array(stack[base..<stack.count])
    stack.removeSubrange(base..<stack.count)
    return entries
  }

  func getVariableNumber(_ entry: Int) throws -> Int {
    if entry <= -16 { return -entry - 15 }
    if entry == identVar { return 0 }
    throw TlapmBugError()
  }

  func printList(_ items: [Expr], _ op: Expr? = nil) throws -> String {
    let len = items.count
    // tlapm prints a singleton pragma like an empty list.
    if len == 0 {
      legacyResults = .none
      return ""
    }
    if len == 1 { return try printExpr(items[0], op) }
    if len == 2 { return "\(try printExpr(items[0], op)),\(try printExpr(items[1]))" }
    var result = try printExpr(items[0], op)
    for index in 1..<len {
      result += ",\(try printExpr(items[index]))"
    }
    return result
  }

  // Deviation from tlapm: Omitting repeated and unbounded domains can reuse a proof for a different binder.
  func printBounds(_ entries: [Int], _ bounds: [ProofBound], _ isFcn: Bool, _ isQuant: Bool) throws
    -> String
  {
    let len = bounds.count
    var result = !isComment && (isFcn || len > 1) ? "\(len);" : ""
    for index in 0..<len {
      let domain = bounds[index].domain
      if isComment {
        guard case .domain = domain else { continue }
      }
      // OCaml evaluates the tail of Stack.popn first. tlapm reverses the result except in Quant.
      let position = isComment && !isQuant ? len - index - 1 : index
      let number = try getVariableNumber(entries[position])
      let value: String
      switch domain {
      case .domain(let expression): value = try printExpr(expression)
      case .noDomain: value = "NoDomain"
      case .ditto: value = "Ditto"
      }
      result += "\(number):\(value),"
    }
    return result
  }

  func printSingleBound(_ entry: Int, _ bound: ProofBound, _ isFcn: Bool) throws -> String {
    let domain = bound.domain
    let head = !isComment && isFcn ? "1;" : ""
    if isComment {
      guard case .domain = domain else { return head }
    }
    let number = try getVariableNumber(entry)
    let value: String
    switch domain {
    case .domain(let expression): value = try printExpr(expression)
    case .noDomain: value = "NoDomain"
    case .ditto: value = "Ditto"
    }
    return "\(head)\(number):\(value),"
  }

  func printNumbers(_ entries: [Int]) throws -> String {
    let len = entries.count
    var result = !isComment && len > 1 ? "\(len);" : ""
    for index in 0..<len {
      let number = try getVariableNumber(entries[isComment ? len - index - 1 : index])
      result += "\(number)."
    }
    return result
  }

  func printExpr(_ expression: Expr, _ op: Expr? = nil) throws -> String {
    switch expression.core {
    case .ix(let ix):
      let pos = stack.count - ix
      guard pos >= 0 && pos < stack.count else { throw TlapmBugError() }
      let ident = stack[pos]
      if ident > 0 {
        stack[pos] = ident & ~1
        let idx = Int(UInt32(bitPattern: Int32(truncatingIfNeeded: ident)) >> 1)
        return idx < hypStrs.count ? hypStrs[idx] : "$HYP(\(idx))"
      }
      if ident >= -8 {
        let index = nextHyp
        nextHyp += 1
        let isEnabledOp: Bool
        if isEnabledAlone, let op, case .internal(.enabled) = op.core {
          isEnabledOp = true
        } else {
          isEnabledOp = false
        }
        stack[pos] = (index << 1) | (isEnabledOp ? 1 : 0)
        return "$\(hypLabels[-ident])(\(index))"
      }
      if ident <= -16 {
        let idx = -ident - 15
        return idx < prmStrs.count ? prmStrs[idx] : "$PRM(\(idx))"
      }
      if ident == identVar {
        let index = nextVariable
        nextVariable += 1
        stack[pos] = -(index + 15)
        return index < prmStrs.count ? prmStrs[index] : "$PRM(\(index))"
      }
      if ident == identPragma { return "" }
      return "$V(\(ix)SHOULD_NOT_APPEAR)"
    case .opaque(let name):
      return name
    case .internal(let builtin):
      guard let label = builtinLabels[builtin] else { throw TlapmBugError() }
      return label
    case .lambda(let params, let body):
      let pLen = params.count
      if pLen == 1 {
        stack.append(identVar)
        let text = try printExpr(body)
        guard let e0 = stack.popLast() else { throw TlapmBugError() }
        return "$Lam(\(try getVariableNumber(e0)).\(text))"
      }
      for _ in 0..<pLen { stack.append(identVar) }
      let text = try printExpr(body)
      return "$Lam(\(try printNumbers(try popVariables(pLen)))\(text))"
    case .sequent(let inner):
      if isComment {
        let previousHyp = nextHyp
        let previousVariable = nextVariable
        nextHyp = 1
        nextVariable = 1
        let text = try printSequent(inner)
        nextHyp = previousHyp
        nextVariable = previousVariable
        return text
      }
      // Deviation from tlapm: Nested sequents share the outer scope and its numbering.
      return "$Sequent(\(try printSequent(inner)))"
    case .apply(let applyOp, let args):
      if isComment, case .ix(let ix) = applyOp.core, try getEntry(ix) == identPragma {
        return ""
      }
      return "$OpApp(\(try printExpr(applyOp));\(try printList(args, applyOp)))"
    case .with(let inner, _), .parens(let inner, _):
      return try printExpr(inner)
    case .ifThenElse(let condition, let consequent, let alternative):
      return
        "$If(\(try printExpr(condition)),\(try printExpr(consequent)),\(try printExpr(alternative)))"
    case .list(let bullet, let items):
      return "$List(\(bullets[bullet] ?? 0);\(try printList(items)))"
    case .letIn(let definitions, let body):
      var definitionsText = ""
      for definition in definitions {
        let defBody: Expr
        switch definition.core {
        case .operator(_, let inner, _), .bpragma(_, let inner, _):
          defBody = inner
        default:
          throw TlapmBugError()
        }
        definitionsText += "\(try printExpr(defBody))."
        stack.append(identVar)
      }
      let bodyText = try printExpr(body)
      // Deviation from tlapm: A proof of LET A == TRUE B == FALSE IN A must not prove IN B.
      let entries = try popVariables(definitions.count)
      if isComment { return definitionsText + bodyText }
      return "$Let(\(try printNumbers(entries));\(definitionsText)\(bodyText))"
    case .quant(let quantifier, let bounds, let body):
      let bLen = bounds.count
      let qNum = quantifiers[quantifier] ?? 0
      if bLen == 1 {
        stack.append(identVar)
        let text = try printExpr(body)
        guard let e0 = stack.popLast() else { throw TlapmBugError() }
        return "$Quant(\(qNum);\(try printSingleBound(e0, bounds[0], false)).\(text))"
      }
      for _ in 0..<bLen { stack.append(identVar) }
      let text = try printExpr(body)
      return
        "$Quant(\(qNum);\(try printBounds(try popVariables(bLen), bounds, false, true)).\(text))"
    case .tquant(let quantifier, let names, let body):
      let nLen = names.count
      let qNum = quantifiers[quantifier] ?? 0
      if nLen == 1 {
        stack.append(identVar)
        let text = try printExpr(body)
        guard let e0 = stack.popLast() else { throw TlapmBugError() }
        return "$Tquant(\(qNum)\(try getVariableNumber(e0)).\(text))"
      }
      for _ in 0..<nLen { stack.append(identVar) }
      let text = try printExpr(body)
      return "$Tquant(\(qNum)\(try printNumbers(try popVariables(nLen)))\(text))"
    case .choose(_, let domain, let body):
      stack.append(identVar)
      let text = try printExpr(body)
      guard let top = stack.popLast() else { throw TlapmBugError() }
      let number = try getVariableNumber(top)
      if let domain {
        return "$Bch(\(number):\(try printExpr(domain));\(text))"
      }
      return "$Ch(\(number):\(text))"
    case .setSt(_, let domain, let body):
      stack.append(identVar)
      let text = try printExpr(body)
      guard let top = stack.popLast() else { throw TlapmBugError() }
      let number = try getVariableNumber(top)
      return "$SSt(\(number):\(try printExpr(domain));\(text))"
    case .setOf(let element, let bounds):
      let bLen = bounds.count
      if bLen == 1 {
        stack.append(identVar)
        let text = try printExpr(element)
        guard let e0 = stack.popLast() else { throw TlapmBugError() }
        return "$Sof(\(try printSingleBound(e0, bounds[0], false)).\(text))"
      }
      for _ in 0..<bLen { stack.append(identVar) }
      let text = try printExpr(element)
      return "$Sof(\(try printBounds(try popVariables(bLen), bounds, false, false)).\(text))"
    case .fcn(let bounds, let body):
      let bLen = bounds.count
      if bLen == 1 {
        stack.append(identVar)
        let text = try printExpr(body)
        guard let e0 = stack.popLast() else { throw TlapmBugError() }
        return "$Fcn(\(try printSingleBound(e0, bounds[0], true)).\(text))"
      }
      for _ in 0..<bLen { stack.append(identVar) }
      let text = try printExpr(body)
      return "$Fcn(\(try printBounds(try popVariables(bLen), bounds, true, false)).\(text))"
    case .setEnum(let elements):
      return "$Set(\(try printList(elements)))"
    case .tuple(let elements):
      return "$Tup(\(try printList(elements)))"
    case .product(let factors):
      return "$Prod(\(try printList(factors)))"
    case .fcnApp(let function, let args):
      return "$FcnApp(\(try printExpr(function));\(try printList(args)))"
    case .arrow(let domain, let range):
      return "$Arrow(\(try printExpr(domain)),\(try printExpr(range)))"
    case .rect(let fields):
      return "$Rect(\(try printFields(fields)))"
    case .record(let fields):
      return "$Record(\(try printFields(fields)))"
    case .except(let function, let specs):
      let base = try printExpr(function)
      var specsText = ""
      for (index, spec) in specs.enumerated() {
        var trail = ""
        for point in spec.trail {
          switch point {
          case .dot(let field):
            trail += ".\(field)"
          case .apply(let inner):
            trail += ".\(try printExpr(inner))"
          }
        }
        if index > 0 { specsText += "," }
        specsText += "(\(trail)=\(try printExpr(spec.value)))"
      }
      return "$Except(\(base),\(specsText))"
    case .dot(let inner, let field):
      return "$Dot(\(try printExpr(inner)),\(field))"
    case .sub(let modal, let action, let subscriptExpr):
      return "$Sub(\(modals[modal] ?? 0),\(try printExpr(action)),\(try printExpr(subscriptExpr)))"
    case .tsub(let modal, let action, let subscriptExpr):
      return
        "$Tsub(\(modals[modal] ?? 0),\(try printExpr(action)),\(try printExpr(subscriptExpr)))"
    case .fair(let fairness, let subscriptExpr, let action):
      return
        "$Fair(\(fairnessNumbers[fairness] ?? 0),\(try printExpr(subscriptExpr)),\(try printExpr(action)))"
    case .caseOf(let arms, let other):
      if other == nil { legacyResults = .none }
      var armsText = ""
      for (index, arm) in arms.enumerated() {
        if index > 0 { armsText += "," }
        armsText += "(\(try printExpr(arm.condition)),\(try printExpr(arm.body)))"
      }
      let otherText = try other.map { try printExpr($0) } ?? ""
      return "$Case(\(armsText),\(otherText))"
    case .string(let value):
      return quoteString(value)
    case .num(let integer, let fraction):
      return "$Num(\(integer),\(fraction))"
    case .at:
      return "$At"
    case .bang:
      throw TlapmBugError()
    }
  }

  func printFields(_ fields: [ProofField]) throws -> String {
    var fieldsText = ""
    for (index, field) in fields.enumerated() {
      if index > 0 { fieldsText += "," }
      fieldsText += "(\(field.name),\(try printExpr(field.value)))"
    }
    return fieldsText
  }

  // Deviation from tlapm: Only a standalone TRUE pragma can be erased without changing a claim.
  func printAssertion(_ context: [Hyp], _ index: Int, _ expression: Expr) throws -> String {
    if isComment { return try printExpr(expression) }
    var isCandidate = false
    if case .ix = expression.core {
      isCandidate = true
    } else if case .apply(let applyOp, _) = expression.core, case .ix = applyOp.core {
      isCandidate = true
    }
    if isCandidate, let cited = getCitedDefinition(context, index, expression),
      case .defn(let defnHyp) = cited.core, case .bpragma(_, let body, _) = defnHyp.definition.core
    {
      let value: Expr?
      if case .apply(_, let args) = expression.core {
        if case .lambda(let params, let innerBody) = body.core,
          args.count == params.count, args.allSatisfy(isMethodArgument)
        {
          value = innerBody
        } else {
          value = nil
        }
      } else {
        value = body
      }
      if let value, case .internal(.true) = value.core { return "" }
    }
    return try printExpr(expression)
  }

  func printSequent(_ inner: Sequent) throws -> String {
    let context = inner.context
    let count = context.count
    for hyp in context {
      switch hyp.core {
      case .fresh(let fresh):
        stack.append(fresh.domain != nil ? hypCon : (levelHypTag[fresh.level] ?? -8))
      case .flex:
        stack.append(hypVar)
      case .defn(let defnHyp):
        switch defnHyp.definition.core {
        case .recursive: stack.append(hypCon)
        case .bpragma where isComment: stack.append(identPragma)
        case .instance: throw TlapmBugError()
        default: stack.append(hypHyp)
        }
      case .fact(let fact):
        stack.append(fact.visibility == .hidden ? identNone : hypHyp)
      }
    }
    let goal = try printAssertion(context, count, inner.active)
    var parts = ["$Goal(\(goal))"]
    if goal.isEmpty { legacyResults = .none }
    var scopes: [ProofScope?]?
    func getScope(_ limit: Int) -> ProofScope? {
      if scopes == nil {
        var built: [ProofScope?] = [nil]
        var current: ProofScope?
        for position in 0..<limit {
          current = adjoin(current, context[position])
          built.append(current)
        }
        scopes = built
      }
      guard let scopes, limit < scopes.count else { return nil }
      return scopes[limit]
    }
    for index in stride(from: count - 1, through: 0, by: -1) {
      guard let entry = stack.popLast() else { throw TlapmBugError() }
      let hyp = context[index]
      switch hyp.core {
      case .fresh(let fresh):
        guard let domain = fresh.domain else {
          if entry > 0 {
            parts.append("\(prepLevelPrefixes[fresh.level] ?? "Unknown")\(fresh.name)")
          }
          break
        }
        if fresh.domainVisibility == .hidden { break }
        let idx = entry > 0 ? Int(UInt32(bitPattern: Int32(truncatingIfNeeded: entry)) >> 1) : 0
        let number = entry > 0 ? (idx < numStrs.count ? numStrs[idx] : String(idx)) : "_"
        parts.append("$Dom(\(number);\(try printExpr(domain)))")
      case .flex:
        break
      case .defn(let defnHyp):
        if entry <= 0 { break }
        let body: Expr
        let isBpragma: Bool
        switch defnHyp.definition.core {
        case .operator(_, let inner, _):
          body = inner
          isBpragma = false
        case .bpragma(_, let inner, _):
          body = inner
          isBpragma = true
        default:
          continue
        }
        let hypIdx = Int(UInt32(bitPattern: Int32(truncatingIfNeeded: entry)) >> 1)
        if defnHyp.visibility != .hidden || isBpragma {
          parts.append("$Def(\(hypIdx);\(try printExpr(body)))")
          break
        }
        let isEnabledOnly = (entry & 1) == 1
        // Deviation from tlapm: Level changes can invalidate an action expansion.
        if isEnabledAlone && !isEnabledOnly {
          let info = try getLevelInfo(getScope(index), body)
          let weights = info.weights.map { $0 ? "true" : "false" }.joined(separator: ",")
          parts.append("$Level(\(hypIdx);\(info.level);\(weights))")
          break
        }
        if !hasFrontends || isEnabledOnly {
          let isConst = try isConstantDefinition(body, { getScope(index) })
          parts.append("$Def(\(hypIdx),\(isConst ? 0 : 3))")
        } else {
          parts.append("$Hidden(\(hypIdx);\(try printExpr(body)))")
        }
      case .fact(let fact):
        if fact.visibility == .hidden { break }
        let factText = try printAssertion(context, index, fact.expression)
        if factText.isEmpty && goal != builtinLabels[.true] && legacyResults == .all {
          legacyResults = .failures
        }
        parts.append(fact.time == .always ? "$Fact(\(factText),always)" : "$Fact(\(factText),now)")
      }
    }
    return parts.joined()
  }
}

private func computeFingerprint(
  _ sequent: Sequent, _ isComment: Bool, _ frontends: OrderedSet<Prover>?, _ prefix: String
) throws -> ProofFingerprint {
  let computer = FingerprintComputer(isComment, frontends)
  let key = getMd5(prefix + (try computer.printSequent(sequent)))
  return ProofFingerprint(key: key, legacyResults: computer.legacyResults)
}

// tlapm prints its original fingerprint in the Isabelle lemma comment.
func getIsabelleFingerprint(_ sequent: Sequent) throws -> String {
  try computeFingerprint(sequent, true, nil, "").key
}

private func getEnabledWitness(_ sequent: Sequent) -> Expr? {
  let active = sequent.active
  guard isBuiltinApply(active, .enabled), case .apply(_, let activeArgs) = active.core,
    activeArgs.count == 1, case .ix(let actionIndex) = activeArgs[0].core
  else { return nil }
  let context = sequent.context
  let index = context.count - actionIndex
  guard index >= 0 && index < context.count,
    case .defn(let defnHyp) = context[index].core,
    defnHyp.visibility == .hidden,
    case .operator(_, let body, _) = defnHyp.definition.core
  else { return nil }
  var pending = [body]
  var witness: (integer: String, expr: Expr)?
  while let item = pending.popLast() {
    guard case .apply(let op, let args) = item.core,
      case .internal(let builtin) = op.core,
      args.count == 2
    else { return nil }
    if builtin == .conj {
      pending.append(args[1])
      pending.append(args[0])
      continue
    }
    let left = args[0]
    let right = args[1]
    guard builtin == .eq, isBuiltinApply(left, .prime),
      case .apply(_, let leftArgs) = left.core,
      leftArgs.count == 1,
      case .ix(let targetIndex) = leftArgs[0].core
    else { return nil }
    let flexIndex = index - targetIndex
    guard flexIndex >= 0 && flexIndex < context.count,
      case .flex = context[flexIndex].core
    else { return nil }
    guard case .num(let integer, let fraction) = right.core, fraction.isEmpty else { return nil }
    if let existing = witness, !existing.integer.utf16.elementsEqual(integer.utf16) { return nil }
    witness = (integer, right)
  }
  return witness?.expr
}

func getFingerprint(_ obligation: PrintedObligation, _ methods: FindMethods? = nil) throws
  -> ProofFingerprint
{
  let frontends = methods?.frontends
  var prefix = ""
  if let frontends, frontends.size > 0 {
    for frontend in selfFrontends where frontends.has(frontend) {
      prefix += "\(frontend);"
    }
    if frontends.has("enabledaxioms") {
      prefix += methods?.isEnabledAxiomsSound.map { $0 ? "true" : "false" } ?? "undefined"
    }
  }
  let sequent = try obligation.sequent
  let exact = try computeFingerprint(sequent, false, frontends, prefix)
  guard let frontends, frontends.size == 2,
    frontends.has("expandenabled"), frontends.has("autouse")
  else { return exact }
  // Deviation from tlapm: a hidden action can share an ENABLED proof only when the same value witnesses every assignment.
  guard let witness = getEnabledWitness(sequent) else { return exact }
  let shared = try computeFingerprint(
    Sequent(context: sequent.context, active: witness), false, frontends, "\(prefix)witness;")
  return ProofFingerprint(
    key: shared.key, failureKey: exact.key, legacyResults: shared.legacyResults)
}

private let selfFrontends: [Prover] = [
  "expandenabled", "expandcdot", "autouse", "lambdify", "enabledaxioms", "levelcomparison",
]
