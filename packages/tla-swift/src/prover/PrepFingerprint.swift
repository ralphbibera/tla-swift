import Foundation

struct ProofFingerprint {
  enum LegacyResults: String {
    case all
    case failures
    case none
  }

  var key: String
  var failureKey: String?
  var legacyResults: LegacyResults

  init(key: String, failureKey: String? = nil, legacyResults: LegacyResults = .all) {
    self.key = key
    self.failureKey = failureKey
    self.legacyResults = legacyResults
  }
}

private let builtinNumbers: [ObligationBuiltin] = [
  .true, .false, .implies, .equiv, .conj, .disj, .neg, .eq, .neq, .string, .boolean,
  .subset, .union, .domain, .subseteq, .mem, .notmem, .setminus, .cap, .cup, .prime,
  .strongPrime, .leadsto, .enabled, .unchanged, .cdot, .actplus, .diamond, .nat, .int,
  .real, .plus, .minus, .uminus, .times, .ratio, .quotient, .remainder, .exp, .infinity,
  .lteq, .lt, .gteq, .gt, .divides, .range, .seq, .len, .bseq, .cat, .append, .head,
  .tail, .subseq, .selectSeq, .oneArg, .extend, .print, .printT, .assert, .javaTime,
  .tlcGet, .tlcSet, .permutations, .sortSeq, .randomElement, .any, .toString, .unprimable,
  .irregular,
]

private let builtinLabels: [ObligationBuiltin: String] = {
  var labels: [ObligationBuiltin: String] = [:]
  for (index, builtin) in builtinNumbers.enumerated() {
    labels[builtin] = "$\(index)"
  }
  labels[.boxTrue] = "$Box"
  labels[.boxFalse] = "$FakeBox"
  return labels
}()

private let hypCon = -1
private let hypVar = -2
private let hypHyp = -3
private let identPragma = -9
private let identNone = -10
private let identVar = -11

private let hypLabels: [String] = [
  "", "CON", "VAR", "HYP", "CONSTANT", "STATE", "ACTION", "TEMPORAL", "Unknown",
]

private func levelHypTag(_ level: ObligationLevel) -> Int {
  switch level {
  case .constant: return -4
  case .state: return -5
  case .action: return -6
  case .temporal: return -7
  case .unknown: return -8
  }
}

private func levelPrefix(_ level: ObligationLevel) -> String {
  switch level {
  case .constant: return "CONSTANT"
  case .state: return "STATE"
  case .action: return "ACTION"
  case .temporal: return "TEMPORAL"
  case .unknown: return "Unknown"
  }
}

private let hypStrs: [String] = (0..<513).map { "$HYP(\($0))" }
private let prmStrs: [String] = (0..<129).map { "$PRM(\($0))" }
private let numStrs: [String] = (0..<513).map { String($0) }

private let frontendOrder = [
  "expandenabled", "expandcdot", "autouse", "lambdify", "enabledaxioms", "levelcomparison",
]

private func quoteString(_ value: String) -> String {
  var isPlainAscii = true
  for scalar in value.unicodeScalars {
    let code = scalar.value
    if code < 0x20 || code > 0x7e || code == 0x22 || code == 0x5c {
      isPlainAscii = false
      break
    }
  }
  if isPlainAscii { return "\"\(value)\"" }
  var result = "\""
  for byte in value.utf8 {
    switch byte {
    case 0x22: result += "\\\""
    case 0x5c: result += "\\\\"
    case 0x0a: result += "\\n"
    case 0x09: result += "\\t"
    case 0x0d: result += "\\r"
    case 0x08: result += "\\b"
    default:
      if byte < 0x20 || byte > 0x7e {
        result += "\\" + String(format: "%03d", byte)
      } else {
        result.append(Character(UnicodeScalar(byte)))
      }
    }
  }
  return result + "\""
}

private func isMethodArgument(_ argument: Expr) -> Bool {
  switch argument.kind {
  case .num, .string: return true
  default: return false
  }
}

private enum FingerprintPurpose {
  case isabelle
  case frontends(Set<String>)
}

@_optimize(none)
private func computeFingerprint(
  _ sequent: Sequent, _ purpose: FingerprintPurpose, _ prefix: String
) throws -> ProofFingerprint {
  let isComment: Bool
  let frontendSet: Set<String>
  switch purpose {
  case .isabelle:
    isComment = true
    frontendSet = []
  case .frontends(let set):
    isComment = false
    frontendSet = set
  }
  let hasFrontends = !isComment && !frontendSet.isEmpty
  let isEnabledAlone =
    hasFrontends && frontendSet.count == 1 && frontendSet.contains("expandenabled")
  var legacyResults: ProofFingerprint.LegacyResults = .all
  var stack: [Int] = []
  var nextHyp = 1
  var nextVariable = 1

  func getEntry(_ index: Int) throws -> Int {
    let pos = stack.count - index
    if pos < 0 || pos >= stack.count { throw TlapmBugError() }
    return stack[pos]
  }

  func popVariables(_ count: Int) throws -> [Int] {
    let base = stack.count - count
    if base < 0 { throw TlapmBugError() }
    let entries = Array(stack[base..<(base + count)])
    stack.removeLast(count)
    return entries
  }

  func getVariableNumber(_ entry: Int) throws -> Int {
    if entry <= -16 { return -entry - 15 }
    if entry == identVar { return 0 }
    throw TlapmBugError()
  }

  func printNumbers(_ entries: [Int]) throws -> String {
    let len = entries.count
    var result = !isComment && len > 1 ? "\(len);" : ""
    for index in 0..<len {
      result += "\(try getVariableNumber(entries[isComment ? len - index - 1 : index]))."
    }
    return result
  }

  func printBounds(
    _ entries: [Int], _ bounds: [ObligationBound], _ isFcn: Bool, _ isQuant: Bool
  ) throws -> String {
    let len = bounds.count
    var result = !isComment && (isFcn || len > 1) ? "\(len);" : ""
    for index in 0..<len {
      let domain = bounds[index].domain
      if isComment {
        if case .domain = domain {} else { continue }
      }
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

  func printSingleBound(
    _ entry: Int, _ domain: ObligationBoundDomain, _ isFcn: Bool
  ) throws -> String {
    let head = !isComment && isFcn ? "1;" : ""
    if isComment {
      if case .domain = domain {} else { return head }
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

  func printList(_ items: [Expr], _ operatorExpr: Expr? = nil) throws -> String {
    let len = items.count
    if len == 0 {
      legacyResults = .none
      return ""
    }
    if len == 1 { return try printExpr(items[0], operatorExpr) }
    if len == 2 {
      return "\(try printExpr(items[0], operatorExpr)),\(try printExpr(items[1]))"
    }
    var result = try printExpr(items[0], operatorExpr)
    for index in 1..<len {
      result += ",\(try printExpr(items[index]))"
    }
    return result
  }

  func printExpr(_ expression: Expr, _ operatorExpr: Expr? = nil) throws -> String {
    switch expression.kind {
    case .ix(let index):
      let pos = stack.count - index
      if pos < 0 || pos >= stack.count { throw TlapmBugError() }
      let ident = stack[pos]
      if ident > 0 {
        stack[pos] = ident & ~1
        let idx = ident >> 1
        return idx < hypStrs.count ? hypStrs[idx] : "$HYP(\(idx))"
      }
      if ident >= -8 {
        let entryIndex = nextHyp
        nextHyp += 1
        var enabledBit = 0
        if isEnabledAlone, let operatorExpr, case .internal(let builtin) = operatorExpr.kind,
          builtin == .enabled
        {
          enabledBit = 1
        }
        stack[pos] = (entryIndex << 1) | enabledBit
        return "$\(hypLabels[-ident])(\(entryIndex))"
      }
      if ident <= -16 {
        let idx = -ident - 15
        return idx < prmStrs.count ? prmStrs[idx] : "$PRM(\(idx))"
      }
      if ident == identVar {
        let variableIndex = nextVariable
        nextVariable += 1
        stack[pos] = -(variableIndex + 15)
        return variableIndex < prmStrs.count ? prmStrs[variableIndex] : "$PRM(\(variableIndex))"
      }
      if ident == identPragma { return "" }
      return "$V(\(index)SHOULD_NOT_APPEAR)"
    case .opaque(let name):
      return name
    case .internal(let builtin):
      return builtinLabels[builtin] ?? "$?"
    case .lambda(let params, let body):
      let pLen = params.count
      if pLen == 1 {
        stack.append(identVar)
        let text = try printExpr(body)
        let e0 = stack.removeLast()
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
      return "$Sequent(\(try printSequent(inner)))"
    case .apply(let op, let args):
      if isComment, case .ix(let index) = op.kind, try getEntry(index) == identPragma {
        return ""
      }
      return "$OpApp(\(try printExpr(op));\(try printList(args, op)))"
    case .with(let inner, _):
      return try printExpr(inner)
    case .parens(let inner, _):
      return try printExpr(inner)
    case .ifExpr(let condition, let consequent, let alternative):
      return
        "$If(\(try printExpr(condition)),\(try printExpr(consequent)),\(try printExpr(alternative)))"
    case .list(let bullet, let items):
      let bulletNumber: Int
      switch bullet {
      case .and: bulletNumber = 0
      case .or: bulletNumber = 1
      case .refs: bulletNumber = 2
      }
      return "$List(\(bulletNumber);\(try printList(items)))"
    case .letExpr(let defs, let body):
      var definitionsText = ""
      for definition in defs {
        guard (isOperatorDefinition(definition) || isPragmaDefinition(definition)),
          let definitionBody = definition.body
        else { throw TlapmBugError() }
        definitionsText += "\(try printExpr(definitionBody))."
        stack.append(identVar)
      }
      let bodyText = try printExpr(body)
      let entries = try popVariables(defs.count)
      if isComment { return definitionsText + bodyText }
      return "$Let(\(try printNumbers(entries));\(definitionsText)\(bodyText))"
    case .quant(let quantifier, let bounds, let body):
      let bLen = bounds.count
      let quantNum = quantifier == .forall ? "0" : "1"
      if bLen == 1 {
        stack.append(identVar)
        let text = try printExpr(body)
        let e0 = stack.removeLast()
        return
          "$Quant(\(quantNum);\(try printSingleBound(e0, bounds[0].domain, false)).\(text))"
      }
      for _ in 0..<bLen { stack.append(identVar) }
      let text = try printExpr(body)
      return
        "$Quant(\(quantNum);\(try printBounds(try popVariables(bLen), bounds, false, true)).\(text))"
    case .tquant(let quantifier, let names, let body):
      let nLen = names.count
      let quantNum = quantifier == .forall ? "0" : "1"
      if nLen == 1 {
        stack.append(identVar)
        let text = try printExpr(body)
        let e0 = stack.removeLast()
        return "$Tquant(\(quantNum)\(try getVariableNumber(e0)).\(text))"
      }
      for _ in 0..<nLen { stack.append(identVar) }
      let text = try printExpr(body)
      return "$Tquant(\(quantNum)\(try printNumbers(try popVariables(nLen)))\(text))"
    case .choose(_, let domain, let body):
      stack.append(identVar)
      let text = try printExpr(body)
      let number = try getVariableNumber(stack.removeLast())
      if let domain {
        return "$Bch(\(number):\(try printExpr(domain));\(text))"
      }
      return "$Ch(\(number):\(text))"
    case .setSt(_, let domain, let body):
      stack.append(identVar)
      let text = try printExpr(body)
      let number = try getVariableNumber(stack.removeLast())
      return "$SSt(\(number):\(try printExpr(domain));\(text))"
    case .setOf(let element, let bounds):
      let bLen = bounds.count
      if bLen == 1 {
        stack.append(identVar)
        let text = try printExpr(element)
        let e0 = stack.removeLast()
        return "$Sof(\(try printSingleBound(e0, bounds[0].domain, false)).\(text))"
      }
      for _ in 0..<bLen { stack.append(identVar) }
      let text = try printExpr(element)
      return "$Sof(\(try printBounds(try popVariables(bLen), bounds, false, false)).\(text))"
    case .fcn(let bounds, let body):
      let bLen = bounds.count
      if bLen == 1 {
        stack.append(identVar)
        let text = try printExpr(body)
        let e0 = stack.removeLast()
        return "$Fcn(\(try printSingleBound(e0, bounds[0].domain, true)).\(text))"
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
      var fieldsText = ""
      for index in fields.indices {
        if index > 0 { fieldsText += "," }
        fieldsText += "(\(fields[index].name),\(try printExpr(fields[index].value)))"
      }
      return "$Rect(\(fieldsText))"
    case .record(let fields):
      var fieldsText = ""
      for index in fields.indices {
        if index > 0 { fieldsText += "," }
        fieldsText += "(\(fields[index].name),\(try printExpr(fields[index].value)))"
      }
      return "$Record(\(fieldsText))"
    case .except(let function, let specs):
      let base = try printExpr(function)
      var specsText = ""
      for index in specs.indices {
        let spec = specs[index]
        var trail = ""
        for point in spec.trail {
          switch point {
          case .dot(let field): trail += ".\(field)"
          case .apply(let expression): trail += ".\(try printExpr(expression))"
          }
        }
        if index > 0 { specsText += "," }
        specsText += "(\(trail)=\(try printExpr(spec.value)))"
      }
      return "$Except(\(base),\(specsText))"
    case .dot(let inner, let field):
      return "$Dot(\(try printExpr(inner)),\(field))"
    case .sub(let modal, let action, let subscriptExpr):
      return
        "$Sub(\(modal == .box ? "0" : "1"),\(try printExpr(action)),\(try printExpr(subscriptExpr)))"
    case .tsub(let modal, let action, let subscriptExpr):
      return
        "$Tsub(\(modal == .box ? "0" : "1"),\(try printExpr(action)),\(try printExpr(subscriptExpr)))"
    case .fair(let fairness, let subscriptExpr, let action):
      let fairNum = fairness == .weak ? "0" : "1"
      return "$Fair(\(fairNum),\(try printExpr(subscriptExpr)),\(try printExpr(action)))"
    case .caseExpr(let arms, let other):
      if other == nil { legacyResults = .none }
      var armsText = ""
      for index in arms.indices {
        let arm = arms[index]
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

  func printAssertion(_ context: [Hyp], _ index: Int, _ expression: Expr) throws -> String {
    if isComment { return try printExpr(expression) }
    var cites = false
    if case .ix = expression.kind {
      cites = true
    } else if case .apply(let op, _) = expression.kind, case .ix = op.kind {
      cites = true
    }
    if cites, let cited = getCitedDefinition(context, index, expression),
      isPragmaDefinition(cited), let citedBody = cited.body
    {
      var value: Expr? = nil
      if case .apply(let op, let args) = expression.kind {
        if case .lambda(let params, let body) = citedBody.kind, args.count == params.count,
          args.allSatisfy(isMethodArgument)
        {
          value = body
        }
      } else {
        value = citedBody
      }
      if let value, case .internal(let builtin) = value.kind, builtin == .true {
        return ""
      }
    }
    return try printExpr(expression)
  }

  func printSequent(_ inner: Sequent) throws -> String {
    let context = inner.context
    let count = context.count
    for hyp in context {
      switch hyp.kind {
      case .fresh(_, _, let level, let domain, _):
        stack.append(domain != nil ? hypCon : levelHypTag(level))
      case .flex:
        stack.append(hypVar)
      case .defn(let definition, _, _, _, _):
        if case .recursive = definition.kind {
          stack.append(hypCon)
        } else if isComment && isPragmaDefinition(definition) {
          stack.append(identPragma)
        } else if case .instance = definition.kind {
          throw TlapmBugError()
        } else {
          stack.append(hypHyp)
        }
      case .fact(_, let visibility, _, _):
        stack.append(visibility == .hidden ? identNone : hypHyp)
      }
    }
    let goal = try printAssertion(context, count, inner.active)
    var parts: [String] = ["$Goal(\(goal))"]
    if goal.isEmpty { legacyResults = .none }
    var scopes: [ObligationScope?]? = nil
    func getScope(_ limit: Int) -> ObligationScope? {
      if scopes == nil {
        var list: [ObligationScope?] = [nil]
        var current: ObligationScope? = nil
        for position in 0..<limit {
          current = adjoin(current, context[position])
          list.append(current)
        }
        scopes = list
      }
      return scopes![limit]
    }
    for index in stride(from: count - 1, through: 0, by: -1) {
      let entry = stack.removeLast()
      let hyp = context[index]
      switch hyp.kind {
      case .fresh(let name, _, let level, let domain, let domainVisibility):
        guard let domain else {
          if entry > 0 { parts.append("\(levelPrefix(level))\(name)") }
          break
        }
        if domainVisibility == .hidden { break }
        let idx = entry >> 1
        let number = entry > 0 ? (idx < numStrs.count ? numStrs[idx] : String(idx)) : "_"
        parts.append("$Dom(\(number);\(try printExpr(domain)))")
      case .flex:
        break
      case .defn(let definition, _, let visibility, _, _):
        if entry <= 0 { break }
        guard (isOperatorDefinition(definition) || isPragmaDefinition(definition)),
          let definitionBody = definition.body
        else { break }
        let hypIdx = entry >> 1
        if visibility != .hidden || isPragmaDefinition(definition) {
          parts.append("$Def(\(hypIdx);\(try printExpr(definitionBody)))")
          break
        }
        let isEnabledOnly = (entry & 1) == 1
        if isEnabledAlone && !isEnabledOnly {
          let info = try getLevelInfo(getScope(index), definitionBody)
          let weights = info.weights.map { $0 ? "true" : "false" }.joined(separator: ",")
          parts.append("$Level(\(hypIdx);\(info.level);\(weights))")
          break
        }
        if !hasFrontends || isEnabledOnly {
          let constant = isConstantDefinition(definitionBody) { getScope(index) }
          parts.append("$Def(\(hypIdx),\(constant ? 0 : 3))")
        } else {
          parts.append("$Hidden(\(hypIdx);\(try printExpr(definitionBody)))")
        }
      case .fact(let expression, let visibility, let time, _):
        if visibility == .hidden { break }
        let fact = try printAssertion(context, index, expression)
        if fact.isEmpty && goal != builtinLabels[.true] && legacyResults == .all {
          legacyResults = .failures
        }
        parts.append(time == .always ? "$Fact(\(fact),always)" : "$Fact(\(fact),now)")
      }
    }
    return parts.joined()
  }

  let key = getMd5(prefix + (try printSequent(sequent)))
  return ProofFingerprint(key: key, legacyResults: legacyResults)
}

func getIsabelleFingerprint(_ sequent: Sequent) throws -> String {
  try computeFingerprint(sequent, .isabelle, "").key
}

private func getEnabledWitness(_ sequent: Sequent) -> Expr? {
  let active = sequent.active
  guard isBuiltinApply(active, .enabled), case .apply(_, let activeArgs) = active.kind,
    activeArgs.count == 1
  else { return nil }
  let action = activeArgs[0]
  guard case .ix(let actionIndex) = action.kind else { return nil }
  let context = sequent.context
  let index = context.count - actionIndex
  guard index >= 0, index < context.count else { return nil }
  guard case .defn(let definition, _, let visibility, _, _) = context[index].kind,
    visibility == .hidden, isOperatorDefinition(definition), let definitionBody = definition.body
  else { return nil }
  var pending: [Expr] = [definitionBody]
  var witness: Expr? = nil
  while let item = pending.popLast() {
    guard case .apply(let op, let args) = item.kind, case .internal(let builtin) = op.kind,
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
      case .apply(_, let leftArgs) = left.kind, leftArgs.count == 1
    else { return nil }
    let target = leftArgs[0]
    guard case .ix(let targetIndex) = target.kind else { return nil }
    let flexIndex = index - targetIndex
    guard flexIndex >= 0, flexIndex < context.count,
      case .flex = context[flexIndex].kind
    else { return nil }
    guard case .num(let integer, let fraction) = right.kind, fraction.isEmpty else {
      return nil
    }
    if let witness, case .num(let witnessInteger, _) = witness.kind, witnessInteger != integer {
      return nil
    }
    witness = right
  }
  return witness
}

func getFingerprint(
  _ obligation: SelectedObligation, _ methods: FoundMethods? = nil
) throws -> ProofFingerprint {
  let frontends = methods?.frontends
  var prefix = ""
  if let frontends, !frontends.isEmpty {
    for frontend in frontendOrder where frontends.contains(frontend) {
      prefix += "\(frontend);"
    }
    if frontends.contains("enabledaxioms") {
      if let sound = methods?.isEnabledAxiomsSound {
        prefix += sound ? "true" : "false"
      } else {
        prefix += "undefined"
      }
    }
  }
  let sequent = obligation.sequent
  let exact = try computeFingerprint(sequent, .frontends(frontends ?? []), prefix)
  guard let frontends, frontends.count == 2, frontends.contains("expandenabled"),
    frontends.contains("autouse")
  else { return exact }
  guard let witness = getEnabledWitness(sequent) else { return exact }
  let shared = try computeFingerprint(
    Sequent(context: sequent.context, active: witness), .frontends(frontends),
    prefix + "witness;")
  return ProofFingerprint(
    key: shared.key, failureKey: exact.key, legacyResults: shared.legacyResults)
}
