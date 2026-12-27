import Foundation

struct SmtHeader {
  var version: String
  var id: Int
  var location: String
  var logic: String
}

private func compareNames(_ left: String, _ right: String) -> Int {
  let leftUnits = Array(left.utf16)
  let rightUnits = Array(right.utf16)
  for (first, second) in zip(leftUnits, rightUnits) where first != second {
    return first < second ? -1 : 1
  }
  return leftUnits.count - rightUnits.count
}

private func isSameFieldSet(_ left: [ObligationField], _ right: [ObligationField]) -> Bool {
  left.count == right.count
    && left.allSatisfy { field in right.contains { $0.name == field.name } }
    && right.allSatisfy { field in left.contains { $0.name == field.name } }
}

private func conjoinRight(_ items: [Expr]) -> Expr {
  if items.count == 1 { return items[0] }
  return applyBuiltin(.conj, [items[0], conjoinRight(Array(items.dropFirst()))], from: items[0])
}

private func decompose(_ left: Expr, _ right: Expr, _ from: Expr) -> Expr {
  guard case .record(let leftFields) = left.kind,
    case .record(let rightFields) = right.kind,
    isSameFieldSet(leftFields, rightFields)
  else {
    return applyBuiltin(.eq, [left, right], from: from)
  }
  return conjoinRight(
    leftFields.map { field in
      let otherValue = rightFields.first { $0.name == field.name }?.value ?? field.value
      return decompose(field.value, otherValue, from)
    })
}

private func isFieldsSorted(_ fields: [ObligationField]) -> Bool {
  if fields.count < 2 { return true }
  for i in 1..<fields.count where compareNames(fields[i - 1].name, fields[i].name) > 0 {
    return false
  }
  return true
}

private func simplifyRecordEqualities(_ expression: Expr) -> Expr {
  let inner = mapChildren(expression, simplifyRecordEqualities)
  if case .apply(let op, let args) = inner.kind,
    case .internal(.eq) = op.kind, args.count == 2,
    case .record = args[0].kind, case .record = args[1].kind
  {
    return placeAt(decompose(args[0], args[1], inner).kind, from: inner)
  }
  return inner
}

private func sortRecordFields(_ expression: Expr) -> Expr {
  switch expression.kind {
  case .record(let fields):
    if isFieldsSorted(fields) { return expression }
    let sorted = fields.sorted { compareNames($0.name, $1.name) < 0 }
    return Expr(
      .record(sorted), location: expression.location, isAtomic: expression.isAtomic)
  case .rect(let fields):
    if isFieldsSorted(fields) { return expression }
    let sorted = fields.sorted { compareNames($0.name, $1.name) < 0 }
    return Expr(.rect(sorted), location: expression.location, isAtomic: expression.isAtomic)
  default:
    return mapChildren(expression, sortRecordFields)
  }
}

private func simplifyAndSortList(_ items: [Expr]) -> [Expr] {
  items.map(simplifyAndSortRecords)
}

private func simplifyAndSortBounds(_ bounds: [ObligationBound]) -> [ObligationBound] {
  bounds.map { bound in
    if case .domain(let expression) = bound.domain {
      let mapped = simplifyAndSortRecords(expression)
      var copy = bound
      copy.domain = .domain(mapped)
      return copy
    }
    return bound
  }
}

private func simplifyAndSortRecords(_ expression: Expr) -> Expr {
  switch expression.kind {
  case .ix, .internal, .opaque, .string, .num, .at:
    return expression
  case .apply(let op, let args):
    if case .internal(.eq) = op.kind, args.count == 2,
      case .record = args[0].kind, case .record = args[1].kind
    {
      return sortRecordFields(simplifyRecordEqualities(expression))
    }
    if case .internal = op.kind {
      return Expr(
        .apply(op, simplifyAndSortList(args)), location: expression.location,
        isAtomic: expression.isAtomic)
    }
    let mappedOp = simplifyAndSortRecords(op)
    let mappedArgs = simplifyAndSortList(args)
    return Expr(
      .apply(mappedOp, mappedArgs), location: expression.location, isAtomic: expression.isAtomic)
  case .fcnApp(let function, let args):
    let mappedFunction = simplifyAndSortRecords(function)
    let mappedArgs = simplifyAndSortList(args)
    return Expr(
      .fcnApp(mappedFunction, mappedArgs), location: expression.location,
      isAtomic: expression.isAtomic)
  case .list(let bullet, let items):
    return Expr(
      .list(bullet, simplifyAndSortList(items)), location: expression.location,
      isAtomic: expression.isAtomic)
  case .setEnum(let elements):
    return Expr(
      .setEnum(simplifyAndSortList(elements)), location: expression.location,
      isAtomic: expression.isAtomic)
  case .tuple(let elements):
    return Expr(
      .tuple(simplifyAndSortList(elements)), location: expression.location,
      isAtomic: expression.isAtomic)
  case .dot(let inner, let field):
    return Expr(
      .dot(simplifyAndSortRecords(inner), field), location: expression.location,
      isAtomic: expression.isAtomic)
  case .parens(let inner, let form):
    return Expr(
      .parens(simplifyAndSortRecords(inner), form), location: expression.location,
      isAtomic: expression.isAtomic)
  case .with(let inner, let method):
    return Expr(
      .with(simplifyAndSortRecords(inner), method), location: expression.location,
      isAtomic: expression.isAtomic)
  case .arrow(let domain, let range):
    return Expr(
      .arrow(simplifyAndSortRecords(domain), simplifyAndSortRecords(range)),
      location: expression.location, isAtomic: expression.isAtomic)
  case .ifExpr(let condition, let consequent, let alternative):
    return Expr(
      .ifExpr(
        simplifyAndSortRecords(condition), simplifyAndSortRecords(consequent),
        simplifyAndSortRecords(alternative)),
      location: expression.location, isAtomic: expression.isAtomic)
  case .quant(let quantifier, let bounds, let body):
    return Expr(
      .quant(quantifier, simplifyAndSortBounds(bounds), simplifyAndSortRecords(body)),
      location: expression.location, isAtomic: expression.isAtomic)
  case .fcn(let bounds, let body):
    return Expr(
      .fcn(simplifyAndSortBounds(bounds), simplifyAndSortRecords(body)),
      location: expression.location, isAtomic: expression.isAtomic)
  case .setSt(let name, let domain, let body):
    return Expr(
      .setSt(name, simplifyAndSortRecords(domain), simplifyAndSortRecords(body)),
      location: expression.location, isAtomic: expression.isAtomic)
  case .setOf(let element, let bounds):
    return Expr(
      .setOf(simplifyAndSortRecords(element), simplifyAndSortBounds(bounds)),
      location: expression.location, isAtomic: expression.isAtomic)
  case .lambda(let params, let body):
    return Expr(
      .lambda(params, simplifyAndSortRecords(body)), location: expression.location,
      isAtomic: expression.isAtomic)
  case .tquant(let quantifier, let names, let body):
    return Expr(
      .tquant(quantifier, names, simplifyAndSortRecords(body)), location: expression.location,
      isAtomic: expression.isAtomic)
  case .record(let fields):
    let inner = mapChildren(expression, simplifyRecordEqualities)
    if case .record(let innerFields) = inner.kind, isFieldsSorted(innerFields) { return inner }
    if case .record(let innerFields) = inner.kind {
      let sorted = innerFields.sorted { compareNames($0.name, $1.name) < 0 }
      return Expr(.record(sorted), location: inner.location, isAtomic: inner.isAtomic)
    }
    return inner
  case .rect(let fields):
    let inner = mapChildren(expression, simplifyRecordEqualities)
    if case .rect(let innerFields) = inner.kind, isFieldsSorted(innerFields) { return inner }
    if case .rect(let innerFields) = inner.kind {
      let sorted = innerFields.sorted { compareNames($0.name, $1.name) < 0 }
      return Expr(.rect(sorted), location: inner.location, isAtomic: inner.isAtomic)
    }
    return inner
  default:
    return mapChildren(expression, simplifyAndSortRecords)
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

private func encodeIndexOf(_ units: [UInt16], _ text: String, from start: Int) -> Int {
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

private func encodeStartsWith(_ units: [UInt16], _ text: String, at start: Int) -> Bool {
  let target = Array(text.utf16)
  if start < 0 || start + target.count > units.count { return false }
  return Array(units[start..<(start + target.count)]) == target
}

private func collectSymbols(
  _ entries: [SmtEntry], _ encoder: SmtEncoder, _ isCompact: Bool
) throws -> (symbols: [String: SmtSymbolSpec], axioms: [String: SmtAxiom]) {
  var state = SmtCollectState(
    encoding: encoder.encoding,
    isCompact: isCompact,
    recordFields: encoder.recordFields,
    setTypes: encoder.setTypes,
    strings: [],
    stringSymbols: [],
    integers: [],
    integerSymbols: [],
    isFunConstr: false,
    isFunSet: false,
    isExcept: false,
    tuples: [],
    records: [],
    anonymous: encoder.anonymous)
  var symbols: [String: SmtSymbolSpec] = [:]
  var axioms: [String: SmtAxiom] = [:]
  var work: [String] = []
  func add(_ name: String) throws {
    if symbols[name] != nil { return }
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
      if symbols[next] != nil { continue }
      let spec = try getSymbolSpec(next, &state)
      symbols[next] = spec
      for dep in spec.deps where symbols[dep] == nil {
        work.append(dep)
      }
      for entry in spec.axioms {
        axioms[getAxiomKey(entry)] = entry
      }
    }
  }
  let flattened = encoder.flattener.flattened
  let hasFlattened = !flattened.isEmpty
  var seenBuiltins = Set<String>()
  func visitToken(_ token: String) throws {
    if seenBuiltins.contains(token) { return }
    seenBuiltins.insert(token)
    if let builtin = getTlaName(token) { try add(builtin) }
  }
  func visitFast(_ text: String) throws {
    let units = encodeUnits(text)
    let prefixLen = TLA_PREFIX.utf16.count
    var pos = encodeIndexOf(units, TLA_PREFIX, from: 0)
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
        pos = encodeIndexOf(units, TLA_PREFIX, from: end)
      } else {
        pos = encodeIndexOf(units, TLA_PREFIX, from: pos + prefixLen)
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
        if let flat = flattened[token] {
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
    axioms[getAxiomKey(distinct)] = distinct
  }
  return (symbols, axioms)
}

private let HYPOTHESIS = SmtMode(isOmitted: false, polarity: .negative, at: nil, depth: 0)
private let HYPOTHESIS_OMITTED = SmtMode(isOmitted: true, polarity: .negative, at: nil, depth: 0)
private let GOAL_MODE = SmtMode(isOmitted: false, polarity: .positive, at: nil, depth: 0)

private let UNSUPPORTED_EXPANDED: SmtBinding = .unsupported(reason: "an expanded definition")
private let UNSUPPORTED_INSTANCE: SmtBinding = .unsupported(reason: "an instance")
private let UNSUPPORTED_DEFN: SmtBinding = .unsupported(reason: "a definition")
private let UNSUPPORTED_FACT: SmtBinding = .unsupported(reason: "a reference to a fact")

private func isExpanded(_ hyp: Hyp) -> Bool {
  guard case .defn(let definition, _, let visibility, _, _) = hyp.kind else { return false }
  switch definition.kind {
  case .bpragma:
    return true
  case .operator:
    return visibility == .visible
  default:
    return false
  }
}

private func isSecondOrder(_ expression: Expr) -> Bool {
  guard case .sequent(let sequent) = expression.kind else { return false }
  return sequent.context.contains { hyp in
    if case .fresh(_, let shape, _, _, _) = hyp.kind { return shape > 0 }
    return false
  }
}

private struct SmtEncodedContext {
  var env: SmtEnv?
  var entries: [SmtEntry]
}

private func prepareSmtHyps(_ hyps: [Hyp], _ isAll: Bool) -> [Hyp] {
  var result: [Hyp] = []
  for hyp in hyps {
    if isAll {
      result.append(mapHyp(hyp, simplifyAndSortRecords, "all"))
      continue
    }
    switch hyp.kind {
    case .fact(let expression, let visibility, let time, let useLocation):
      if visibility == .hidden { continue }
      let mapped = simplifyAndSortRecords(expression)
      result.append(
        mapped === expression
          ? hyp
          : Hyp(
            kind: .fact(
              expression: mapped, visibility: visibility, time: time,
              useLocation: useLocation),
            location: hyp.location))
    case .fresh(let name, let shape, let level, let domain, let domainVisibility):
      guard let domain, domainVisibility != .hidden else { continue }
      let mapped = simplifyAndSortRecords(domain)
      result.append(
        mapped === domain
          ? hyp
          : Hyp(
            kind: .fresh(
              name: name, shape: shape, level: level, domain: mapped,
              domainVisibility: domainVisibility),
            location: hyp.location))
    default:
      continue
    }
  }
  return result
}

private let EMPTY_REST_SEQUENT = Sequent(context: [], active: Expr(.internal(.true)))

private func encodeContext(
  _ sequent: Sequent, _ encoder: SmtEncoder, _ isCompact: Bool
) throws -> SmtEncodedContext {
  let context = sequent.context
  let isTyped = encoder.encoding.isTyped
  var base: [SmtBinding] = []
  var env = createBaseEnv(base)
  func pushBase(_ binding: SmtBinding) {
    base.append(binding)
    env = createBaseEnv(base)
  }
  var entries: [SmtEntry] = []
  func pushEntries(_ items: [SmtEntry]) {
    entries.append(contentsOf: items)
  }
  for (index, hyp) in context.enumerated() {
    switch hyp.kind {
    case .fresh(let name, let shape, let level, let domain, let domainVisibility):
      _ = level
      let symbol = getUniqueName(encoder, name)
      if shape > 0 {
        pushBase(.operator(symbol: symbol, arity: shape))
        entries.append(.string(declare(symbol, shape)))
        continue
      }
      let suffix = index + 1 < context.count ? Array(context[(index + 1)...]) : []
      let restSequent = isTyped
        ? Sequent(context: suffix, active: sequent.active) : EMPTY_REST_SEQUENT
      let declared = try declareConstant(
        encoder, hyp, domainVisibility == .visible ? domain : nil, restSequent, env, HYPOTHESIS)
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
      var type: SmtType?
      var primedType: SmtType?
      if isTyped {
        let suffix = index + 1 < context.count ? Array(context[(index + 1)...]) : []
        let rest = Expr(.sequent(Sequent(context: suffix, active: sequent.active)))
        type = searchDeclarationType(encoder, rest, true, env, HYPOTHESIS)
        let variable: SmtBinding = .variable(
          name: name, symbol: symbol, primed: primed, type: type, primedType: nil)
        primedType = searchDeclarationType(
          encoder, rest, true, push(env, variable), HYPOTHESIS, "\(name)#prime")
      }
      pushBase(
        .variable(
          name: name, symbol: symbol, primed: primed, type: type, primedType: primedType))
      entries.append(.string(declare(symbol, 0, getSort(type))))
      entries.append(.string(declare(primed, 0, getSort(primedType))))
    case .defn(let definition, _, let visibility, _, _):
      if isExpanded(hyp) {
        pushBase(UNSUPPORTED_EXPANDED)
        continue
      }
      switch definition.kind {
      case .instance(let name, _):
        pushBase(UNSUPPORTED_INSTANCE)
        entries.append(.string("; omitted declaration of '\(name)' (missing type)"))
      case .recursive(let name, let shape):
        let symbol = getUniqueName(encoder, "CONSTANT_\(name)_")
        pushBase(.operator(symbol: symbol, arity: shape))
        entries.append(.string(declare(symbol, shape)))
      case .operator(let name, let body, _):
        let params: [ObligationParam]
        if case .lambda(let lambdaParams, _) = body.kind {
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
        if case .lambda = body.kind { bodyIsLambda = true }
        var type: SmtType?
        if isTyped && visibility == .hidden && !bodyIsLambda {
          let suffix = index + 1 < context.count ? Array(context[(index + 1)...]) : []
          let rest = Expr(.sequent(Sequent(context: suffix, active: sequent.active)))
          type = searchDeclarationType(encoder, rest, true, env, HYPOTHESIS)
        }
        if let type {
          pushBase(.constant(symbol: symbol, type: type))
          entries.append(.string(declare(symbol, 0, getSort(type))))
        } else {
          pushBase(.operator(symbol: symbol, arity: params.count))
          entries.append(.string(declare(symbol, params.count)))
        }
      default:
        pushBase(UNSUPPORTED_DEFN)
      }
    case .fact(let expression, let visibility, _, _):
      if visibility == .hidden {
        pushBase(UNSUPPORTED_FACT)
        if !isCompact { entries.append(.string("; hidden fact")) }
        continue
      }
      let isOmitted = isSecondOrder(expression)
      let factEntries = getEntries(
        encoder,
        "(assert \(try encodeBool(encoder, expression, env, isOmitted ? HYPOTHESIS_OMITTED : HYPOTHESIS)))")
      pushBase(UNSUPPORTED_FACT)
      if isOmitted {
        for entry in factEntries {
          if case .string(let text) = entry {
            entries.append(.omitted(SmtOmittedFact(omitted: text)))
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
  return SmtEncodedContext(env: env, entries: entries)
}

private func isWordCharCode(_ code: UInt16) -> Bool {
  (code >= 48 && code <= 57) || (code >= 65 && code <= 90) || (code >= 97 && code <= 122)
    || code == 95
}

private func hasIdvWord(_ line: String) -> Bool {
  let units = encodeUnits(line)
  var pos = encodeIndexOf(units, "Idv", from: 0)
  while pos != -1 {
    let before = pos == 0 ? UInt16(0) : units[pos - 1]
    let after = pos + 3 < units.count ? units[pos + 3] : UInt16(0)
    if !isWordCharCode(before) && !isWordCharCode(after) { return true }
    pos = encodeIndexOf(units, "Idv", from: pos + 3)
  }
  return false
}

private func getNamedLabel(_ line: String) -> String? {
  guard line.hasSuffix("))") else { return nil }
  let without = String(line.dropLast(2))
  guard let range = without.range(of: ":named |", options: .backwards) else { return nil }
  let label = without[range.upperBound...]
  guard label.hasSuffix("|") else { return nil }
  let inner = label.dropLast()
  return inner.contains("|") ? nil : String(inner)
}

func encodeSmt(
  _ prepared: Sequent, _ session: SmtEncodingSession, _ header: SmtHeader,
  _ encoding: SmtEncoding, _ isCompact: Bool = false
) throws -> String {
  let preparedSequent = Sequent(
    context: prepareSmtHyps(prepared.context, encoding.rewriteLevel != 0),
    active: simplifyAndSortRecords(prepared.active))
  let sequent = simplifySets(preparedSequent, encoding.rewriteLevel)
  let encoder = createEncoder(session, encoding)
  let context = try encodeContext(sequent, encoder, isCompact)
  var goal: [SmtEntry] = []
  if !isSecondOrder(sequent.active) {
    goal = getEntries(
      encoder,
      "(assert (! (not \(try encodeBool(encoder, sequent.active, context.env, GOAL_MODE))) :named |Goal|))")
  }
  let resolve = createSmtPrinter(encoder.declared)
  let allEntries = goal.isEmpty ? context.entries : context.entries + goal
  let collected = try collectSymbols(allEntries, encoder, isCompact)
  let sortedSymbols = collected.symbols.sorted { compareNames($0.key, $1.key) < 0 }
  var declarations: [String] = []
  for symbol in sortedSymbols {
    if let declaration = symbol.value.declaration { declarations.append(declaration) }
  }
  var labels = Set<String>()
  func getUniqueLabel(_ label: String) -> String {
    if labels.contains(label) { return getUniqueLabel("\(label)'") }
    labels.insert(label)
    return label
  }
  let sortedAxioms = collected.axioms.values.sorted { compareAxioms($0, $1) < 0 }
  let keys = Set(collected.axioms.keys)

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
    func emitEntries(_ entries: [SmtEntry]) {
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
        if case .defn(let definition, _, _, _, _) = hyp.kind {
          switch definition.kind {
          case .operator, .recursive:
            if !isExpanded(hyp) {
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
  var axiomMeta: [SmtAxiom?] = []
  var axiomLabels: [String] = []
  for entry in sortedAxioms {
    if entry.formula == nil {
      axioms.append("; omitted fact (second-order)")
      axiomMeta.append(nil)
      axiomLabels.append("")
    } else {
      let uniqueLabel = getUniqueLabel(entry.label)
      axioms.append("(assert (! \(entry.formula!) :named |\(uniqueLabel)|))")
      axiomMeta.append(entry)
      axiomLabels.append(uniqueLabel)
    }
  }
  func pushResolvedLines(_ target: inout [String], _ entries: [SmtEntry]) {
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
      if case .defn(let definition, _, _, _, _) = hyp.kind {
        switch definition.kind {
        case .operator, .recursive:
          if !isExpanded(hyp) { isIdvUsed = true }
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
