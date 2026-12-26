import Foundation

private struct SyntaxDefEntryParts {
  var hasChildlessFirstChild: Bool?
  var last: SanyLocation
  var lastKind: String?
}

private let syntaxDefEntryKinds: [SyntaxExpressionKind: String] = [
  .identifier: "N_GeneralId", .subexpression: "N_GeneralId", .number: "N_Number",
  .decimal: "N_Real", .setEnumeration: "N_SetEnumerate", .setFilter: "N_SubsetOf",
  .setMap: "N_SetOfAll", .tuple: "N_Tuple", .product: "N_Times",
  .functionApplication: "N_FcnAppl", .functionConstruction: "N_FcnConst",
  .functionSet: "N_SetOfFcns", .record: "N_RcdConstructor", .recordSet: "N_SetOfRcds",
  .fieldAccess: "N_RecordComponent", .except: "N_Except", .prime: "N_PostfixExpr",
  .always: "N_PrefixExpr", .eventually: "N_PrefixExpr", .enabled: "N_PrefixExpr",
  .unchanged: "N_PrefixExpr", .forall: "N_BoundedQuant", .exists: "N_BoundedQuant",
  .unboundedQuantifier: "N_UnboundedQuant", .choose: "N_UnBoundedOrBoundedChoose",
  .ifThenElse: "N_IfThenElse", .caseOf: "N_Case", .letIn: "N_LetIn",
  .boxAction: "N_ActionExpr", .angleAction: "N_ActionExpr", .weakFairness: "N_FairnessExpr",
  .strongFairness: "N_FairnessExpr",
]

private let syntaxNestedFirstChildKinds: Set<String> = [
  "N_GeneralId", "N_OpApplication", "N_PrefixExpr", "N_InfixExpr", "N_PostfixExpr",
  "N_FcnAppl", "N_RecordComponent",
]

private func syntaxGetExpressionSpan(_ file: SourceFile, _ expression: SyntaxExpression)
  -> TokenSpan
{
  if let range = expression.location.range {
    return getRangeSpan(file, SourceRange(
      module: range.module,
      start: SourcePosition(line: range.start.line, column: range.start.column),
      end: SourcePosition(line: range.end.line, column: range.end.column)))
  }
  let start = getTokenIndex(
    file, SourcePosition(line: expression.location.line, column: expression.location.column))
  return TokenSpan(start: start, end: getMatchingIndex(file, start))
}

private func syntaxIsParenthesized(_ file: SourceFile, _ span: TokenSpan) -> Bool {
  isToken(file, span.start, "(") && getMatchingIndex(file, span.start) == span.end
}

private func syntaxGetOperandSpan(_ file: SourceFile, _ expression: SyntaxExpression) -> TokenSpan {
  getParenthesizedSpan(file, syntaxGetExpressionSpan(file, expression))
}

private func syntaxGetApplicationKind(
  _ file: SourceFile, _ expression: SyntaxExpression, _ span: TokenSpan
) -> String {
  if syntaxGetOperandSpan(file, expression.args[0]).start == span.start {
    return expression.args.count == 2 ? "N_InfixExpr" : "N_PostfixExpr"
  }
  return file.tokens[span.start].kind == .identifier ? "N_OpApplication" : "N_PrefixExpr"
}

private func syntaxGetSyntaxKind(
  _ file: SourceFile, _ expression: SyntaxExpression, _ span: TokenSpan
) -> String? {
  if syntaxIsParenthesized(file, span) { return "N_ParenExpr" }
  if expression.kind == .string { return getTokenSource(file, span.start) }
  if expression.kind == .apply { return syntaxGetApplicationKind(file, expression, span) }
  if expression.kind == .and || expression.kind == .or {
    if expression.isBulleted != true { return "N_InfixExpr" }
    return expression.kind == .and ? "N_ConjList" : "N_DisjList"
  }
  return syntaxDefEntryKinds[expression.kind]
}

private func syntaxHasChildlessFirstChild(
  _ file: SourceFile, _ expression: SyntaxExpression, _ span: TokenSpan
) -> Bool? {
  if expression.kind == .string && !syntaxIsParenthesized(file, span) { return false }
  if expression.kind == .identifier && !(expression.name ?? "").contains("!") { return true }
  guard let kind = syntaxGetSyntaxKind(file, expression, span) else { return nil }
  return syntaxNestedFirstChildKinds.contains(kind) ? nil : true
}

private func syntaxGetDefEntryParts(
  _ file: SourceFile, _ expression: SyntaxExpression, _ span: TokenSpan
) -> SyntaxDefEntryParts? {
  func getLocation(_ start: Int, _ end: Int? = nil) -> SanyLocation {
    getSpanLocation(file, TokenSpan(start: start, end: end ?? start))
  }
  func getPart(_ operand: SyntaxExpression, _ partSpan: TokenSpan? = nil) -> SyntaxDefEntryParts {
    let operandSpan = partSpan ?? syntaxGetOperandSpan(file, operand)
    return SyntaxDefEntryParts(
      hasChildlessFirstChild: nil, last: getSpanLocation(file, operandSpan),
      lastKind: syntaxGetSyntaxKind(file, operand, operandSpan))
  }
  func getSecondHeir(_ end: Int, _ lastKind: String) -> SyntaxDefEntryParts {
    SyntaxDefEntryParts(
      hasChildlessFirstChild: false, last: getLocation(span.start + 1, end), lastKind: lastKind)
  }
  func getOperator(_ left: SyntaxExpression, _ lastKind: String) -> SyntaxDefEntryParts {
    let leftSpan = syntaxGetOperandSpan(file, left)
    return SyntaxDefEntryParts(
      hasChildlessFirstChild: syntaxHasChildlessFirstChild(file, left, leftSpan),
      last: getLocation(leftSpan.end + 1), lastKind: lastKind)
  }
  if syntaxIsParenthesized(file, span) {
    let inner = TokenSpan(start: span.start + 1, end: span.end - 1)
    var part = getPart(expression, inner)
    part.hasChildlessFirstChild = false
    return part
  }
  switch expression.kind {
  case .ifThenElse, .boxAction, .angleAction:
    let operand = expression.kind == .ifThenElse ? expression.condition! : expression.action!
    var part = getPart(operand)
    part.hasChildlessFirstChild = false
    return part
  case .tuple, .setEnumeration:
    if let first = expression.elements.first {
      var part = getPart(first)
      part.hasChildlessFirstChild = false
      return part
    }
    return SyntaxDefEntryParts(
      hasChildlessFirstChild: false, last: getLocation(span.end),
      lastKind: file.tokens[span.end].text)
  case .except:
    var part = getPart(expression.function!)
    part.hasChildlessFirstChild = false
    return part
  case .functionSet:
    var part = getPart(expression.domain!)
    part.hasChildlessFirstChild = false
    return part
  case .setMap:
    var part = getPart(expression.expression!)
    part.hasChildlessFirstChild = false
    return part
  case .weakFairness, .strongFairness:
    var part = getPart(expression.`subscript`!)
    part.hasChildlessFirstChild = false
    return part
  case .caseOf:
    guard let arm = expression.arms.first else { return nil }
    return getSecondHeir(syntaxGetOperandSpan(file, arm.body).end, "N_CaseArm")
  case .record, .recordSet:
    guard let field = expression.fields.first else { return nil }
    return getSecondHeir(
      syntaxGetOperandSpan(file, field.value).end,
      expression.kind == .record ? "N_FieldVal" : "N_FieldSet")
  case .functionConstruction, .forall, .exists:
    guard let bound = expression.bounds.first else { return nil }
    return getSecondHeir(syntaxGetOperandSpan(file, bound.set).end, "N_QuantBound")
  case .choose, .setFilter:
    let pattern = expression.kind == .choose ? expression.pattern : expression.bound?.pattern
    return pattern?.kind == .tuple
      ? getSecondHeir(getMatchingIndex(file, span.start + 1), "N_IdentifierTuple") : nil
  case .decimal:
    return SyntaxDefEntryParts(
      hasChildlessFirstChild: false, last: getLocation(span.start + 1), lastKind: ".")
  case .letIn:
    return getSecondHeir(syntaxGetOperandSpan(file, expression.body!).start - 2, "N_LetDefinitions")
  case .product:
    return getOperator(expression.factors[0], "N_GenInfixOp")
  case .and, .or:
    if expression.operands.count == 1 { return nil }
    if expression.isBulleted != true && expression.operands.count > 2 {
      return SyntaxDefEntryParts(
        hasChildlessFirstChild: nil,
        last: getLocation(
          syntaxGetOperandSpan(file, expression.operands.last!).start - 1),
        lastKind: "N_GenInfixOp")
    }
    if expression.isBulleted != true {
      return getOperator(expression.operands[0], "N_GenInfixOp")
    }
    let item = syntaxGetOperandSpan(file, expression.operands[1])
    return SyntaxDefEntryParts(
      hasChildlessFirstChild: true, last: getLocation(item.start - 1, item.end),
      lastKind: expression.kind == .and ? "N_ConjItem" : "N_DisjItem")
  case .always, .eventually, .enabled, .unchanged:
    var part = getPart(expression.expression!, TokenSpan(start: span.start + 1, end: span.end))
    part.hasChildlessFirstChild = true
    return part
  case .prime:
    return SyntaxDefEntryParts(
      hasChildlessFirstChild: syntaxHasChildlessFirstChild(
        file, expression.expression!, syntaxGetOperandSpan(file, expression.expression!)),
      last: getLocation(span.end), lastKind: "N_GenPostfixOp")
  case .functionApplication, .fieldAccess:
    let operand = expression.kind == .functionApplication ? expression.function! : expression.record!
    let operandSpan = syntaxGetOperandSpan(file, operand)
    let next = operandSpan.end + 1
    return SyntaxDefEntryParts(
      hasChildlessFirstChild: syntaxHasChildlessFirstChild(file, operand, operandSpan),
      last: getLocation(next), lastKind: file.tokens[next].text)
  case .apply:
    let kind = syntaxGetApplicationKind(file, expression, span)
    if kind == "N_OpApplication" {
      return (expression.operatorName ?? "").contains("!")
        ? nil
        : SyntaxDefEntryParts(
            hasChildlessFirstChild: true, last: getLocation(span.start + 1, span.end),
            lastKind: "N_OpArgs")
    }
    if kind == "N_PrefixExpr" {
      var part = getPart(expression.args[0], TokenSpan(start: span.start + 1, end: span.end))
      part.hasChildlessFirstChild = true
      return part
    }
    return getOperator(
      expression.args[0], kind == "N_InfixExpr" ? "N_GenInfixOp" : "N_GenPostfixOp")
  default:
    return nil
  }
}

func getDefEntryErrors(_ file: SourceFile, _ expression: SyntaxExpression)
  -> [SyntaxDefEntryError]
{
  let span = syntaxGetOperandSpan(file, expression)
  let location = getSpanLocation(file, span)
  let parts = syntaxGetDefEntryParts(file, expression, span)
  let isOneHeir =
    expression.kind == .number || expression.kind == .string
    || ((expression.kind == .and || expression.kind == .or) && expression.operands.count == 1)
  if parts == nil && isOneHeir {
    return [SyntaxDefEntryError(
      location: location, message: "DEF clause entry should describe a defined operator.")]
  }
  if let parts, parts.hasChildlessFirstChild == nil {
    return [SyntaxDefEntryError(
      location: location, message: "DEF clause entry should describe a defined operator.")]
  }
  guard let parts, let lastKind = parts.lastKind else { return [] }
  var errors: [SyntaxDefEntryError] = []
  if parts.hasChildlessFirstChild == true {
    errors.append(SyntaxDefEntryError(location: location, message: "Was expecting a GeneralId."))
  }
  if lastKind == "N_OpArgs" {
    errors.append(SyntaxDefEntryError(
      location: parts.last, message: "Selector `!(...)' should not have argument(s)."))
  } else {
    errors.append(SyntaxDefEntryError(location: parts.last, message: "Unexpected token found."))
    errors.append(SyntaxDefEntryError(
      location: parts.last, message: "Need name or step number here, not `\(lastKind)'."))
  }
  errors.append(SyntaxDefEntryError(
    location: location, message: "DEF clause entry should describe a defined operator."))
  return errors
}

func getDefEntryErrors(
  _ source: String, _ moduleName: String, _ expression: SyntaxExpression
) -> [SyntaxDefEntryError] {
  guard let file = try? createSourceFile(name: moduleName, source: source) else { return [] }
  return getDefEntryErrors(file, expression)
}
