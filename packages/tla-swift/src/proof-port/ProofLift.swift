/// tla-ts src/typescript/spec/proof-lift.ts
import Foundation

struct ProofLiftedOperator {
  let name: String
  let body: Expression
  let parts: OrderedMap<String, Definition>
  let lemma: String
  let definitions: [String]
  let proof: String
}

private final class ProofLiftContext {
  let name: String
  let parts = OrderedMap<String, Definition>()
  let known = OrderedMap<String, String>()

  init(name: String) {
    self.name = name
  }
}

private func liftZeroLocation() -> SourceLocation { Point(line: 0, column: 0) }

private func getLiftApplication(_ op: String, _ args: [Expression]) -> Expression {
  if args.isEmpty {
    let ident = Expression(kind: .identifier, location: liftZeroLocation())
    ident.name = op
    return ident
  }
  let apply = Expression(kind: .apply, location: liftZeroLocation())
  apply.operatorName = op
  apply.args = args
  return apply
}

private func createOperatorDefinition(
  _ name: String, _ params: [String], _ body: Expression
) -> Definition {
  let def = Definition(
    kind: .operatorDef,
    name: name,
    body: body,
    isLocal: false,
    isRecursive: false,
    location: liftZeroLocation())
  def.params = params.map { OperatorParam(name: $0, arity: 0) }
  return def
}

private func printLiftExpression(_ expression: Expression) throws -> String {
  let text = try printDefinition(createOperatorDefinition("Printed", [], expression))
  guard text.hasPrefix("Printed ==") else { return text }
  var rest = text.dropFirst("Printed ==".count)
  while let first = rest.first, first == " " || first == "\t" || first == "\n" || first == "\r" {
    rest = rest.dropFirst()
  }
  return String(rest)
}

private func inlineExpressions(
  _ expression: Expression,
  _ definitions: OrderedMap<String, Definition>,
  _ collecting: OrderedSet<String>,
  _ inlined: inout OrderedSet<String>
) throws -> Expression {
  var count = 0
  func visit(_ inner: Expression) throws -> Expression {
    if inner.kind == .apply,
      let opName = inner.operatorName,
      let definition = definitions.get(opName),
      definition.kind == .operatorDef,
      !definition.isRecursive,
      !collecting.has(definition.name),
      definition.params.contains(where: { $0.arity > 0 })
    {
      inlined.add(definition.name)
      count += 1
      let renamed = try proofExprRenameBound(definition.body, "Js\(count)")
      let replacements = OrderedMap<String, Expression>()
      for (index, param) in definition.params.enumerated() where index < inner.args.count {
        replacements.set(param.name, inner.args[index])
      }
      return try visit(try proofExprApplyOperators(renamed, replacements))
    }
    if inner.kind == .letIn {
      let operators = OrderedMap<String, Expression>()
      var kept: [Definition] = []
      for definition in inner.definitions {
        if definition.kind == .function || definition.isRecursive { return inner }
        let body = try proofExprApplyOperators(definition.body, operators)
        if definition.params.isEmpty {
          kept.append(proofExprCopyDefinition(definition, body: try visit(body)))
          continue
        }
        let lambda = Expression(kind: .lambda, location: definition.location)
        lambda.params = definition.params.map(\.name)
        lambda.body = body
        operators.set(definition.name, lambda)
      }
      guard let innerBody = inner.body else { return inner }
      let body = try visit(try proofExprApplyOperators(innerBody, operators))
      if kept.isEmpty { return body }
      let next = inner.copy()
      next.definitions = kept
      next.body = body
      return next
    }
    return try proofExprMapScoped(inner) { child, _, _ in try visit(child) }
  }
  return try visit(expression)
}

func proofLiftInlineLocals(_ expression: Expression) throws -> Expression {
  var inlined = OrderedSet<String>()
  return try inlineExpressions(
    expression, OrderedMap<String, Definition>(), OrderedSet<String>(), &inlined)
}

private func isReadingAt(_ expression: Expression) -> Bool {
  if expression.kind == .exceptAt { return true }
  var isFound = false
  _ = proofExprMapScoped(expression) { inner, _, isUpdate in
    if !isUpdate && isReadingAt(inner) { isFound = true }
    return inner
  }
  return isFound
}

private func replaceAt(_ value: Expression, _ previous: Expression, _ name: String) -> Expression {
  if value.kind == .exceptAt { return previous }
  return proofExprMapScoped(value) { inner, names, isUpdate in
    (isUpdate || names.contains(name)) ? inner : replaceAt(inner, previous, name)
  }
}

private func getFieldReads(_ expression: Expression) -> Expression? {
  guard expression.kind == .except,
    let state = expression.function,
    state.kind == .identifier,
    let stateName = state.name
  else { return nil }
  var fields: [String] = []
  for update in expression.updates {
    if update.path.count == 1, update.path[0].kind == .field, let name = update.path[0].name {
      fields.append(name)
    }
  }
  if OrderedSet<String>(fields).size < expression.updates.count { return nil }
  let next = expression.copy()
  var updates: [ExceptUpdate] = []
  updates.reserveCapacity(expression.updates.count)
  for (index, update) in expression.updates.enumerated() {
    let access = Expression(kind: .fieldAccess, location: expression.location)
    access.record = state
    access.field = fields[index]
    updates.append(
      ExceptUpdate(
        path: update.path,
        value: replaceAt(update.value, access, stateName),
        range: update.range))
  }
  next.updates = updates
  return next
}

private func writeFieldReads(_ body: Expression) -> Expression {
  let expression = proofExprMapScoped(body) { inner, _, _ in writeFieldReads(inner) }
  return getFieldReads(expression) ?? expression
}

private struct NamedUpdate {
  let application: String
  let update: String
  let reads: String
  let params: [String]
}

private func nameUpdates(
  _ expression: Expression,
  _ locals: OrderedSet<String>,
  _ named: inout [NamedUpdate]
) throws -> Expression {
  let isReading =
    expression.kind == .except
    && expression.updates.count > 1
    && expression.updates.contains(where: { isReadingAt($0.value) })
  if !isReading || getFieldReads(expression) == nil {
    return try proofExprMapScoped(expression) { inner, names, _ in
      try nameUpdates(inner, proofExprAddNames(locals, names), &named)
    }
  }
  let params = proofExprGetExpressionReferences(expression).items.filter { locals.has($0) }
  let application = getLiftApplication(
    "JsUpdate_\(named.count + 1)", params.map { getLiftApplication($0, []) })
  named.append(
    NamedUpdate(
      application: try printLiftExpression(application),
      update: try printLiftExpression(expression),
      reads: try printLiftExpression(writeFieldReads(expression)),
      params: params))
  return application
}

private func isBuilding(_ expression: Expression) -> Bool {
  (expression.kind == .functionConstruction && !isRecursiveConstruction(expression))
    || expression.kind == .setFilter
    || expression.kind == .setMap
    || expression.kind == .choose
    || (expression.kind == .apply && expression.args.contains(where: { $0.kind == .lambda }))
}

private func createPart(
  _ expression: Expression,
  _ locals: OrderedSet<String>,
  _ context: ProofLiftContext
) -> Expression {
  let args = OrderedMap<String, (name: String, value: Expression)>()
  func isUsing(_ inner: Expression, _ names: OrderedSet<String>) -> Bool {
    proofExprGetExpressionReferences(inner).items.contains(where: { names.has($0) })
  }
  func visit(
    _ inner: Expression, _ bound: OrderedSet<String>, _ isInUpdate: Bool
  ) -> Expression {
    let isAtRead = isReadingAt(inner)
    if isUsing(inner, bound) || (isAtRead && isInUpdate) {
      return proofExprMapScoped(inner) { child, names, isUpdate in
        visit(child, proofExprAddNames(bound, names), isInUpdate || isUpdate)
      }
    }
    if inner.kind == .lambda || (!isAtRead && !isUsing(inner, locals)) { return inner }
    let text = proofAstNormalForm(inner)
    let known: (name: String, value: Expression)
    if let existing = args.get(text) {
      known = existing
    } else {
      known = (name: "jsPart\(args.size + 1)", value: inner)
      args.set(text, known)
    }
    let ident = Expression(kind: .identifier, location: inner.location)
    ident.name = known.name
    return ident
  }
  let body = proofExprMapScoped(expression) { inner, names, _ in
    if inner.kind == .lambda, let lambdaBody = inner.body {
      let next = inner.copy()
      next.body = visit(lambdaBody, OrderedSet<String>(inner.params), false)
      return next
    }
    return visit(inner, OrderedSet<String>(names), false)
  }
  let argEntries = args.entries.map(\.value)
  let params = argEntries.map(\.name)
  let text = proofArmPrintOperator(createOperatorDefinition("JsPart", params, body)) ?? ""
  let opName: String
  if let existing = context.known.get(text) {
    opName = existing
  } else {
    opName = "JsPart_\(context.name)_\(context.parts.size + 1)"
    context.known.set(text, opName)
  }
  context.parts.set(opName, createOperatorDefinition(opName, params, body))
  return getLiftApplication(opName, argEntries.map(\.value))
}

private func liftExpression(
  _ expression: Expression,
  _ locals: OrderedSet<String>,
  _ context: ProofLiftContext
) -> Expression {
  let lifted = proofExprMapScoped(expression) { inner, names, _ in
    liftExpression(inner, proofExprAddNames(locals, names), context)
  }
  return isBuilding(lifted) ? createPart(lifted, locals, context) : lifted
}

func proofLiftOperator(
  _ definition: Definition?,
  _ op: String,
  _ definitions: OrderedMap<String, Definition>,
  _ collecting: OrderedSet<String>
) throws -> ProofLiftedOperator? {
  guard let definition,
    definition.kind == .operatorDef,
    !definition.params.contains(where: { $0.arity > 0 })
  else { return nil }
  let params = definition.params.map(\.name)
  let context = ProofLiftContext(name: definition.name)
  var inlined = OrderedSet<String>()
  let inlinedBody = try inlineExpressions(definition.body, definitions, collecting, &inlined)
  let built = liftExpression(inlinedBody, OrderedSet<String>(params), context)
  if context.parts.size == 0 { return nil }
  let body = writeFieldReads(built)
  let name = "JsLift_\(definition.name)"
  let lemma = "JsLifted_\(definition.name)"
  let allDefs = context.parts.entries.map(\.value) + [createOperatorDefinition(name, params, body)]
  let printed = allDefs.map(proofArmPrintOperator)
  let texts = printed.compactMap { $0 }
  if texts.count < printed.count { return nil }
  let args = params.isEmpty ? "" : "(\(params.joined(separator: ", ")))"
  let quantifier = params.isEmpty ? "" : "\\A \(params.joined(separator: ", ")) : "
  var named: [NamedUpdate] = []
  let stated = try printLiftExpression(try nameUpdates(built, OrderedSet<String>(params), &named))
  let updates = named.indices.map { "JsUpdate_\($0 + 1)" }.joined(separator: ", ")
  let defined = ([op] + context.parts.entries.map(\.key) + inlined.items).joined(separator: ", ")
  let applied = "\(quantifier)\(op)\(args) = "
  func getUnfolding(_ level: String, _ right: String, _ names: String) -> String {
    let trimmed = level.trimmingCharacters(in: .whitespaces)
    return [
      "\(level)1. \(applied)\(op)\(args) OBVIOUS",
      "\(level) USE DEF \(names)",
      "\(level) USE \(trimmed)1, (\(applied)\(right))",
      "\(level) HIDE DEF \(names)",
      "\(level) QED OBVIOUS",
    ].joined(separator: "\n")
  }
  var proofLines = ["LEMMA \(lemma) == \(applied)\(name)\(args)"]
  if named.isEmpty {
    proofLines.append(getUnfolding("  <1>", "\(name)\(args)", "\(defined), \(name)"))
  } else {
    let defs = named.map { "\($0.application) == \($0.update)" }.joined(separator: "\n")
    proofLines.append("  <1> DEFINE \(defs)")
    proofLines.append("  <1>1. \(applied)\(stated)")
    proofLines.append(getUnfolding("    <2>", stated, "\(defined), \(updates)"))
    for (index, update) in named.enumerated() {
      proofLines.append(
        "  <1>\(index + 2). \\A \(update.params.joined(separator: ", ")) : \(update.application) = \(update.reads) BY JsSMT"
      )
    }
    proofLines.append("  <1> HIDE DEF \(updates)")
    let refs = named.indices.map { "<1>\($0 + 2)" }.joined(separator: ", ")
    proofLines.append("  <1> QED BY JsSMT, \(refs), <1>1 DEF \(name)")
  }
  return ProofLiftedOperator(
    name: name,
    body: body,
    parts: context.parts,
    lemma: lemma,
    definitions: texts,
    proof: proofLines.joined(separator: "\n"))
}

func proofLiftExpandParts(
  _ expression: Expression,
  _ parts: OrderedMap<String, Definition>
) throws -> Expression {
  try proofExprMapExpression(expression) { inner in
    let opName: String
    if inner.kind == .apply, let name = inner.operatorName {
      opName = name
    } else if inner.kind == .identifier, let name = inner.name {
      opName = name
    } else {
      return inner
    }
    guard let part = parts.get(opName) else { return inner }
    let args = inner.kind == .apply ? inner.args : []
    let replacements = OrderedMap<String, Expression>()
    for (index, param) in part.params.enumerated() where index < args.count {
      replacements.set(param.name, args[index])
    }
    return try proofLiftExpandParts(try proofExprApplyOperators(part.body, replacements), parts)
  }
}
