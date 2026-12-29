/// tla-ts src/pcal/ast.ts
import Foundation

func createPcalParams() -> PcalParams {
  PcalParams(
    labelFlag: false,
    labelRoot: "Lbl_",
    fairnessOption: "",
    checkTermination: false,
    specOption: false,
    myspecOption: false,
    inputVersionNumber: pcalVersionWeight
  )
}

func getPcalVersionNumber(_ text: String) -> Int {
  var result = 0
  var digitsAfterDecimal = 0
  var isAfterDecimal = false
  for char in text.unicodeScalars {
    if char == "." {
      isAfterDecimal = true
      continue
    }
    if char < "0" || char > "9" { return -1 }
    let (multiplied, multipliedOverflow) = result.multipliedReportingOverflow(by: 10)
    if multipliedOverflow { return Int.max }
    let (summed, summedOverflow) = multiplied.addingReportingOverflow(Int(char.value) - 48)
    if summedOverflow { return Int.max }
    result = summed
    if isAfterDecimal { digitsAfterDecimal += 1 }
    if digitsAfterDecimal > 3 { return -1 }
  }
  let (scaled, scaledOverflow) = result.multipliedReportingOverflow(
    by: [1000, 100, 10, 1][digitsAfterDecimal])
  if scaledOverflow { return Int.max }
  return scaled
}

func createPcalBase() -> PcalBase {
  PcalBase(col: 0, line: 0, macroCol: 0, macroLine: -1, lbl: "")
}

func getPcalLocation(_ node: PcalBase) -> String {
  node.macroLine < 0
    ? "line \(node.line), column \(node.col)"
    : "line \(node.line), column \(node.col) of macro called at line \(node.macroLine), column \(node.macroCol)"
}

func toLabeledStmt(_ node: PcalStmt) throws -> PcalLabeledStmt {
  guard let node = node as? PcalLabeledStmt else {
    throw PcalRuntimeError("ClassCastException: \(node.kind)")
  }
  return node
}

func getElement<Item>(_ vector: [Item], _ index: Int) throws -> Item {
  if index < 0 || index >= vector.count {
    throw PcalRuntimeError("ArrayIndexOutOfBoundsException: \(index)")
  }
  return vector[index]
}

private func getAnchor<Item>(_ items: [Item]?, _ index: Int) -> Item? {
  guard let items, items.indices.contains(index) else { return nil }
  return items[index]
}

func createPcalToken(_ string: String, _ column: Int, _ type: Int) -> PcalToken {
  PcalToken(string: string, column: column, type: type)
}

func getPcalTokenWidth(_ token: PcalToken) -> Int {
  token.type == PcalTokenType.string ? token.string.utf16.count + 2 : token.string.utf16.count
}

func createPcalExpr(_ tokens: [[PcalToken]] = []) -> PcalExpr {
  PcalExpr(tokens: tokens, anchorTokens: nil, anchorTokCol: nil)
}

func normalizePcalExpr(_ expression: PcalExpr) {
  while expression.tokens.count > 0 && expression.tokens[0].isEmpty {
    expression.tokens.removeFirst()
  }
  while expression.tokens.count > 0 && expression.tokens[expression.tokens.count - 1].isEmpty {
    expression.tokens.removeLast()
  }
  var minColumn = 999_999
  for line in expression.tokens where !line.isEmpty {
    minColumn = min(minColumn, line[0].column)
  }
  for line in expression.tokens {
    for token in line {
      token.column -= minColumn
    }
  }
  var anchorTokens: [PcalToken?] = []
  var anchorTokCol: [Int] = []
  for (index, line) in expression.tokens.enumerated() {
    anchorTokCol.append(0)
    anchorTokens.append(nil)
    if line.isEmpty { continue }
    let firstColumn = line[0].column
    let anchorLine = expression.tokens[..<index].last(where: {
      !$0.isEmpty && $0[0].column <= firstColumn
    })
    guard let anchorLine else { continue }
    let stop =
      anchorLine.indices.first(where: { $0 > 0 && anchorLine[$0].column > firstColumn }) ?? -1
    let anchor = anchorLine[(stop == -1 ? anchorLine.count : stop) - 1]
    anchorTokens[index] = anchor
    anchorTokCol[index] = anchor.column
  }
  expression.anchorTokens = anchorTokens
  expression.anchorTokCol = anchorTokCol
}

func createNormalizedPcalExpr(_ tokens: [[PcalToken]]) -> PcalExpr {
  let expression = createPcalExpr(tokens)
  normalizePcalExpr(expression)
  return expression
}

private func renormalizePcalExpr(_ expression: PcalExpr) throws {
  guard let anchorTokens = expression.anchorTokens, var anchorTokCol = expression.anchorTokCol
  else {
    throw PcalRuntimeError("NullPointerException: TLAExpr.renormalize")
  }
  for (index, line) in expression.tokens.enumerated() {
    guard index < anchorTokens.count, let anchor = anchorTokens[index] else { continue }
    let shift = anchor.column - anchorTokCol[index]
    anchorTokCol[index] = anchor.column
    if shift < 0 {
      expression.anchorTokCol = anchorTokCol
      throw PcalError("TLAExpr.renormalize() found anchor has moved to left.")
    }
    for token in line {
      token.column += shift
    }
  }
  expression.anchorTokCol = anchorTokCol
}

func clonePcalExpr(_ expression: PcalExpr) -> PcalExpr {
  createNormalizedPcalExpr(
    expression.tokens.map { line in
      line.map { token in
        PcalToken(string: token.string, column: token.column, type: token.type)
      }
    })
}

func prependPcalExpr(_ expression: PcalExpr, _ prefix: PcalExpr, _ spaces: Int) throws {
  let prefixLines = prefix.tokens.count
  expression.tokens.insert(contentsOf: prefix.tokens.prefix(prefixLines - 1), at: 0)
  let prefixLine = prefix.tokens[prefixLines - 1]
  let exprLine = expression.tokens[prefixLines - 1]
  let last = prefixLine[prefixLine.count - 1]
  let shift = last.column + getPcalTokenWidth(last) + spaces
  for token in exprLine {
    token.column += shift
  }
  expression.tokens[prefixLines - 1].insert(contentsOf: prefixLine, at: 0)
  var anchorTokens = prefix.anchorTokens ?? []
  var anchorTokCol = prefix.anchorTokCol ?? []
  var index = prefixLines
  while index < expression.tokens.count {
    let old = index - prefixLines + 1
    anchorTokens.append(getAnchor(expression.anchorTokens, old) ?? nil)
    anchorTokCol.append(getAnchor(expression.anchorTokCol, old) ?? 0)
    index += 1
  }
  expression.anchorTokens = anchorTokens
  expression.anchorTokCol = anchorTokCol
  try renormalizePcalExpr(expression)
}

func isOneTokenPcalExpr(_ expression: PcalExpr) -> Bool {
  expression.tokens.count == 1 && expression.tokens[0].count == 1
}

func getPcalTokenAt(_ expression: PcalExpr, _ coord: PcalCoord) throws -> PcalToken {
  try getElement(getElement(expression.tokens, coord.line), coord.item)
}

func stepPcalCoord(_ expression: PcalExpr, _ coord: PcalCoord, _ steps: Int) throws -> PcalCoord? {
  if expression.tokens.count <= coord.line {
    throw PcalBugError("TLAExpr.StepCoord called with line too big")
  }
  if expression.tokens[coord.line].count <= coord.item {
    throw PcalBugError("TLAExpr.StepCoord called with col too big")
  }
  var result = PcalCoord(line: coord.line, item: coord.item)
  for _ in 0..<max(steps, 0) {
    result.item += 1
    if expression.tokens[result.line].count == result.item {
      result.item = 0
      result.line += 1
      while result.line < expression.tokens.count && expression.tokens[result.line].isEmpty {
        result.line += 1
      }
      if result.line == expression.tokens.count { return nil }
    }
  }
  return result
}

private func findNextInstance(_ expression: PcalExpr, _ id: String, _ start: PcalCoord) throws
  -> PcalCoord?
{
  var next: PcalCoord? = expression.tokens.isEmpty ? nil : start
  while let coord = next {
    let token = try getPcalTokenAt(expression, coord)
    let isString = token.type == PcalTokenType.string
    if !isString && token.string == id { return coord }
    let afterNext =
      !isString && (token.string == "[" || token.string == ",")
      ? try stepPcalCoord(expression, coord, 2)
      : nil
    var fieldEnd: PcalToken? = nil
    if let afterNext {
      fieldEnd = try getPcalTokenAt(expression, afterNext)
    }
    var isFieldName = false
    if let fieldEnd {
      isFieldName =
        fieldEnd.type != PcalTokenType.string
        && [":", "|->", "↦"].contains(fieldEnd.string)
    }
    let steps: Int
    if isString {
      steps = 1
    } else if token.string == "." {
      steps = 2
    } else if isFieldName {
      steps = 3
    } else {
      steps = 1
    }
    next = try stepPcalCoord(expression, coord, steps)
  }
  return nil
}

private func substituteAt(
  _ expression: PcalExpr, _ replacement: PcalExpr, _ coord: PcalCoord, _ isParenthesized: Bool
) throws -> PcalCoord? {
  let token = try getPcalTokenAt(expression, coord)
  if isOneTokenPcalExpr(expression) {
    let cloned = clonePcalExpr(replacement)
    expression.tokens = cloned.tokens
    expression.anchorTokens = cloned.anchorTokens
    expression.anchorTokCol = cloned.anchorTokCol
    return nil
  }
  let tokenLine = expression.tokens[coord.line]
  let spaces =
    coord.item + 1 < tokenLine.count
    ? tokenLine[coord.item + 1].column - (token.column + getPcalTokenWidth(token))
    : 0
  let restOfLine = Array(expression.tokens[coord.line][(coord.item + 1)...])
  expression.tokens[coord.line].removeSubrange((coord.item + 1)...)
  var lineIndex = coord.line
  var indent = (isParenthesized ? 1 : 0) + token.column
  var isInserting = !isParenthesized
  if isOneTokenPcalExpr(replacement) {
    let replacementToken = replacement.tokens[0][0]
    token.string = replacementToken.string
    token.type = replacementToken.type
  } else {
    if isParenthesized {
      token.string = "("
      token.type = PcalTokenType.builtin
    }
    let newExpr = clonePcalExpr(replacement)
    for (index, replacementLine) in newExpr.tokens.enumerated() {
      for nextToken in replacementLine {
        nextToken.column += indent
        if !isInserting {
          expression.tokens[lineIndex].append(nextToken)
          continue
        }
        token.string = nextToken.string
        token.type = nextToken.type
        isInserting = false
      }
      if index + 1 >= newExpr.tokens.count { continue }
      indent = 0
      lineIndex += 1
      let currentLine = lineIndex
      expression.tokens.insert([], at: currentLine)
      let oldAnchors = expression.anchorTokens ?? []
      let oldColumns = expression.anchorTokCol ?? []
      expression.anchorTokens = expression.tokens.indices.map { item -> PcalToken? in
        if item < currentLine {
          return getAnchor(oldAnchors, item) ?? nil
        } else if item == currentLine {
          return getAnchor(newExpr.anchorTokens, index + 1) ?? nil
        } else {
          return getAnchor(oldAnchors, item - 1) ?? nil
        }
      }
      expression.anchorTokCol = expression.tokens.indices.map { item -> Int in
        if item < currentLine {
          return getAnchor(oldColumns, item) ?? 0
        } else if item == currentLine {
          return getAnchor(newExpr.anchorTokCol, index + 1) ?? 0
        } else {
          return getAnchor(oldColumns, item - 1) ?? 0
        }
      }
    }
    if isParenthesized {
      if let last = expression.tokens[lineIndex].last {
        expression.tokens[lineIndex].append(
          createPcalToken(")", last.column + getPcalTokenWidth(last), PcalTokenType.builtin))
      }
    }
  }
  let line = expression.tokens[lineIndex]
  let result = PcalCoord(line: lineIndex, item: line.count - 1)
  if !restOfLine.isEmpty {
    let previous = line[line.count - 1]
    let shift = previous.column + getPcalTokenWidth(previous) + spaces - restOfLine[0].column
    for oldToken in restOfLine {
      oldToken.column += shift
      expression.tokens[lineIndex].append(oldToken)
    }
  }
  try renormalizePcalExpr(expression)
  return try stepPcalCoord(expression, result, 1)
}

func substitutePcalExpr(
  _ innerExpression: PcalExpr, _ exprs: [PcalExpr], _ names: [String],
  _ isParenthesized: Bool = true
) throws {
  var next: [PcalCoord?] = try names.map { name in
    try findNextInstance(innerExpression, name, PcalCoord(line: 0, item: 0))
  }
  while true {
    var nearestIndex: Int? = nil
    var nearestPosition: PcalCoord? = nil
    for index in next.indices {
      guard let position = next[index] else { continue }
      if let best = nearestPosition {
        if position.line < best.line
          || (position.line == best.line && position.item < best.item)
        {
          nearestIndex = index
          nearestPosition = position
        }
      } else {
        nearestIndex = index
        nearestPosition = position
      }
    }
    guard let nearestIndex, let nearestPosition else { return }
    let afterNext = try stepPcalCoord(innerExpression, nearestPosition, 1)
    let newPosition = try substituteAt(
      innerExpression, exprs[nearestIndex], nearestPosition, isParenthesized)
    if let newPosition {
      next[nearestIndex] = try findNextInstance(innerExpression, names[nearestIndex], newPosition)
    } else {
      next[nearestIndex] = nil
    }
    for index in next.indices {
      if index == nearestIndex || next[index] == nil || newPosition == nil { continue }
      // HACK: TLAExpr.substituteForAll throws an NPE when the substituted token ends the expression.
      guard let newPosition, let afterNext else {
        throw PcalRuntimeError("NullPointerException: TLAExpr.substituteForAll")
      }
      if next[index]?.line == nearestPosition.line {
        next[index]?.item += newPosition.item - afterNext.item
      }
      next[index]?.line += newPosition.line - afterNext.line
    }
  }
}

func getSubstitutedPcalExpr(_ expression: PcalExpr, _ args: [PcalExpr], _ params: [String]) throws
  -> PcalExpr
{
  let result = clonePcalExpr(expression)
  try substitutePcalExpr(result, args, params)
  return result
}

func substitutePcalExprs(_ exprs: [PcalExpr], _ args: [PcalExpr], _ params: [String]) throws
  -> [PcalExpr]
{
  try exprs.map { expression in
    try getSubstitutedPcalExpr(expression, args, params)
  }
}

private func formatPcalExpr(_ expression: PcalExpr, _ version: TlcVersion? = nil) -> String {
  let getColumn = { (token: PcalToken) -> String in
    version == .v174 ? "" : "(col\(token.column)) "
  }
  let tokens = expression.tokens.map { line in
    line.map { token -> String in
      if token.type == PcalTokenType.string {
        return "\"\\\"\", \"" + token.string + "\", \"\\\"\""
      }
      if token.string == "\\/" { return "\"" + getColumn(token) + "\\\\/\"" }
      if token.string.hasPrefix("\\") { return "\"\\" + token.string + "\"" }
      if token.string == "/\\" { return "\"" + getColumn(token) + "/\\\\\"" }
      return "\"" + token.string + "\""
    }
  }
  let firstTokenLine = tokens.firstIndex(where: { !$0.isEmpty }) ?? -1
  let text =
    tokens
    .enumerated()
    .map { index, line in
      let isAfterToken = firstTokenLine != -1 && index > firstTokenLine
      return line.enumerated().map { item, token in
        (isAfterToken || item > 0 ? ", " : "") + token
      }.joined()
    }
    .joined(separator: "\n")
  return "<< \(text) >>"
}

private final class PcalNodeFormatter {
  let version: TlcVersion?
  let isOldVersion: Bool
  var columns = [0]
  var depth = 0

  init(version: TlcVersion?, isOldVersion: Bool) {
    self.version = version
    self.isOldVersion = isOldVersion
  }

  func formatExpr(_ expression: PcalExpr) -> String {
    formatPcalExpr(expression, version)
  }

  func indent(_ text: String) -> String {
    let value = columns[depth] + text.utf16.count
    if depth + 1 < columns.count {
      columns[depth + 1] = value
    } else {
      columns.append(value)
    }
    depth += 1
    return text
  }

  func endIndent() -> String {
    depth -= 1
    return ""
  }

  func getNewLine() -> String {
    "\n" + String(repeating: " ", count: columns[depth])
  }

  func formatSeq(_ vector: [PcalNode]) -> String {
    var text = ""
    text += indent("<<")
    for (index, element) in vector.enumerated() {
      if index > 0 {
        text += ", "
        text += getNewLine()
      }
      text += format(element)
    }
    text += ">>"
    text += endIndent()
    return text
  }

  func formatExprSeq(_ vector: [PcalExpr]) -> String {
    var text = ""
    text += indent("<<")
    for (index, element) in vector.enumerated() {
      if index > 0 {
        text += ", "
        text += getNewLine()
      }
      text += formatExpr(element)
    }
    text += ">>"
    text += endIndent()
    return text
  }

  func formatQuotedSeq(_ vector: [String]) -> String {
    var text = ""
    text += indent("<<")
    text += vector.map { element in "\"\(element)\"" }.joined(separator: ", ")
    text += ">>"
    text += endIndent()
    return text
  }

  func formatSeqOfSeqs(_ vectors: [[PcalStmt]]) -> String {
    var text = ""
    text += indent("<< ")
    for (index, vector) in vectors.enumerated() {
      if index > 0 {
        text += ", "
        text += getNewLine()
      }
      text += formatSeq(vector)
    }
    text += " >>"
    text += endIndent()
    return text
  }

  func formatEqOrIn(_ isEq: Bool) -> String {
    isEq ? "\"=\"" : "\"\\\\in\""
  }

  func format(_ innerNode: PcalNode) -> String {
    switch innerNode {
    case let node as PcalUniprocess:
      return formatUniprocess(node)
    case let node as PcalMultiprocess:
      return formatMultiprocess(node)
    case let node as PcalProcedure:
      return formatProcedure(node)
    case let node as PcalProcess:
      return formatProcess(node)
    case let node as PcalVarDecl:
      return formatVarDecl(node)
    case let node as PcalPVarDecl:
      return formatPVarDecl(node)
    case let node as PcalLabeledStmt:
      return formatLabeledStmt(node)
    case let node as PcalWhile:
      return formatWhile(node)
    case let node as PcalAssign:
      return formatAssign(node)
    case let node as PcalSingleAssign:
      return formatSingleAssign(node)
    case let node as PcalLhs:
      return formatLhs(node)
    case let node as PcalIf:
      return formatIf(node)
    case let node as PcalEither:
      return formatEither(node)
    case let node as PcalWith:
      return formatWith(node)
    case let node as PcalWhen:
      return formatWhen(node)
    case let node as PcalPrintS:
      return formatPrintS(node)
    case let node as PcalAssert:
      return formatAssert(node)
    case let node as PcalSkip:
      return formatSkip(node)
    case let node as PcalLabelIf:
      return formatLabelIf(node)
    case let node as PcalLabelEither:
      return formatLabelEither(node)
    case let node as PcalClause:
      return formatClause(node)
    case let node as PcalCall:
      return formatCall(node)
    case let node as PcalReturn:
      return formatReturn(node)
    case let node as PcalCallReturn:
      return formatCallReturn(node)
    case let node as PcalCallGoto:
      return formatCallGoto(node)
    case let node as PcalGoto:
      return formatGoto(node)
    case let node as PcalMacro:
      return formatMacro(node)
    case let node as PcalMacroCall:
      return formatMacroCall(node)
    default:
      return ""
    }
  }

  func formatUniprocess(_ innerNode: PcalUniprocess) -> String {
    var text = ""
    text += indent("")
    text += "[type     |-> \"uniprocess\", "
    text += getNewLine()
    text += " name  |-> \"\(innerNode.name)\", "
    text += getNewLine()
    text += indent(" decls  |-> ")
    text += formatSeq(innerNode.decls)
    text += ","
    text += endIndent()
    text += getNewLine()
    text += indent(" defs   |-> ")
    text += formatExpr(innerNode.defs)
    text += ","
    text += endIndent()
    text += getNewLine()
    text += indent(" prcds  |-> ")
    text += formatSeq(innerNode.prcds)
    text += ","
    text += endIndent()
    text += getNewLine()
    text += indent(" body  |-> ")
    text += formatSeq(innerNode.body)
    text += "]"
    text += endIndent()
    text += endIndent()
    return text
  }

  func formatMultiprocess(_ innerNode: PcalMultiprocess) -> String {
    var text = ""
    text += indent("")
    text += "[type    |-> \"multiprocess\", "
    text += getNewLine()
    text += " name  |-> \"\(innerNode.name)\", "
    text += getNewLine()
    text += indent(" decls |-> ")
    text += formatSeq(innerNode.decls)
    text += ","
    text += endIndent()
    text += getNewLine()
    text += indent(" defs  |-> ")
    text += formatExpr(innerNode.defs)
    text += ","
    text += endIndent()
    text += getNewLine()
    text += indent(" prcds |-> ")
    text += formatSeq(innerNode.prcds)
    text += ","
    text += endIndent()
    text += getNewLine()
    text += indent(" procs |-> ")
    text += formatSeq(innerNode.procs)
    text += "]"
    text += endIndent()
    text += endIndent()
    return text
  }

  func formatProcedure(_ innerNode: PcalProcedure) -> String {
    var text = ""
    if isOldVersion {
      text += indent("")
      text += "[name   |-> \"\(innerNode.name)\", "
      text += getNewLine()
      text += indent(" params |-> ")
      text += formatSeq(innerNode.params)
      text += ","
      text += endIndent()
      text += getNewLine()
      text += indent(" decls  |-> ")
      text += formatSeq(innerNode.decls)
      text += ","
      text += endIndent()
      text += getNewLine()
      text += indent(" body   |-> ")
      text += formatSeq(innerNode.body)
      text += "]"
      text += endIndent()
      text += endIndent()
    } else {
      text += indent("")
      text += "[name   |-> \"\(innerNode.name)\", "
      text += getNewLine()
      text += "minusLabels |-> "
      text += formatQuotedSeq(innerNode.minusLabels)
      text += ", plusLabels |->"
      text += formatQuotedSeq(innerNode.plusLabels)
      text += ", proceduresCalled |->"
      text += formatQuotedSeq(innerNode.proceduresCalled)
      text += ","
      text += getNewLine()
      text += indent(" params |-> ")
      text += formatSeq(innerNode.params)
      text += ","
      text += endIndent()
      text += getNewLine()
      text += indent(" decls  |-> ")
      text += formatSeq(innerNode.decls)
      text += ","
      text += endIndent()
      text += getNewLine()
      text += indent(" body   |-> ")
      text += formatSeq(innerNode.body)
      text += "]"
      text += endIndent()
      text += endIndent()
    }
    return text
  }

  func formatProcess(_ innerNode: PcalProcess) -> String {
    var text = ""
    if isOldVersion {
      text += indent("")
      text += "[name   |-> \"\(innerNode.name)\", "
      text += getNewLine()
      text += " eqOrIn |-> "
      text += formatEqOrIn(innerNode.isEq)
      text += ","
      text += getNewLine()
      text += " id     |-> "
      text += formatExpr(innerNode.id)
      text += ","
      text += getNewLine()
      text += indent(" decls  |-> ")
      text += formatSeq(innerNode.decls)
      text += ","
      text += endIndent()
      text += getNewLine()
      text += indent(" body   |-> ")
      text += formatSeq(innerNode.body)
      text += "]"
      text += endIndent()
      text += endIndent()
    } else {
      text += indent("")
      text += "[name   |-> \"\(innerNode.name)\","
      text += getNewLine()
      text += " fairness |-> \"\(pcalFairness[innerNode.fairness])\", minusLabels |-> "
      text += formatQuotedSeq(innerNode.minusLabels)
      text += ", plusLabels |->"
      text += formatQuotedSeq(innerNode.plusLabels)
      text += ", proceduresCalled |->"
      text += formatQuotedSeq(innerNode.proceduresCalled)
      text += ","
      text += getNewLine()
      text += " eqOrIn |-> "
      text += formatEqOrIn(innerNode.isEq)
      text += ","
      text += getNewLine()
      text += " id     |-> "
      text += formatExpr(innerNode.id)
      text += ","
      text += getNewLine()
      text += indent(" decls  |-> ")
      text += formatSeq(innerNode.decls)
      text += ","
      text += endIndent()
      text += getNewLine()
      text += indent(" body   |-> ")
      text += formatSeq(innerNode.body)
      text += "]"
      text += endIndent()
      text += endIndent()
    }
    return text
  }

  func formatVarDecl(_ innerNode: PcalVarDecl) -> String {
    var text = ""
    text += indent("")
    text += "[var |-> \"\(innerNode.`var`)\", eqOrIn |-> "
    text += formatEqOrIn(innerNode.isEq)
    text += ", val |-> "
    text += formatExpr(innerNode.val)
    text += "]"
    text += endIndent()
    return text
  }

  func formatPVarDecl(_ innerNode: PcalPVarDecl) -> String {
    var text = ""
    text += indent("")
    text += "[var |-> \"\(innerNode.`var`)\", eqOrIn |-> \"=\", val |-> "
    text += formatExpr(innerNode.val)
    text += "]"
    text += endIndent()
    return text
  }

  func formatLabeledStmt(_ innerNode: PcalLabeledStmt) -> String {
    var text = ""
    text += indent("")
    text += "[label |-> \"\(innerNode.label)\","
    text += getNewLine()
    text += indent(" stmts |-> ")
    text += formatSeq(innerNode.stmts)
    text += "]"
    text += endIndent()
    text += endIndent()
    return text
  }

  func formatWhile(_ innerNode: PcalWhile) -> String {
    var text = ""
    text += indent("")
    text += "[type    |-> \"while\", "
    text += getNewLine()
    text += " test    |-> "
    text += formatExpr(innerNode.test)
    text += ","
    text += getNewLine()
    text += indent(" labDo   |-> ")
    text += formatSeq(innerNode.labDo)
    text += ","
    text += endIndent()
    text += getNewLine()
    text += indent(" unlabDo |-> ")
    text += formatSeq(innerNode.unlabDo)
    text += "]"
    text += endIndent()
    text += endIndent()
    return text
  }

  func formatAssign(_ innerNode: PcalAssign) -> String {
    var text = ""
    text += indent("")
    text += "[type |-> \"assignment\","
    text += getNewLine()
    text += indent(" ass  |-> ")
    text += formatSeq(innerNode.ass)
    text += "]"
    text += endIndent()
    text += endIndent()
    return text
  }

  func formatSingleAssign(_ innerNode: PcalSingleAssign) -> String {
    var text = ""
    text += indent("")
    text += "[lhs |-> "
    text += format(innerNode.lhs)
    text += ","
    text += getNewLine()
    text += " rhs |-> "
    text += formatExpr(innerNode.rhs)
    text += "]"
    text += endIndent()
    return text
  }

  func formatLhs(_ innerNode: PcalLhs) -> String {
    var text = ""
    text += "[var |-> \"\(innerNode.`var`)\", sub |-> "
    text += formatExpr(innerNode.sub)
    text += "]"
    return text
  }

  func formatIf(_ innerNode: PcalIf) -> String {
    var text = ""
    text += indent("")
    text += "[type    |-> \"if\", "
    text += getNewLine()
    text += " test    |-> "
    text += formatExpr(innerNode.test)
    text += ","
    text += getNewLine()
    text += indent(" then |-> ")
    text += formatSeq(innerNode.Then)
    text += ","
    text += endIndent()
    text += getNewLine()
    text += indent(" else |-> ")
    text += formatSeq(innerNode.Else)
    text += "]"
    text += endIndent()
    text += endIndent()
    return text
  }

  func formatEither(_ innerNode: PcalEither) -> String {
    var text = ""
    text += indent("")
    text += "[type |-> \"either\", "
    text += getNewLine()
    text += indent(" ors  |-> ")
    text += formatSeqOfSeqs(innerNode.ors)
    text += "]"
    text += endIndent()
    text += endIndent()
    return text
  }

  func formatWith(_ innerNode: PcalWith) -> String {
    var text = ""
    text += indent("")
    text += "[type   |-> \"with\", "
    text += getNewLine()
    text += " var    |-> \"\(innerNode.`var`)\","
    text += getNewLine()
    text += " eqOrIn |-> "
    text += formatEqOrIn(innerNode.isEq)
    text += ","
    text += getNewLine()
    text += " exp    |-> "
    text += formatExpr(innerNode.exp)
    text += ","
    text += getNewLine()
    text += indent(" do     |-> ")
    text += formatSeq(innerNode.Do)
    text += "]"
    text += endIndent()
    text += endIndent()
    return text
  }

  func formatWhen(_ innerNode: PcalWhen) -> String {
    var text = ""
    text += indent("")
    text += "[type |-> \"when\", "
    text += getNewLine()
    text += " exp |-> "
    text += formatExpr(innerNode.exp)
    text += "]"
    text += endIndent()
    return text
  }

  func formatPrintS(_ innerNode: PcalPrintS) -> String {
    var text = ""
    text += indent("")
    text += "[type |-> \"print\", "
    text += getNewLine()
    text += " exp |-> "
    text += formatExpr(innerNode.exp)
    text += "]"
    text += endIndent()
    return text
  }

  func formatAssert(_ innerNode: PcalAssert) -> String {
    var text = ""
    text += indent("")
    text += "[type |-> \"assert\", "
    text += getNewLine()
    text += " exp |-> "
    text += formatExpr(innerNode.exp)
    text += "]"
    text += endIndent()
    return text
  }

  func formatSkip(_ innerNode: PcalSkip) -> String {
    return "[type |-> \"skip\"]"
  }

  func formatLabelIf(_ innerNode: PcalLabelIf) -> String {
    var text = ""
    text += indent("")
    text += "[type      |-> \"labelIf\","
    text += getNewLine()
    text += " test      |-> "
    text += formatExpr(innerNode.test)
    text += ","
    text += getNewLine()
    text += indent(" unlabThen |-> ")
    text += formatSeq(innerNode.unlabThen)
    text += ","
    text += endIndent()
    text += getNewLine()
    text += indent(" labThen   |-> ")
    text += formatSeq(innerNode.labThen)
    text += ","
    text += endIndent()
    text += getNewLine()
    text += indent(" unlabElse |-> ")
    text += formatSeq(innerNode.unlabElse)
    text += ","
    text += endIndent()
    text += getNewLine()
    text += indent(" labElse   |-> ")
    text += formatSeq(innerNode.labElse)
    text += "]"
    text += endIndent()
    text += getNewLine()
    text += endIndent()
    return text
  }

  func formatLabelEither(_ innerNode: PcalLabelEither) -> String {
    var text = ""
    text += indent("")
    text += "[type    |-> \"labelEither\","
    text += getNewLine()
    text += indent(" clauses |-> ")
    text += formatSeq(innerNode.clauses)
    text += "]"
    text += endIndent()
    text += getNewLine()
    text += endIndent()
    return text
  }

  func formatClause(_ innerNode: PcalClause) -> String {
    var text = ""
    text += indent("")
    text += indent("[unlabOr |-> ")
    text += formatSeq(innerNode.unlabOr)
    text += ","
    text += endIndent()
    text += getNewLine()
    text += indent(" labOr   |-> ")
    text += formatSeq(innerNode.labOr)
    text += "]"
    text += endIndent()
    text += getNewLine()
    text += endIndent()
    return text
  }

  func formatCall(_ innerNode: PcalCall) -> String {
    var text = ""
    text += indent("")
    text += "[type     |-> \"call\","
    text += getNewLine()
    text += " returnTo |-> \"\(innerNode.returnTo)\","
    text += getNewLine()
    text += " to       |-> \"\(innerNode.to)\","
    text += getNewLine()
    text += indent(" args     |-> ")
    text += formatExprSeq(innerNode.args)
    text += "]"
    text += endIndent()
    text += endIndent()
    return text
  }

  func formatReturn(_ innerNode: PcalReturn) -> String {
    return "[type |-> \"return\", from |-> \"\(innerNode.from ?? "null")\"]"
  }

  func formatCallReturn(_ innerNode: PcalCallReturn) -> String {
    var text = ""
    text += indent("")
    text += "[type     |-> \"callReturn\","
    text += getNewLine()
    text += " from     |-> \"\(innerNode.from ?? "null")\","
    text += getNewLine()
    text += " to       |-> \"\(innerNode.to)\","
    text += getNewLine()
    text += indent("args     |-> ")
    text += formatExprSeq(innerNode.args)
    text += "]"
    text += getNewLine()
    text += endIndent()
    text += endIndent()
    return text
  }

  func formatCallGoto(_ innerNode: PcalCallGoto) -> String {
    var text = ""
    text += indent("")
    text += "[type     |-> \"callGoto\","
    text += getNewLine()
    text += " after    |-> \"\(innerNode.after)\","
    text += getNewLine()
    text += " to       |-> \"\(innerNode.to)\","
    text += getNewLine()
    text += indent("args     |-> ")
    text += formatExprSeq(innerNode.args)
    text += "]"
    text += getNewLine()
    text += endIndent()
    text += endIndent()
    return text
  }

  func formatGoto(_ innerNode: PcalGoto) -> String {
    return "[type |-> \"goto\",  to |-> \"\(innerNode.to)\"]"
  }

  func formatMacro(_ innerNode: PcalMacro) -> String {
    var text = ""
    text += indent("")
    text += "[name   |-> \"\(innerNode.name)\", "
    text += getNewLine()
    text += indent(" params |-> ")
    text += indent("<<")
    let separator = ", " + getNewLine()
    text += innerNode.params.joined(separator: separator)
    text += ">>"
    text += endIndent()
    text += ","
    text += endIndent()
    text += getNewLine()
    text += indent(" body   |-> ")
    text += formatSeq(innerNode.body)
    text += "]"
    text += endIndent()
    text += endIndent()
    return text
  }

  func formatMacroCall(_ innerNode: PcalMacroCall) -> String {
    var text = ""
    text += indent("")
    text += "[type |-> \"macrocall\","
    text += getNewLine()
    text += " name |-> \"\(innerNode.name)\","
    text += getNewLine()
    text += indent(" args     |-> ")
    text += formatExprSeq(innerNode.args)
    text += "]"
    text += endIndent()
    text += endIndent()
    return text
  }
}

func formatPcalNode(_ node: PcalNode, _ inputVersionNumber: Int, _ version: TlcVersion? = nil)
  -> String
{
  let formatter = PcalNodeFormatter(version: version, isOldVersion: inputVersionNumber < 1500)
  return formatter.format(node)
}
