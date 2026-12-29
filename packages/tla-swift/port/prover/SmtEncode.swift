/// tla-ts src/prover/smt/encode.ts

struct SmtHeader {
  var version: String
  var id: Int
  var location: String
  var logic: String
}

private func isSameFieldSet(_ left: [ProofField], _ right: [ProofField]) -> Bool {
  left.count == right.count
    && left.allSatisfy { field in right.contains { $0.name.utf16.elementsEqual(field.name.utf16) } }
    && right.allSatisfy { field in left.contains { $0.name.utf16.elementsEqual(field.name.utf16) } }
}

private func conjoinRight(_ items: [Expr]) -> Expr {
  if items.count == 1 { return items[0] }
  return applyBuiltin(.conj, [items[0], conjoinRight(Array(items.dropFirst()))], items[0].props)
}

private func decompose(_ left: Expr, _ right: Expr, _ from: Expr) -> Expr {
  guard case .record(let leftFields) = left.core,
    case .record(let rightFields) = right.core,
    isSameFieldSet(leftFields, rightFields)
  else {
    return applyBuiltin(.eq, [left, right], from.props)
  }
  return conjoinRight(
    leftFields.map { field in
      let otherValue =
        rightFields.first { $0.name.utf16.elementsEqual(field.name.utf16) }?.value ?? field.value
      return decompose(field.value, otherValue, from)
    })
}

private func isFieldsSorted(_ fields: [ProofField]) -> Bool {
  if fields.count < 2 { return true }
  for i in 1..<fields.count where compareNames(fields[i - 1].name, fields[i].name) > 0 {
    return false
  }
  return true
}

private func simplifyRecordEqualities(_ expression: Expr) throws -> Expr {
  let inner = try mapChildren(expression, simplifyRecordEqualities)
  if case .apply(let op, let args) = inner.core,
    case .internal(.eq) = op.core, args.count == 2,
    case .record = args[0].core, case .record = args[1].core
  {
    return placeAt(decompose(args[0], args[1], inner).core, inner.props)
  }
  return inner
}

// tlapm doesn't visit the field values, so a record inside a record keeps its written order.
private func sortRecordFields(_ expression: Expr) throws -> Expr {
  switch expression.core {
  case .record(let fields):
    if isFieldsSorted(fields) { return expression }
    return expression.with(.record(try ArraySort.sort(fields) { compareNames($0.name, $1.name) }))
  case .rect(let fields):
    if isFieldsSorted(fields) { return expression }
    return expression.with(.rect(try ArraySort.sort(fields) { compareNames($0.name, $1.name) }))
  default:
    return try mapChildren(expression, sortRecordFields)
  }
}

private func simplifyAndSortList(_ items: [Expr]) throws -> [Expr]? {
  var out: [Expr]?
  for (index, item) in items.enumerated() {
    let mapped = try simplifyAndSortRecords(item)
    if mapped !== item {
      if out == nil { out = items }
      out?[index] = mapped
    }
  }
  return out
}

private func simplifyAndSortBounds(_ bounds: [ProofBound]) throws -> [ProofBound]? {
  var out: [ProofBound]?
  for (index, bound) in bounds.enumerated() {
    guard case .domain(let domain) = bound.domain else { continue }
    let mapped = try simplifyAndSortRecords(domain)
    if mapped !== domain {
      if out == nil { out = bounds }
      out?[index].domain = .domain(mapped)
    }
  }
  return out
}

private func simplifyAndSortRecords(_ expression: Expr) throws -> Expr {
  switch expression.core {
  case .ix, .internal, .opaque, .string, .num, .at:
    return expression
  case .apply(let op, let args):
    if case .internal(let builtin) = op.core {
      if builtin == .eq, args.count == 2, case .record = args[0].core, case .record = args[1].core {
        return try sortRecordFields(try simplifyRecordEqualities(expression))
      }
      guard let mapped = try simplifyAndSortList(args) else { return expression }
      return expression.with(.apply(operator: op, args: mapped))
    }
    let mappedOp = try simplifyAndSortRecords(op)
    let mappedArgs = try simplifyAndSortList(args)
    return mappedOp === op && mappedArgs == nil
      ? expression : expression.with(.apply(operator: mappedOp, args: mappedArgs ?? args))
  case .fcnApp(let function, let args):
    let mappedFunction = try simplifyAndSortRecords(function)
    let mappedArgs = try simplifyAndSortList(args)
    return mappedFunction === function && mappedArgs == nil
      ? expression : expression.with(.fcnApp(function: mappedFunction, args: mappedArgs ?? args))
  case .list(let bullet, let items):
    guard let mapped = try simplifyAndSortList(items) else { return expression }
    return expression.with(.list(bullet, items: mapped))
  case .setEnum(let elements):
    guard let mapped = try simplifyAndSortList(elements) else { return expression }
    return expression.with(.setEnum(mapped))
  case .tuple(let elements):
    guard let mapped = try simplifyAndSortList(elements) else { return expression }
    return expression.with(.tuple(mapped))
  case .dot(let inner, let field):
    let mapped = try simplifyAndSortRecords(inner)
    return mapped === inner ? expression : expression.with(.dot(mapped, field: field))
  case .parens(let inner, let form):
    let mapped = try simplifyAndSortRecords(inner)
    return mapped === inner ? expression : expression.with(.parens(mapped, form: form))
  case .with(let inner, let method):
    let mapped = try simplifyAndSortRecords(inner)
    return mapped === inner ? expression : expression.with(.with(mapped, method: method))
  case .arrow(let domain, let range):
    let mappedDomain = try simplifyAndSortRecords(domain)
    let mappedRange = try simplifyAndSortRecords(range)
    return mappedDomain === domain && mappedRange === range
      ? expression : expression.with(.arrow(domain: mappedDomain, range: mappedRange))
  case .ifThenElse(let condition, let consequent, let alternative):
    let mappedCondition = try simplifyAndSortRecords(condition)
    let mappedConsequent = try simplifyAndSortRecords(consequent)
    let mappedAlternative = try simplifyAndSortRecords(alternative)
    if mappedCondition === condition && mappedConsequent === consequent
      && mappedAlternative === alternative
    {
      return expression
    }
    return expression.with(
      .ifThenElse(
        condition: mappedCondition, consequent: mappedConsequent, alternative: mappedAlternative))
  case .quant(let quantifier, let bounds, let body):
    let mappedBounds = try simplifyAndSortBounds(bounds)
    let mappedBody = try simplifyAndSortRecords(body)
    return mappedBounds == nil && mappedBody === body
      ? expression
      : expression.with(.quant(quantifier, bounds: mappedBounds ?? bounds, body: mappedBody))
  case .fcn(let bounds, let body):
    let mappedBounds = try simplifyAndSortBounds(bounds)
    let mappedBody = try simplifyAndSortRecords(body)
    return mappedBounds == nil && mappedBody === body
      ? expression : expression.with(.fcn(bounds: mappedBounds ?? bounds, body: mappedBody))
  case .setSt(let name, let domain, let body):
    let mappedDomain = try simplifyAndSortRecords(domain)
    let mappedBody = try simplifyAndSortRecords(body)
    return mappedDomain === domain && mappedBody === body
      ? expression : expression.with(.setSt(name: name, domain: mappedDomain, body: mappedBody))
  case .setOf(let element, let bounds):
    let mappedBounds = try simplifyAndSortBounds(bounds)
    let mappedElement = try simplifyAndSortRecords(element)
    return mappedBounds == nil && mappedElement === element
      ? expression : expression.with(.setOf(element: mappedElement, bounds: mappedBounds ?? bounds))
  case .lambda(let params, let body):
    let mapped = try simplifyAndSortRecords(body)
    return mapped === body ? expression : expression.with(.lambda(params: params, body: mapped))
  case .tquant(let quantifier, let names, let body):
    let mapped = try simplifyAndSortRecords(body)
    return mapped === body
      ? expression : expression.with(.tquant(quantifier, names: names, body: mapped))
  case .record:
    let inner = try mapChildren(expression, simplifyRecordEqualities)
    guard case .record(let fields) = inner.core, !isFieldsSorted(fields) else { return inner }
    return inner.with(.record(try ArraySort.sort(fields) { compareNames($0.name, $1.name) }))
  case .rect:
    let inner = try mapChildren(expression, simplifyRecordEqualities)
    guard case .rect(let fields) = inner.core, !isFieldsSorted(fields) else { return inner }
    return inner.with(.rect(try ArraySort.sort(fields) { compareNames($0.name, $1.name) }))
  default:
    return try mapChildren(expression, simplifyAndSortRecords)
  }
}

private func jsLess(_ left: String, _ right: String) -> Bool {
  let leftUnits = Array(left.utf16)
  let rightUnits = Array(right.utf16)
  let shared = min(leftUnits.count, rightUnits.count)
  for i in 0..<shared where leftUnits[i] != rightUnits[i] {
    return leftUnits[i] < rightUnits[i]
  }
  return leftUnits.count < rightUnits.count
}

private func encodeUnits(_ text: String) -> [UInt16] { Array(text.utf16) }

private func encodeSlice(_ units: [UInt16], _ start: Int, _ end: Int) -> String {
  if start >= end || start < 0 || start >= units.count { return "" }
  return String(decoding: units[start..<min(end, units.count)], as: UTF16.self)
}

private func encodeIndexOf(_ units: [UInt16], _ text: String, _ start: Int) -> Int {
  let target = Array(text.utf16)
  if target.isEmpty { return start }
  if start < 0 || start >= units.count { return -1 }
  var i = start
  while i + target.count <= units.count {
    if Array(units[i..<(i + target.count)]) == target { return i }
    i += 1
  }
  return -1
}

private func encodeStartsWith(_ units: [UInt16], _ text: String, _ start: Int) -> Bool {
  let target = Array(text.utf16)
  if start < 0 || start + target.count > units.count { return false }
  return Array(units[start..<(start + target.count)]) == target
}

private func collectSymbols(
  _ entries: [Entry], _ encoder: SmtEncoder, _ isCompact: Bool
) throws -> (symbols: OrderedMap<String, SymbolSpec>, axioms: OrderedMap<String, Axiom>) {
  let state = CollectState(encoder.encoding, isCompact, encoder)
  let symbols = OrderedMap<String, SymbolSpec>()
  let axioms = OrderedMap<String, Axiom>()
  var work: [String] = []
  func add(_ name: String) throws {
    if symbols.has(name) { return }
    work = [name]
    while !work.isEmpty {
      var minIdx = 0
      var next = work[0]
      for i in 1..<work.count {
        let candidate = work[i]
        if jsLess(candidate, next) {
          next = candidate
          minIdx = i
        }
      }
      let last = work.removeLast()
      if minIdx < work.count { work[minIdx] = last }
      if symbols.has(next) { continue }
      let spec = try getSymbolSpec(next, state)
      symbols.set(next, spec)
      for dep in spec.deps where !symbols.has(dep) {
        work.append(dep)
      }
      for entry in spec.axioms {
        axioms.set(getAxiomKey(entry), entry)
      }
    }
  }
  let flattened = encoder.flattener.flattened
  let hasFlattened = flattened.size > 0
  var seenBuiltins = Set<String>()
  func visitToken(_ token: String) throws {
    if seenBuiltins.contains(token) { return }
    seenBuiltins.insert(token)
    if let builtin = getTlaName(token) { try add(builtin) }
  }
  func visitFast(_ text: String) throws {
    let units = encodeUnits(text)
    let prefixLen = tlaPrefix.utf16.count
    var pos = encodeIndexOf(units, tlaPrefix, 0)
    if pos == -1 { return }
    while pos != -1 {
      let previous = pos > 0 ? units[pos - 1] : 0
      if pos == 0 || previous <= 32 || previous == 40 || previous == 41 {
        var end = pos + prefixLen
        while end < units.count {
          let nextCode = units[end]
          if nextCode <= 32 || nextCode == 40 || nextCode == 41 { break }
          end += 1
        }
        if end > pos + prefixLen { try visitToken(encodeSlice(units, pos, end)) }
        pos = encodeIndexOf(units, tlaPrefix, end)
      } else {
        pos = encodeIndexOf(units, tlaPrefix, pos + prefixLen)
      }
    }
  }
  func visit(_ text: String) throws {
    if !hasFlattened || (!text.contains("__flatnd__") && !text.contains("__omitted__")) {
      try visitFast(text)
      return
    }
    if !text.contains("smt__") { return }
    let units = encodeUnits(text)
    var pending: [(depth: Int, text: String)] = []
    var depth = 0
    var prevWasOpen = false
    var index = 0
    while index < units.count {
      let code = units[index]
      if code <= 32 {
        index += 1
        continue
      }
      if code == 40 {
        depth += 1
        prevWasOpen = true
        index += 1
        continue
      }
      if code == 41 {
        if let last = pending.last, last.depth == depth {
          let item = pending.removeLast()
          try visit(item.text)
        }
        depth -= 1
        prevWasOpen = false
        index += 1
        continue
      }
      let start = index
      index += 1
      while index < units.count {
        let nextCode = units[index]
        if nextCode <= 32 || nextCode == 40 || nextCode == 41 { break }
        index += 1
      }
      if index - start > 5 && code == 115
        && units[start + 1] == 109 && units[start + 2] == 116
        && units[start + 3] == 95 && units[start + 4] == 95
      {
        let token = encodeSlice(units, start, index)
        if seenBuiltins.contains(token) {
          prevWasOpen = false
          continue
        }
        if let flat = flattened.get(token) {
          if flat.kind != "" { try add(flat.kind) }
          if prevWasOpen {
            pending.append((depth, flat.visit))
          } else {
            try visit(flat.visit)
          }
        } else {
          seenBuiltins.insert(token)
          if let builtin = getTlaName(token) { try add(builtin) }
        }
      }
      prevWasOpen = false
    }
  }
  for entry in entries {
    switch entry {
    case .string(let text):
      let units = encodeUnits(text)
      if units.count > 1 && units[1] == 100 && (units.count <= 18 || units[18] != 84)
        && text.hasPrefix("(declare-fun ")
      {
        continue
      }
      try visit(text)
    case .omitted(let omitted):
      try visit(omitted.omitted)
    case .flattened:
      break
    }
  }
  if isCompact && state.stringSymbols.count > 1 {
    let distinct = groundAxiom(
      "StrLitDistinct", [],
      "(distinct \(state.stringSymbols.joined(separator: " ")))")
    axioms.set(getAxiomKey(distinct), distinct)
  }
  return (symbols, axioms)
}

private let hypothesis = SmtMode(isOmitted: false, polarity: .negative, at: nil, depth: 0)
private let hypothesisOmitted = SmtMode(isOmitted: true, polarity: .negative, at: nil, depth: 0)
private let goalMode = SmtMode(isOmitted: false, polarity: .positive, at: nil, depth: 0)

private let unsupportedExpanded: SmtBinding = .unsupported(reason: "an expanded definition")
private let unsupportedInstance: SmtBinding = .unsupported(reason: "an instance")
private let unsupportedDefn: SmtBinding = .unsupported(reason: "a definition")
private let unsupportedFact: SmtBinding = .unsupported(reason: "a reference to a fact")

private func isExpanded(_ hyp: DefnHyp) -> Bool {
  switch hyp.definition.core {
  case .bpragma:
    return true
  case .operator:
    return hyp.visibility == .visible
  default:
    return false
  }
}

private func isSecondOrder(_ expression: Expr) -> Bool {
  guard case .sequent(let sequent) = expression.core else { return false }
  return sequent.context.contains { hyp in
    if case .fresh(let fresh) = hyp.core { return fresh.shape > 0 }
    return false
  }
}

private struct EncodedContext {
  var env: Env?
  var entries: [Entry]
}

private func prepareSmtHyps(_ hyps: [Hyp], _ isAll: Bool) throws -> [Hyp] {
  var out: [Hyp]?
  for (index, hyp) in hyps.enumerated() {
    let mapped: Hyp
    if isAll {
      mapped = try mapHyp(hyp, simplifyAndSortRecords, "all")
    } else {
      switch hyp.core {
      case .fact(var fact):
        if fact.visibility == .hidden { continue }
        let expression = try simplifyAndSortRecords(fact.expression)
        if expression === fact.expression { continue }
        fact.expression = expression
        mapped = hyp.with(.fact(fact))
      case .fresh(var fresh):
        guard let domain = fresh.domain, fresh.domainVisibility != .hidden else { continue }
        let next = try simplifyAndSortRecords(domain)
        if next === domain { continue }
        fresh.domain = next
        mapped = hyp.with(.fresh(fresh))
      default:
        continue
      }
    }
    if mapped !== hyp {
      if out == nil { out = hyps }
      out?[index] = mapped
    }
  }
  return out ?? hyps
}

private let emptyRestSequent = Sequent(context: [], active: Expr(.internal(.true)))

private func encodeContext(
  _ sequent: Sequent, _ encoder: SmtEncoder, _ isCompact: Bool
) throws -> EncodedContext {
  let context = sequent.context
  let isTyped = encoder.encoding.isTyped
  var base: [SmtBinding] = []
  var env = createBaseEnv(base)
  func pushBase(_ binding: SmtBinding) {
    base.append(binding)
    env = createBaseEnv(base)
  }
  var entries: [Entry] = []
  func pushEntries(_ items: [Entry]) {
    entries.append(contentsOf: items)
  }
  for (index, hyp) in context.enumerated() {
    switch hyp.core {
    case .fresh(let fresh):
      let (name, shape, domain, domainVisibility) = (
        fresh.name, fresh.shape, fresh.domain, fresh.domainVisibility
      )
      let symbol = getUniqueName(encoder, name)
      if shape > 0 {
        pushBase(.operator(symbol: symbol, arity: shape))
        entries.append(.string(declare(symbol, shape)))
        continue
      }
      let suffix = index + 1 < context.count ? Array(context[(index + 1)...]) : []
      let restSequent =
        isTyped
        ? Sequent(context: suffix, active: sequent.active) : emptyRestSequent
      let declared = try declareConstant(
        encoder, fresh, domainVisibility == .visible ? domain : nil, restSequent, env, hypothesis)
      let binding: SmtBinding = .constant(symbol: symbol, type: declared.type)
      let declaration = declare(symbol, 0, getSort(declared.type))
      let guardText = declared.getGuard(symbol)
      pushBase(binding)
      entries.append(.string(declaration))
      if let guardText {
        pushEntries(getEntries(encoder, "(assert \(guardText))"))
      }
    case .flex(let name):
      let symbol = getUniqueName(encoder, name)
      let primed = getUniqueName(encoder, "\(name)_prime")
      var type: Type?
      var primedType: Type?
      if isTyped {
        let suffix = index + 1 < context.count ? Array(context[(index + 1)...]) : []
        let rest = Expr(.sequent(Sequent(context: suffix, active: sequent.active)))
        type = try searchDeclarationType(encoder, rest, true, env, hypothesis)
        let variable: SmtBinding = .variable(
          name: name, symbol: symbol, primed: primed, type: type, primedType: nil)
        primedType = try searchDeclarationType(
          encoder, rest, true, push(env, variable), hypothesis, "\(name)#prime")
      }
      pushBase(
        .variable(
          name: name, symbol: symbol, primed: primed, type: type, primedType: primedType))
      entries.append(.string(declare(symbol, 0, getSort(type))))
      entries.append(.string(declare(primed, 0, getSort(primedType))))
    case .defn(let item):
      let (definition, visibility) = (item.definition, item.visibility)
      if isExpanded(item) {
        pushBase(unsupportedExpanded)
        continue
      }
      switch definition.core {
      case .instance(let name, _):
        pushBase(unsupportedInstance)
        entries.append(.string("; omitted declaration of '\(name)' (missing type)"))
      case .recursive(let name, let shape):
        let symbol = getUniqueName(encoder, "CONSTANT_\(name)_")
        pushBase(.operator(symbol: symbol, arity: shape))
        entries.append(.string(declare(symbol, shape)))
      case .operator(let name, let body, _):
        let params: [ProofParam]
        if case .lambda(let lambdaParams, _) = body.core {
          params = lambdaParams
        } else {
          params = []
        }
        if params.contains(where: { $0.shape > 0 }) {
          pushBase(
            .secondOrder(name: name, shapes: params.map(\.shape)))
          entries.append(.string("; omitted declaration of '\(name)' (second-order)"))
          continue
        }
        let symbol = getUniqueName(encoder, name)
        var bodyIsLambda = false
        if case .lambda = body.core { bodyIsLambda = true }
        var type: Type?
        if isTyped && visibility == .hidden && !bodyIsLambda {
          let suffix = index + 1 < context.count ? Array(context[(index + 1)...]) : []
          let rest = Expr(.sequent(Sequent(context: suffix, active: sequent.active)))
          type = try searchDeclarationType(encoder, rest, true, env, hypothesis)
        }
        if let type {
          pushBase(.constant(symbol: symbol, type: type))
          entries.append(.string(declare(symbol, 0, getSort(type))))
        } else {
          pushBase(.operator(symbol: symbol, arity: params.count))
          entries.append(.string(declare(symbol, params.count)))
        }
      default:
        pushBase(unsupportedDefn)
      }
    case .fact(let fact):
      let expression = fact.expression
      if fact.visibility == .hidden {
        pushBase(unsupportedFact)
        if !isCompact { entries.append(.string("; hidden fact")) }
        continue
      }
      let isOmitted = isSecondOrder(expression)
      let factEntries = getEntries(
        encoder,
        "(assert \(try encodeBool(encoder, expression, env, isOmitted ? hypothesisOmitted : hypothesis)))"
      )
      pushBase(unsupportedFact)
      if isOmitted {
        for entry in factEntries {
          if case .string(let text) = entry {
            entries.append(.omitted(OmittedFact(omitted: text)))
          } else {
            entries.append(entry)
          }
        }
        if !isCompact { entries.append(.string("; omitted fact (second-order)")) }
      } else {
        pushEntries(factEntries)
      }
    }
  }
  return EncodedContext(env: env, entries: entries)
}

private func isWordCharCode(_ code: UInt16) -> Bool {
  (code >= 48 && code <= 57) || (code >= 65 && code <= 90) || (code >= 97 && code <= 122)
    || code == 95
}

private func hasIdvWord(_ line: String) -> Bool {
  let units = encodeUnits(line)
  var pos = encodeIndexOf(units, "Idv", 0)
  while pos != -1 {
    let before = pos == 0 ? UInt16(0) : units[pos - 1]
    let after = pos + 3 < units.count ? units[pos + 3] : UInt16(0)
    if !isWordCharCode(before) && !isWordCharCode(after) { return true }
    pos = encodeIndexOf(units, "Idv", pos + 3)
  }
  return false
}

private func getNamedLabel(_ line: String) -> String? {
  let units = Array(line.utf16)
  guard units.suffix(3).elementsEqual([124, 41, 41]) else { return nil }
  let end = units.count - 3
  var start = 0
  while start < end {
    let found = encodeIndexOf(units, ":named |", start)
    if found == -1 || found + 8 > end { return nil }
    let label = units[(found + 8)..<end]
    if !label.contains(124) { return String(decoding: label, as: UTF16.self) }
    start = found + 1
  }
  return nil
}

func encodeSmt(
  _ prepared: Sequent, _ session: EncodingSession, _ header: SmtHeader,
  _ encoding: SmtEncoding, _ isCompact: Bool = false
) throws -> String {
  let preparedSequent = Sequent(
    context: try prepareSmtHyps(prepared.context, encoding.rewriteLevel != 0),
    active: try simplifyAndSortRecords(prepared.active))
  let sequent = try simplifySets(preparedSequent, encoding.rewriteLevel)
  let encoder = createEncoder(session, encoding)
  let context = try encodeContext(sequent, encoder, isCompact)
  var goal: [Entry] = []
  if !isSecondOrder(sequent.active) {
    goal = getEntries(
      encoder,
      "(assert (! (not \(try encodeBool(encoder, sequent.active, context.env, goalMode))) :named |Goal|))"
    )
  }
  let resolve = createPrinter(encoder.declared)
  let allEntries = goal.isEmpty ? context.entries : context.entries + goal
  let collected = try collectSymbols(allEntries, encoder, isCompact)
  let sortedSymbols = try ArraySort.sort(collected.symbols.entries) { compareNames($0.key, $1.key) }
  var declarations: [String] = []
  for symbol in sortedSymbols {
    if let declaration = symbol.value.declaration { declarations.append(declaration) }
  }
  var labels = Set<String>()
  // Deviation from tlapm: it repeats a label, such as for "b a" # "z" and "a" # "z b", and Z3 stops.
  func getUniqueLabel(_ label: String) -> String {
    if labels.contains(label) { return getUniqueLabel("\(label)'") }
    labels.insert(label)
    return label
  }
  let sortedAxioms = try ArraySort.sort(collected.axioms.entries.map(\.value), compareAxioms)
  let keys = Set(collected.axioms.entries.map(\.key))

  if isCompact {
    var parts: [String] = ["(set-logic \(header.logic))\n", ""]
    var isIdvUsed = false
    func emitLine(_ line: String) {
      if !isIdvUsed && hasIdvWord(line) { isIdvUsed = true }
      if line.utf16.first != 59 { parts.append("\(resolve(line))\n") }
    }
    for declaration in declarations { emitLine(declaration) }
    for entry in sortedAxioms {
      guard let formula = entry.formula else { continue }
      let uniqueLabel = getUniqueLabel(entry.label)
      if let resolvedFormula = entry.resolvedFormula, let boundNames = entry.boundNames,
        resolve.canUsePreResolved(boundNames)
      {
        if !isIdvUsed && hasIdvWord(formula) { isIdvUsed = true }
        parts.append("(assert (! \(resolvedFormula) :named |\(uniqueLabel)|))\n")
      } else {
        emitLine("(assert (! \(formula) :named |\(uniqueLabel)|))")
      }
    }
    func emitEntries(_ entries: [Entry]) {
      for entry in entries {
        switch entry {
        case .string(let line):
          emitLine(line)
        case .omitted:
          break
        case .flattened(let flat):
          for line in flat.getLines(keys) { emitLine(line) }
        }
      }
    }
    emitEntries(context.entries)
    emitEntries(goal)
    if !isIdvUsed {
      for hyp in sequent.context {
        if case .defn(let definition) = hyp.core {
          switch definition.definition.core {
          case .operator, .recursive:
            if !isExpanded(definition) {
              isIdvUsed = true
            }
          default:
            break
          }
          if isIdvUsed { break }
        }
      }
    }
    if isIdvUsed { parts[1] = "(declare-sort Idv 0)\n" }
    parts.append("(check-sat)\n(exit)\n")
    return parts.joined()
  }

  var axioms: [String] = []
  var axiomMeta: [Axiom?] = []
  var axiomLabels: [String] = []
  for entry in sortedAxioms {
    if let formula = entry.formula {
      let uniqueLabel = getUniqueLabel(entry.label)
      axioms.append("(assert (! \(formula) :named |\(uniqueLabel)|))")
      axiomMeta.append(entry)
      axiomLabels.append(uniqueLabel)
    } else {
      axioms.append("; omitted fact (second-order)")
      axiomMeta.append(nil)
      axiomLabels.append("")
    }
  }
  func pushResolvedLines(_ target: inout [String], _ entries: [Entry]) {
    for entry in entries {
      switch entry {
      case .string(let line):
        target.append(line)
      case .omitted:
        break
      case .flattened(let flat):
        target.append(contentsOf: flat.getLines(keys))
      }
    }
  }
  var hypotheses = declarations + axioms
  pushResolvedLines(&hypotheses, context.entries)
  var lines = hypotheses
  if !goal.isEmpty { pushResolvedLines(&lines, goal) }
  var isIdvUsed = false
  for line in lines where hasIdvWord(line) {
    isIdvUsed = true
    break
  }
  if !isIdvUsed {
    for hyp in sequent.context {
      if case .defn(let definition) = hyp.core {
        switch definition.definition.core {
        case .operator, .recursive:
          if !isExpanded(definition) { isIdvUsed = true }
        default:
          break
        }
        if isIdvUsed { break }
      }
    }
  }
  let declCount = declarations.count
  let axiomEnd = declCount + axioms.count
  func resolveLineAt(_ index: Int, _ line: String) -> String {
    if index >= declCount && index < axiomEnd {
      let entry = axiomMeta[index - declCount]
      if let entry, let resolvedFormula = entry.resolvedFormula,
        let boundNames = entry.boundNames, resolve.canUsePreResolved(boundNames)
      {
        return "(assert (! \(resolvedFormula) :named |\(axiomLabels[index - declCount])|))"
      }
    }
    return resolve(line)
  }
  func printCommand(_ line: String, _ index: Int) -> String {
    if line.hasPrefix(";") { return line }
    let command = layOutCommand(resolveLineAt(index, line))
    guard let name = getNamedLabel(line) else { return command }
    let title = name == "Goal" ? name : "Axiom: \(name)"
    return ";; \(title)\n\(command)"
  }
  var output = ""
  output += ";; TLA+ Proof Manager \(header.version)\n"
  output += ";; Proof obligation #\(header.id)\n"
  output += ";; Generated from \(header.location)\n\n"
  output += "(set-logic \(header.logic))\n\n"
  output += ";; Sorts\n\n"
  output += isIdvUsed ? "(declare-sort Idv 0)\n" : ""
  output += "\n;; Hypotheses\n\n"
  output += hypotheses.isEmpty ? "\n" : ""
  for (index, line) in lines.enumerated() {
    output += "\(printCommand(line, index))\n\n"
  }
  output += "(check-sat)\n(exit)\n"
  return output
}
