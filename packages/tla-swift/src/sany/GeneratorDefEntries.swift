import Foundation

private struct DefEntryParts {
  var hasChildlessFirstChild: Bool?
  var last: SanyLocation
  var lastKind: String?
}

private let defEntryNestedFirstChildKinds: Set<String> = [
  "N_GeneralId", "N_OpApplication", "N_PrefixExpr", "N_InfixExpr", "N_PostfixExpr",
  "N_FcnAppl", "N_RecordComponent",
]

private func defEntrySyntaxKind(_ expression: SyntaxExpression) -> String {
  switch expression.kind {
  case .identifier, .subexpression: return "N_GeneralId"
  case .number: return "N_Number"
  case .decimal: return "N_Real"
  case .setEnumeration: return "N_SetEnumerate"
  case .setFilter: return "N_SubsetOf"
  case .setMap: return "N_SetOfAll"
  case .tuple: return "N_Tuple"
  case .product: return "N_Times"
  case .functionApplication: return "N_FcnAppl"
  case .functionConstruction: return "N_FcnConst"
  case .functionSet: return "N_SetOfFcns"
  case .record: return "N_RcdConstructor"
  case .recordSet: return "N_SetOfRcds"
  case .fieldAccess: return "N_RecordComponent"
  case .except: return "N_Except"
  case .prime: return "N_PostfixExpr"
  case .always, .eventually, .enabled, .unchanged: return "N_PrefixExpr"
  case .forall, .exists: return "N_BoundedQuant"
  case .unboundedQuantifier: return "N_UnboundedQuant"
  case .choose: return "N_UnBoundedOrBoundedChoose"
  case .ifThenElse: return "N_IfThenElse"
  case .caseOf: return "N_Case"
  case .letIn: return "N_LetIn"
  case .boxAction, .angleAction: return "N_ActionExpr"
  case .weakFairness, .strongFairness: return "N_FairnessExpr"
  default: return ""
  }
}

private func defEntryRange(_ location: SyntaxSourceLocation) -> SourceRange? {
  guard let range = location.range else { return nil }
  return SourceRange(
    module: range.module,
    start: SourcePosition(line: range.start.line, column: range.start.column),
    end: SourcePosition(line: range.end.line, column: range.end.column))
}

func getOperandSpan(_ file: SourceFile, _ expression: SyntaxExpression) -> TokenSpan {
  getParenthesizedSpan(file, getExpressionSpan(file, defEntryRange(expression.location)))
}

private func isParenthesized(_ file: SourceFile, _ span: TokenSpan) -> Bool {
  isToken(file, span.start, "(") && getMatchingIndex(file, span.start) == span.end
}

private func defEntryApplicationKind(
  _ file: SourceFile, _ expression: SyntaxExpression, _ span: TokenSpan
) -> String {
  let operandSpan = getOperandSpan(file, expression.args[0])
  if operandSpan.start == span.start {
    return expression.args.count == 2 ? "N_InfixExpr" : "N_PostfixExpr"
  }
  return file.tokens[span.start].kind == .identifier ? "N_OpApplication" : "N_PrefixExpr"
}

private func defEntrySyntaxKind(
  _ file: SourceFile, _ expression: SyntaxExpression, _ span: TokenSpan
) -> String? {
  if isParenthesized(file, span) { return "N_ParenExpr" }
  if expression.kind == .string { return getTokenSource(file, span.start) }
  if expression.kind == .apply {
    return defEntryApplicationKind(file, expression, span)
  }
  if expression.kind == .and || expression.kind == .or {
    if expression.isBulleted == true {
      return expression.kind == .and ? "N_ConjList" : "N_DisjList"
    }
    return "N_InfixExpr"
  }
  let kind = defEntrySyntaxKind(expression)
  return kind.isEmpty ? nil : kind
}

private func defEntryHasChildlessFirstChild(
  _ file: SourceFile, _ expression: SyntaxExpression, _ span: TokenSpan
) -> Bool? {
  if expression.kind == .string && !isParenthesized(file, span) { return false }
  if expression.kind == .identifier && !(expression.name ?? "").contains("!") { return true }
  guard let kind = defEntrySyntaxKind(file, expression, span) else { return nil }
  return defEntryNestedFirstChildKinds.contains(kind) ? nil : true
}

private func defEntryParts(
  _ file: SourceFile, _ expression: SyntaxExpression, _ span: TokenSpan
) -> DefEntryParts? {
  func location(_ start: Int, _ end: Int? = nil) -> SanyLocation {
    getSpanLocation(file, TokenSpan(start: start, end: end ?? start))
  }
  func part(_ operand: SyntaxExpression, _ partSpan: TokenSpan? = nil) -> DefEntryParts {
    let operandSpan = partSpan ?? getOperandSpan(file, operand)
    return DefEntryParts(
      hasChildlessFirstChild: nil, last: getSpanLocation(file, operandSpan),
      lastKind: defEntrySyntaxKind(file, operand, operandSpan))
  }
  func secondHeir(_ end: Int, _ kind: String) -> DefEntryParts {
    DefEntryParts(
      hasChildlessFirstChild: false, last: location(span.start + 1, end), lastKind: kind)
  }
  func operatorPart(_ left: SyntaxExpression, _ kind: String) -> DefEntryParts {
    let leftSpan = getOperandSpan(file, left)
    return DefEntryParts(
      hasChildlessFirstChild: defEntryHasChildlessFirstChild(file, left, leftSpan),
      last: location(leftSpan.end + 1), lastKind: kind)
  }
  if isParenthesized(file, span) {
    let inner = TokenSpan(start: span.start + 1, end: span.end - 1)
    var value = part(expression, inner)
    value.hasChildlessFirstChild = false
    return value
  }
  switch expression.kind {
  case .ifThenElse:
    var value = part(expression.condition!)
    value.hasChildlessFirstChild = false
    return value
  case .boxAction, .angleAction:
    var value = part(expression.action!)
    value.hasChildlessFirstChild = false
    return value
  case .tuple, .setEnumeration:
    if let first = expression.elements.first {
      var value = part(first)
      value.hasChildlessFirstChild = false
      return value
    }
    return DefEntryParts(
      hasChildlessFirstChild: false, last: location(span.end),
      lastKind: file.tokens[span.end].text)
  case .except:
    var value = part(expression.function!)
    value.hasChildlessFirstChild = false
    return value
  case .functionSet:
    var value = part(expression.domain!)
    value.hasChildlessFirstChild = false
    return value
  case .setMap:
    var value = part(expression.expression!)
    value.hasChildlessFirstChild = false
    return value
  case .weakFairness, .strongFairness:
    var value = part(expression.subscript!)
    value.hasChildlessFirstChild = false
    return value
  case .caseOf:
    return secondHeir(getOperandSpan(file, expression.arms[0].body).end, "N_CaseArm")
  case .record, .recordSet:
    return secondHeir(
      getOperandSpan(file, expression.fields[0].value).end,
      expression.kind == .record ? "N_FieldVal" : "N_FieldSet")
  case .functionConstruction, .forall, .exists:
    return secondHeir(
      getOperandSpan(file, expression.bounds[0].set).end, "N_QuantBound")
  case .choose, .setFilter:
    let pattern = expression.kind == .choose ? expression.pattern : expression.bound?.pattern
    if pattern?.kind == .tuple {
      return secondHeir(getMatchingIndex(file, span.start + 1), "N_IdentifierTuple")
    }
    return nil
  case .decimal:
    return DefEntryParts(
      hasChildlessFirstChild: false, last: location(span.start + 1), lastKind: ".")
  case .letIn:
    return secondHeir(getOperandSpan(file, expression.body!).start - 2, "N_LetDefinitions")
  case .product:
    return operatorPart(expression.factors[0], "N_GenInfixOp")
  case .and, .or:
    if expression.operands.count == 1 { return nil }
    if expression.isBulleted != true && expression.operands.count > 2 {
      let last = expression.operands[expression.operands.count - 1]
      return DefEntryParts(
        hasChildlessFirstChild: nil,
        last: location(getOperandSpan(file, last).start - 1),
        lastKind: "N_GenInfixOp")
    }
    if expression.isBulleted != true {
      return operatorPart(expression.operands[0], "N_GenInfixOp")
    }
    let item = getOperandSpan(file, expression.operands[1])
    return DefEntryParts(
      hasChildlessFirstChild: true,
      last: location(item.start - 1, item.end),
      lastKind: expression.kind == .and ? "N_ConjItem" : "N_DisjItem")
  case .always, .eventually, .enabled, .unchanged:
    var value = part(expression.expression!, TokenSpan(start: span.start + 1, end: span.end))
    value.hasChildlessFirstChild = true
    return value
  case .prime:
    return DefEntryParts(
      hasChildlessFirstChild: defEntryHasChildlessFirstChild(
        file, expression.expression!, getOperandSpan(file, expression.expression!)),
      last: location(span.end), lastKind: "N_GenPostfixOp")
  case .functionApplication, .fieldAccess:
    let operand =
      expression.kind == .functionApplication ? expression.function! : expression.record!
    let operandSpan = getOperandSpan(file, operand)
    let next = operandSpan.end + 1
    return DefEntryParts(
      hasChildlessFirstChild: defEntryHasChildlessFirstChild(file, operand, operandSpan),
      last: location(next), lastKind: file.tokens[next].text)
  case .apply:
    let kind = defEntryApplicationKind(file, expression, span)
    if kind == "N_OpApplication" {
      if (expression.operatorName ?? "").contains("!") { return nil }
      return DefEntryParts(
        hasChildlessFirstChild: true,
        last: location(span.start + 1, span.end),
        lastKind: "N_OpArgs")
    }
    if kind == "N_PrefixExpr" {
      var value = part(expression.args[0], TokenSpan(start: span.start + 1, end: span.end))
      value.hasChildlessFirstChild = true
      return value
    }
    return operatorPart(
      expression.args[0], kind == "N_InfixExpr" ? "N_GenInfixOp" : "N_GenPostfixOp")
  default:
    return nil
  }
}

private func syntaxPoint(_ location: SanyLocation) -> SyntaxSourceLocation {
  SyntaxPoint(line: location.beginLine, column: location.beginColumn)
}

func getDefEntryErrors(_ file: SourceFile, _ expression: SyntaxExpression) -> [SyntaxDefEntryError] {
  let span = getOperandSpan(file, expression)
  let location = getSpanLocation(file, span)
  let parts = defEntryParts(file, expression, span)
  let isOneHeir =
    expression.kind == .number || expression.kind == .string
    || ((expression.kind == .and || expression.kind == .or) && expression.operands.count == 1)
  if parts == nil && isOneHeir {
    return [
      SyntaxDefEntryError(
        location: syntaxPoint(location),
        message: "DEF clause entry should describe a defined operator.")
    ]
  }
  if let parts, parts.hasChildlessFirstChild == nil {
    return [
      SyntaxDefEntryError(
        location: syntaxPoint(location),
        message: "DEF clause entry should describe a defined operator.")
    ]
  }
  guard let parts, let lastKind = parts.lastKind else { return [] }
  var errors: [SyntaxDefEntryError] = []
  if parts.hasChildlessFirstChild == true {
    errors.append(
      SyntaxDefEntryError(location: syntaxPoint(location), message: "Was expecting a GeneralId."))
  }
  if lastKind == "N_OpArgs" {
    errors.append(
      SyntaxDefEntryError(
        location: syntaxPoint(parts.last),
        message: "Selector `!(...)' should not have argument(s)."))
  } else {
    errors.append(
      SyntaxDefEntryError(location: syntaxPoint(parts.last), message: "Unexpected token found."))
    errors.append(
      SyntaxDefEntryError(
        location: syntaxPoint(parts.last),
        message: "Need name or step number here, not `\(lastKind)'."))
  }
  errors.append(
    SyntaxDefEntryError(
      location: syntaxPoint(location),
      message: "DEF clause entry should describe a defined operator."))
  return errors
}
