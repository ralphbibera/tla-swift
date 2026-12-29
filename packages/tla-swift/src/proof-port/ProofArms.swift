/// tla-ts src/typescript/spec/proof-arms.ts
import Foundation

struct ProofArmUnfolding {
  let domain: String
  let body: String
  let unfold: String
  let premise: String?
  let enter: String?
  let condition: Expression?
}

struct ProofArm {
  let kept: [Int]
  let body: String
  let lemma: String
  let premise: String?
  let enter: String?
  let definitions: [String]
  let proofs: [String]
}

private let armLimit = 8
private func zeroLocation() -> SourceLocation { Point(line: 0, column: 0) }

func proofJsonString(_ text: String) -> String {
  var out = "\""
  for unit in text.utf16 {
    switch unit {
    case 34: out += "\\\""
    case 92: out += "\\\\"
    case 8: out += "\\b"
    case 12: out += "\\f"
    case 10: out += "\\n"
    case 13: out += "\\r"
    case 9: out += "\\t"
    case 0..<32:
      let hex = String(unit, radix: 16)
      out += "\\u\(String(repeating: "0", count: max(0, 4 - hex.count)))\(hex)"
    default:
      if let scalar = Unicode.Scalar(unit) {
        out.unicodeScalars.append(scalar)
      } else {
        out += "\\u\(String(unit, radix: 16))"
      }
    }
  }
  out += "\""
  return out
}

func proofAstNormalForm(_ expression: Expression) -> String {
  func fmtStr(_ value: String?) -> String { value.map(proofJsonString) ?? "null" }
  func fmtPattern(_ pattern: BoundPattern?) -> String {
    guard let pattern else { return "null" }
    if pattern.kind == .name {
      return "{\"kind\":\"Name\",\"name\":\(fmtStr(pattern.name))}"
    }
    return
      "{\"kind\":\"Tuple\",\"names\":[\(pattern.names.map(proofJsonString).joined(separator: ","))]}"
  }
  func fmtBound(_ bound: Bound) -> String {
    "{\"pattern\":\(fmtPattern(bound.pattern)),\"set\":\(proofAstNormalForm(bound.set))}"
  }
  func fmtBounds(_ bounds: [Bound]) -> String {
    "[\(bounds.map(fmtBound).joined(separator: ","))]"
  }
  func fmtExprs(_ list: [Expression]) -> String {
    "[\(list.map(proofAstNormalForm).joined(separator: ","))]"
  }
  func fmtDef(_ definition: Definition) -> String {
    let params = definition.params.map {
      "{\"name\":\(proofJsonString($0.name)),\"arity\":\($0.arity)}"
    }.joined(separator: ",")
    if definition.kind == .function {
      return
        "{\"kind\":\"Function\",\"name\":\(proofJsonString(definition.name)),\"bounds\":\(fmtBounds(definition.bounds)),\"body\":\(proofAstNormalForm(definition.body)),\"isLocal\":\(definition.isLocal),\"isRecursive\":\(definition.isRecursive)}"
    }
    return
      "{\"kind\":\"Operator\",\"name\":\(proofJsonString(definition.name)),\"params\":[\(params)],\"body\":\(proofAstNormalForm(definition.body)),\"isLocal\":\(definition.isLocal),\"isRecursive\":\(definition.isRecursive)}"
  }
  switch expression.kind {
  case .number:
    return "{\"kind\":\"Number\",\"value\":\(expression.value)}"
  case .decimal:
    return "{\"kind\":\"Decimal\",\"text\":\(fmtStr(expression.text))}"
  case .string:
    return "{\"kind\":\"String\",\"value\":\(fmtStr(expression.stringValue))}"
  case .exceptAt:
    return "{\"kind\":\"ExceptAt\"}"
  case .identifier:
    return "{\"kind\":\"Identifier\",\"name\":\(fmtStr(expression.name))}"
  case .apply:
    return
      "{\"kind\":\"Apply\",\"operator\":\(fmtStr(expression.operatorName)),\"args\":\(fmtExprs(expression.args))}"
  case .operatorReference:
    return "{\"kind\":\"OperatorReference\",\"operator\":\(fmtStr(expression.operatorName))}"
  case .lambda:
    let body = expression.body.map(proofAstNormalForm) ?? "null"
    return
      "{\"kind\":\"Lambda\",\"params\":[\(expression.params.map(proofJsonString).joined(separator: ","))],\"body\":\(body)}"
  case .and, .or:
    let kind = expression.kind == .and ? "And" : "Or"
    return "{\"kind\":\"\(kind)\",\"operands\":\(fmtExprs(expression.operands))}"
  case .prime, .unchanged, .enabled, .always, .eventually, .selection:
    let inner = expression.expression.map(proofAstNormalForm) ?? "null"
    return "{\"kind\":\"\(expression.kind)\",\"expression\":\(inner)}"
  case .ifThenElse:
    let cond = expression.condition.map(proofAstNormalForm) ?? "null"
    let cons = expression.consequent.map(proofAstNormalForm) ?? "null"
    let alt = expression.alternative.map(proofAstNormalForm) ?? "null"
    return "{\"kind\":\"If\",\"condition\":\(cond),\"consequent\":\(cons),\"alternative\":\(alt)}"
  case .caseOf:
    let arms = expression.arms.map {
      "{\"condition\":\(proofAstNormalForm($0.condition)),\"body\":\(proofAstNormalForm($0.body))}"
    }.joined(separator: ",")
    let other = expression.other.map(proofAstNormalForm) ?? "null"
    return "{\"kind\":\"Case\",\"arms\":[\(arms)],\"other\":\(other)}"
  case .letIn:
    let defs = expression.definitions.map(fmtDef).joined(separator: ",")
    let body = expression.body.map(proofAstNormalForm) ?? "null"
    return "{\"kind\":\"Let\",\"definitions\":[\(defs)],\"body\":\(body)}"
  case .forall, .exists:
    let kind = expression.kind == .forall ? "Forall" : "Exists"
    let body = expression.body.map(proofAstNormalForm) ?? "null"
    return "{\"kind\":\"\(kind)\",\"bounds\":\(fmtBounds(expression.bounds)),\"body\":\(body)}"
  case .unboundedQuantifier:
    let names = (expression.names ?? []).map(proofJsonString).joined(separator: ",")
    let body = expression.body.map(proofAstNormalForm) ?? "null"
    let quant = expression.quantifier == .exists ? "Exists" : "Forall"
    return
      "{\"kind\":\"UnboundedQuantifier\",\"quantifier\":\"\(quant)\",\"names\":[\(names)],\"body\":\(body)}"
  case .choose:
    let set = expression.set.map(proofAstNormalForm) ?? "null"
    let body = expression.body.map(proofAstNormalForm) ?? "null"
    return
      "{\"kind\":\"Choose\",\"pattern\":\(fmtPattern(expression.pattern)),\"set\":\(set),\"body\":\(body)}"
  case .setEnumeration, .tuple:
    let kind = expression.kind == .setEnumeration ? "SetEnumeration" : "Tuple"
    return "{\"kind\":\"\(kind)\",\"elements\":\(fmtExprs(expression.elements))}"
  case .setFilter:
    let bound = expression.bound.map(fmtBound) ?? "null"
    let predicate = expression.predicate.map(proofAstNormalForm) ?? "null"
    return "{\"kind\":\"SetFilter\",\"bound\":\(bound),\"predicate\":\(predicate)}"
  case .setMap:
    let inner = expression.expression.map(proofAstNormalForm) ?? "null"
    return
      "{\"kind\":\"SetMap\",\"bounds\":\(fmtBounds(expression.bounds)),\"expression\":\(inner)}"
  case .functionConstruction:
    let body = expression.body.map(proofAstNormalForm) ?? "null"
    return
      "{\"kind\":\"FunctionConstruction\",\"bounds\":\(fmtBounds(expression.bounds)),\"body\":\(body)}"
  case .functionSet:
    let domain = expression.domain.map(proofAstNormalForm) ?? "null"
    let range = expression.range.map(proofAstNormalForm) ?? "null"
    return "{\"kind\":\"FunctionSet\",\"domain\":\(domain),\"range\":\(range)}"
  case .record, .recordSet:
    let kind = expression.kind == .record ? "Record" : "RecordSet"
    let fields = expression.fields.map {
      "{\"name\":\(proofJsonString($0.name)),\"value\":\(proofAstNormalForm($0.value))}"
    }.joined(separator: ",")
    return "{\"kind\":\"\(kind)\",\"fields\":[\(fields)]}"
  case .except:
    let fn = expression.function.map(proofAstNormalForm) ?? "null"
    let updates = expression.updates.map { update in
      let steps = update.path.map { step in
        step.kind == .field
          ? "{\"kind\":\"Field\",\"name\":\(fmtStr(step.name))}"
          : "{\"kind\":\"Index\",\"args\":\(fmtExprs(step.args))}"
      }.joined(separator: ",")
      return "{\"path\":[\(steps)],\"value\":\(proofAstNormalForm(update.value))}"
    }.joined(separator: ",")
    return "{\"kind\":\"Except\",\"function\":\(fn),\"updates\":[\(updates)]}"
  case .enabledVariable:
    let sub = expression.substitution.map(proofAstNormalForm) ?? "null"
    return "{\"kind\":\"EnabledVariable\",\"substitution\":\(sub)}"
  case .functionApplication:
    let fn = expression.function.map(proofAstNormalForm) ?? "null"
    return
      "{\"kind\":\"FunctionApplication\",\"function\":\(fn),\"args\":\(fmtExprs(expression.args))}"
  case .bracket:
    return "{\"kind\":\"Bracket\",\"args\":\(fmtExprs(expression.args))}"
  case .fieldAccess:
    let rec = expression.record.map(proofAstNormalForm) ?? "null"
    return "{\"kind\":\"FieldAccess\",\"record\":\(rec),\"field\":\(fmtStr(expression.field))}"
  case .product:
    return "{\"kind\":\"Product\",\"factors\":\(fmtExprs(expression.factors))}"
  case .boxAction, .angleAction:
    let kind = expression.kind == .boxAction ? "BoxAction" : "AngleAction"
    let action = expression.action.map(proofAstNormalForm) ?? "null"
    let sub = expression.`subscript`.map(proofAstNormalForm) ?? "null"
    return "{\"kind\":\"\(kind)\",\"action\":\(action),\"subscript\":\(sub)}"
  case .weakFairness, .strongFairness:
    let kind = expression.kind == .weakFairness ? "WeakFairness" : "StrongFairness"
    let sub = expression.`subscript`.map(proofAstNormalForm) ?? "null"
    let action = expression.action.map(proofAstNormalForm) ?? "null"
    return "{\"kind\":\"\(kind)\",\"subscript\":\(sub),\"action\":\(action)}"
  case .label:
    let body = expression.body.map(proofAstNormalForm) ?? "null"
    return
      "{\"kind\":\"Label\",\"name\":\(fmtStr(expression.name)),\"params\":[\(expression.params.map(proofJsonString).joined(separator: ","))],\"body\":\(body)}"
  case .subexpression:
    let selectors = expression.selectors.map { sel in
      "{\"kind\":\"\(sel.kind)\",\"name\":\(fmtStr(sel.name)),\"args\":\(fmtExprs(sel.args))}"
    }.joined(separator: ",")
    return "{\"kind\":\"Subexpression\",\"selectors\":[\(selectors)]}"
  }
}

func proofArmPrintOperator(_ definition: Definition) -> String? {
  do {
    let text = try printDefinition(definition)
    let module = try parse("---- MODULE JsOperator ----\n\(text)\n====\n", .tlc)
    guard let unit = module.units.first,
      unit.kind == .definition,
      let parsed = unit.definition,
      parsed.kind == .operatorDef,
      proofAstNormalForm(parsed.body) == proofAstNormalForm(definition.body)
    else { return nil }
    return text
  } catch {
    return nil
  }
}

private func createTruth(_ isTrue: Bool) -> Expression {
  let expr = Expression(kind: .identifier, location: zeroLocation())
  expr.name = isTrue ? "TRUE" : "FALSE"
  return expr
}

private func getTruth(_ expression: Expression) -> Bool? {
  guard expression.kind == .identifier else { return nil }
  if expression.name == "TRUE" { return true }
  if expression.name == "FALSE" { return false }
  return nil
}

private func compareStrings(_ expression: Expression) -> Bool? {
  guard expression.args.count >= 2 else { return nil }
  let left = expression.args[0]
  let right = expression.args[1]
  guard left.kind == .string, let leftValue = left.stringValue else { return nil }
  if expression.operatorName == "=", right.kind == .string, let rightValue = right.stringValue {
    return leftValue == rightValue
  }
  if expression.operatorName == "\\in",
    right.kind == .setEnumeration,
    right.elements.allSatisfy({ $0.kind == .string })
  {
    return right.elements.contains { $0.kind == .string && $0.stringValue == leftValue }
  }
  return nil
}

private func simplifyArm(_ expression: Expression) -> Expression {
  switch expression.kind {
  case .apply:
    if let truth = compareStrings(expression) { return createTruth(truth) }
    guard let first = expression.args.first, let condition = getTruth(first) else {
      return expression
    }
    if expression.operatorName == "~" { return createTruth(!condition) }
    if expression.operatorName != "=>" { return expression }
    return condition && expression.args.count > 1 ? expression.args[1] : createTruth(true)
  case .ifThenElse:
    guard let conditionExpr = expression.condition, let condition = getTruth(conditionExpr) else {
      return expression
    }
    return (condition ? expression.consequent : expression.alternative) ?? expression
  case .caseOf:
    let arms = expression.arms.filter { getTruth($0.condition) != false }
    guard let first = arms.first else { return expression.other ?? expression }
    if getTruth(first.condition) == true { return first.body }
    let copy = expression.copy()
    copy.arms = arms
    return copy
  case .and, .or:
    let isAnd = expression.kind == .and
    if expression.operands.contains(where: { getTruth($0) == !isAnd }) {
      return createTruth(!isAnd)
    }
    let operands = expression.operands.filter { getTruth($0) != isAnd }
    if operands.isEmpty { return createTruth(isAnd) }
    if operands.count == 1 { return operands[0] }
    let copy = expression.copy()
    copy.operands = operands
    return copy
  default:
    return expression
  }
}

func proofArmCreate(
  _ definition: Definition,
  _ unfolding: ProofArmUnfolding,
  _ args: [Value],
  _ suffix: String
) -> ProofArm? {
  let body = definition.body
  guard body.kind == .caseOf, body.arms.count > armLimit else { return nil }
  let literals = OrderedMap<String, Expression>()
  for (index, param) in definition.params.enumerated() where index < args.count {
    if case .string(let tlaString) = args[index] {
      let expr = Expression(kind: .string, location: zeroLocation())
      expr.stringValue = tlaString.text
      literals.set(param.name, expr)
    }
  }
  if literals.size == 0 { return nil }
  let params = definition.params.filter { !literals.has($0.name) }
  let names = params.map(\.name).joined(separator: ", ")
  func writeArm(_ name: String, _ expression: Expression) -> String? {
    guard let applied = try? proofExprApplyOperators(expression, literals) else { return nil }
    let specialized = proofExprMapExpression(applied, simplifyArm)
    let copy = proofExprCopyDefinition(definition, body: specialized, name: name)
    copy.params = params
    copy.isRecursive = false
    return proofArmPrintOperator(copy)
  }
  let operands = definition.params.map { param -> String in
    if let literal = literals.get(param.name), let text = literal.stringValue {
      return proofJsonString(text)
    }
    return param.name
  }.joined(separator: ", ")
  let name = "JsArm\(suffix)"
  let premiseName = "JsArmPremise\(suffix)"
  guard let text = writeArm(name, body) else { return nil }
  let premise = unfolding.condition.flatMap { writeArm(premiseName, $0) }
  let lemma = "JsArmed\(suffix)"
  let enter = "JsArmEntered\(suffix)"
  var kept: [Int] = []
  for (index, param) in definition.params.enumerated() where !literals.has(param.name) {
    kept.append(index)
  }
  var proofs = [
    "LEMMA \(lemma) == \\A \(names) : \(unfolding.body)(\(operands)) = \(name)(\(names))\n  BY JsSMT DEF \(unfolding.body), \(name)"
  ]
  if premise != nil, let unfoldingPremise = unfolding.premise {
    proofs.append(
      "LEMMA \(enter) == \\A \(names) : \(premiseName)(\(names)) => \(unfoldingPremise)(\(operands))\n  BY JsSMT DEF \(unfoldingPremise), \(premiseName)"
    )
  }
  return ProofArm(
    kept: kept,
    body: name,
    lemma: lemma,
    premise: premise == nil ? nil : premiseName,
    enter: premise == nil ? nil : enter,
    definitions: premise.map { [text, $0] } ?? [text],
    proofs: proofs)
}
