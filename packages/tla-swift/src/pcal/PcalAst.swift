import Foundation

enum PcalTokenKind {
  static let builtin = 1
  static let number = 2
  static let string = 3
  static let ident = 4
  static let added = 5
  static let dashes = 6
  static let endModule = 7
}

final class PcalToken {
  var string: String
  var column: Int
  var type: Int

  init(_ string: String, _ column: Int, _ type: Int) {
    self.string = string
    self.column = column
    self.type = type
  }
}

final class PcalExpr {
  var tokens: [[PcalToken]]
  var anchorTokens: [PcalToken?]?
  var anchorTokCol: [Int]?

  init(tokens: [[PcalToken]] = []) {
    self.tokens = tokens
  }
}

struct PcalCoord {
  var line: Int
  var item: Int
}

class PcalError: Error, CustomStringConvertible {
  let message: String
  let node: PcalNode?

  init(_ message: String, _ node: PcalNode? = nil) {
    self.message = message
    self.node = node
  }

  var description: String { "PcalError: \(message)" }
}

class PcalRuntimeError: Error, CustomStringConvertible {
  let message: String

  init(_ message: String) {
    self.message = message
  }

  var description: String { "PcalRuntimeError: \(message)" }
}

class PcalBugError: Error, CustomStringConvertible {
  let message: String

  init(_ message: String) {
    self.message =
      "You have discovered a bug in pcal.trans.\nSend the following information and the\ninput file to the current maintainer(s).\n\n -- \(message)."
  }

  var description: String { "PcalBugError: \(message)" }
}

class PcalParams {
  var labelFlag = false
  var labelRoot = "Lbl_"
  var fairnessOption = ""
  var checkTermination = false
  var specOption = false
  var myspecOption = false
  var inputVersionNumber = PcalVersionWeight

  init() {}
}

let PcalVersionWeight = 1903

func createPcalParams() -> PcalParams { PcalParams() }

func getPcalVersionNumber(_ text: String) -> Int {
  var result = 0
  var digitsAfterDecimal = 0
  var isAfterDecimal = false
  for char in text {
    if char == "." {
      isAfterDecimal = true
      continue
    }
    if char < "0" || char > "9" { return -1 }
    result = 10 * result + Int(String(char))!
    if isAfterDecimal { digitsAfterDecimal += 1 }
    if digitsAfterDecimal > 3 { return -1 }
  }
  return result * Int(pow(10.0, Double(max(0, 3 - digitsAfterDecimal))))
}

class PcalNode {
  var col = 0
  var line = 0
  var macroCol = 0
  var macroLine = -1
  var lbl = ""
  var kind: String { "" }

  init() {}
}

func createPcalBase() -> PcalNode { PcalNode() }

func getPcalLocation(_ node: PcalNode) -> String {
  node.macroLine < 0
    ? "line \(node.line), column \(node.col)"
    : "line \(node.line), column \(node.col) of macro called at line \(node.macroLine), column \(node.macroCol)"
}

func toLabeledStmt(_ node: PcalStmt) throws -> PcalLabeledStmt {
  guard let labeled = node as? PcalLabeledStmt else {
    throw PcalRuntimeError("ClassCastException: \(node.kind)")
  }
  return labeled
}

func getElement<T>(_ vector: [T], _ index: Int) throws -> T {
  if index < 0 || index >= vector.count {
    throw PcalRuntimeError("ArrayIndexOutOfBoundsException: \(index)")
  }
  return vector[index]
}

func createPcalToken(_ string: String, _ column: Int, _ type: Int) -> PcalToken {
  PcalToken(string, column, type)
}

func getPcalTokenWidth(_ token: PcalToken) -> Int {
  token.type == PcalTokenKind.string ? token.string.utf16.count + 2 : token.string.utf16.count
}

func createPcalExpr(_ tokens: [[PcalToken]] = []) -> PcalExpr {
  PcalExpr(tokens: tokens)
}

func normalizePcalExpr(_ expression: PcalExpr) {
  while expression.tokens.count > 0 && expression.tokens[0].isEmpty {
    expression.tokens.removeFirst()
  }
  while expression.tokens.count > 0 && expression.tokens[expression.tokens.count - 1].isEmpty {
    expression.tokens.removeLast()
  }
  var minColumn = 999999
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
    var anchorLine: [PcalToken]?
    var candidateIndex = index - 1
    while candidateIndex >= 0 {
      let candidate = expression.tokens[candidateIndex]
      if !candidate.isEmpty && candidate[0].column <= firstColumn {
        anchorLine = candidate
        break
      }
      candidateIndex -= 1
    }
    guard let anchorLine else { continue }
    var stop: Int?
    for (item, token) in anchorLine.enumerated() where item > 0 && token.column > firstColumn {
      stop = item
      break
    }
    let anchor = anchorLine[(stop ?? anchorLine.count) - 1]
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

func renormalizePcalExpr(_ expression: PcalExpr) throws {
  guard let anchorTokens = expression.anchorTokens, let anchorTokCol = expression.anchorTokCol
  else {
    throw PcalRuntimeError("NullPointerException: TLAExpr.renormalize")
  }
  var columns = anchorTokCol
  for (index, line) in expression.tokens.enumerated() {
    guard let anchor = anchorTokens[index] else { continue }
    let shift = anchor.column - columns[index]
    columns[index] = anchor.column
    if shift < 0 { throw PcalError("TLAExpr.renormalize() found anchor has moved to left.") }
    for token in line {
      token.column += shift
    }
  }
  expression.anchorTokCol = columns
}

func clonePcalExpr(_ expression: PcalExpr) -> PcalExpr {
  createNormalizedPcalExpr(
    expression.tokens.map { line in line.map { PcalToken($0.string, $0.column, $0.type) } })
}

func prependPcalExpr(_ expression: PcalExpr, _ prefix: PcalExpr, _ spaces: Int) throws {
  let prefixLines = prefix.tokens.count
  expression.tokens.insert(contentsOf: prefix.tokens[0..<(prefixLines - 1)], at: 0)
  let prefixLine = prefix.tokens[prefixLines - 1]
  var exprLine = expression.tokens[prefixLines - 1]
  let last = prefixLine[prefixLine.count - 1]
  let shift = last.column + getPcalTokenWidth(last) + spaces
  for token in exprLine {
    token.column += shift
  }
  exprLine.insert(contentsOf: prefixLine, at: 0)
  expression.tokens[prefixLines - 1] = exprLine
  var anchorTokens = prefix.anchorTokens ?? []
  var anchorTokCol = prefix.anchorTokCol ?? []
  for index in prefixLines..<expression.tokens.count {
    anchorTokens.append(expression.anchorTokens?[index - prefixLines + 1] ?? nil)
    anchorTokCol.append(expression.anchorTokCol?[index - prefixLines + 1] ?? 0)
  }
  expression.anchorTokens = anchorTokens
  expression.anchorTokCol = anchorTokCol
  try renormalizePcalExpr(expression)
}

func isOneTokenPcalExpr(_ expression: PcalExpr) -> Bool {
  expression.tokens.count == 1 && expression.tokens[0].count == 1
}

func getPcalTokenAt(_ expression: PcalExpr, _ coord: PcalCoord) throws -> PcalToken {
  try getElement(try getElement(expression.tokens, coord.line), coord.item)
}

func stepPcalCoord(_ expression: PcalExpr, _ coord: PcalCoord, _ steps: Int) -> PcalCoord? {
  if expression.tokens.count <= coord.line {
    return nil
  }
  if expression.tokens[coord.line].count <= coord.item {
    return nil
  }
  var result = PcalCoord(line: coord.line, item: coord.item)
  for _ in 0..<steps {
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

private func stepPcalCoordChecked(
  _ expression: PcalExpr, _ coord: PcalCoord, _ steps: Int
) throws -> PcalCoord? {
  if expression.tokens.count <= coord.line {
    throw PcalBugError("TLAExpr.StepCoord called with line too big")
  }
  if expression.tokens[coord.line].count <= coord.item {
    throw PcalBugError("TLAExpr.StepCoord called with col too big")
  }
  return stepPcalCoord(expression, coord, steps)
}

private func findNextInstance(
  _ expression: PcalExpr, _ id: String, _ start: PcalCoord
) throws -> PcalCoord? {
  var coord: PcalCoord? = expression.tokens.isEmpty ? nil : start
  while let current = coord {
    let token = try getPcalTokenAt(expression, current)
    let isString = token.type == PcalTokenKind.string
    if !isString && token.string == id { return current }
    let afterNext =
      !isString && (token.string == "[" || token.string == ",")
      ? try stepPcalCoordChecked(expression, current, 2)
      : nil
    var isFieldName = false
    if let afterNext {
      let fieldEnd = try getPcalTokenAt(expression, afterNext)
      isFieldName =
        fieldEnd.type != PcalTokenKind.string && [":", "|->", "↦"].contains(fieldEnd.string)
    }
    let steps = isString ? 1 : token.string == "." ? 2 : isFieldName ? 3 : 1
    coord = try stepPcalCoordChecked(expression, current, steps)
  }
  return nil
}

private func substituteAt(
  _ expression: PcalExpr,
  _ replacement: PcalExpr,
  _ coord: PcalCoord,
  _ isParenthesized: Bool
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
  var restOfLine = Array(tokenLine[(coord.item + 1)...])
  expression.tokens[coord.line] = Array(tokenLine[0...coord.item])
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
      token.type = PcalTokenKind.builtin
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
      expression.anchorTokens = expression.tokens.enumerated().map { item, _ in
        if item < currentLine { return oldAnchors[item] }
        if item == currentLine {
          if let anchors = newExpr.anchorTokens, index + 1 < anchors.count {
            return anchors[index + 1]
          }
          return nil
        }
        return oldAnchors[item - 1]
      }
      expression.anchorTokCol = expression.tokens.enumerated().map { item, _ in
        if item < currentLine { return oldColumns[item] }
        if item == currentLine {
          if let columns = newExpr.anchorTokCol, index + 1 < columns.count {
            return columns[index + 1]
          }
          return 0
        }
        return oldColumns[item - 1]
      }
    }
    if isParenthesized {
      let last = expression.tokens[lineIndex][expression.tokens[lineIndex].count - 1]
      expression.tokens[lineIndex].append(
        PcalToken(")", last.column + getPcalTokenWidth(last), PcalTokenKind.builtin))
    }
  }
  let line = expression.tokens[lineIndex]
  let result = PcalCoord(line: lineIndex, item: line.count - 1)
  if !restOfLine.isEmpty {
    let previous = expression.tokens[lineIndex].last!
    let shift =
      previous.column + getPcalTokenWidth(previous) + spaces - restOfLine[0].column
    for oldToken in restOfLine {
      oldToken.column += shift
      expression.tokens[lineIndex].append(oldToken)
    }
  }
  restOfLine.removeAll()
  try renormalizePcalExpr(expression)
  return stepPcalCoord(expression, result, 1).flatMap { $0 }
}

func substitutePcalExpr(
  _ innerExpression: PcalExpr,
  _ exprs: [PcalExpr],
  _ names: [String],
  _ isParenthesized: Bool = true
) throws {
  var next: [PcalCoord?] = try names.map {
    try findNextInstance(innerExpression, $0, PcalCoord(line: 0, item: 0))
  }
  while true {
    var nearestIndex: Int?
    var nearestPosition: PcalCoord?
    for (index, position) in next.enumerated() {
      guard let position else { continue }
      if nearestPosition == nil
        || position.line < nearestPosition!.line
        || (position.line == nearestPosition!.line && position.item < nearestPosition!.item)
      {
        nearestIndex = index
        nearestPosition = position
      }
    }
    guard let nearestIndex, let nearestPosition else { return }
    let afterNext = stepPcalCoord(innerExpression, nearestPosition, 1)
    let newPosition = try substituteAt(
      innerExpression, exprs[nearestIndex], nearestPosition, isParenthesized)
    next[nearestIndex] =
      newPosition == nil
      ? nil : try findNextInstance(innerExpression, names[nearestIndex], newPosition!)
    for (index, position) in next.enumerated() {
      guard index != nearestIndex, let position, let newPosition else { continue }
      if afterNext == nil {
        throw PcalRuntimeError("NullPointerException: TLAExpr.substituteForAll")
      }
      if position.line == nearestPosition.line {
        next[index]!.item += newPosition.item - afterNext!.item
      }
      next[index]!.line += newPosition.line - afterNext!.line
    }
  }
}

func getSubstitutedPcalExpr(
  _ expression: PcalExpr, _ args: [PcalExpr], _ params: [String]
) throws -> PcalExpr {
  let result = clonePcalExpr(expression)
  try substitutePcalExpr(result, args, params)
  return result
}

func substitutePcalExprs(
  _ exprs: [PcalExpr], _ args: [PcalExpr], _ params: [String]
) throws -> [PcalExpr] {
  try exprs.map { try getSubstitutedPcalExpr($0, args, params) }
}

// MARK: - AST nodes

class PcalAlgorithm: PcalNode {
  var name = ""
  var decls: [PcalVarDecl] = []
  var defs = PcalExpr()
  var prcds: [PcalProcedure] = []
}

final class PcalUniprocess: PcalAlgorithm {
  override var kind: String { "Uniprocess" }
  var body: [PcalStmt] = []
}

final class PcalMultiprocess: PcalAlgorithm {
  override var kind: String { "Multiprocess" }
  var procs: [PcalProcess] = []
}

final class PcalProcedure: PcalNode {
  override var kind: String { "Procedure" }
  var name = ""
  var minusLabels: [String] = []
  var plusLabels: [String] = []
  var proceduresCalled: [String] = []
  var params: [PcalPVarDecl] = []
  var decls: [PcalPVarDecl] = []
  var body: [PcalStmt] = []
}

final class PcalProcess: PcalNode {
  override var kind: String { "Process" }
  var name = ""
  var fairness = 0
  var minusLabels: [String] = []
  var plusLabels: [String] = []
  var proceduresCalled: [String] = []
  var isEq = true
  var id = PcalExpr()
  var decls: [PcalVarDecl] = []
  var body: [PcalStmt] = []
}

final class PcalVarDecl: PcalNode {
  override var kind: String { "VarDecl" }
  var name = ""
  var isEq = true
  var valExpr = PcalExpr()
}

final class PcalPVarDecl: PcalNode {
  override var kind: String { "PVarDecl" }
  var name = ""
  var valExpr = PcalExpr()
}

class PcalStmt: PcalNode {}

final class PcalLabeledStmt: PcalStmt {
  override var kind: String { "LabeledStmt" }
  var label = ""
  var stmts: [PcalStmt] = []
}

final class PcalWhile: PcalStmt {
  override var kind: String { "While" }
  var test = PcalExpr()
  var unlabDo: [PcalStmt] = []
  var labDo: [PcalLabeledStmt] = []
}

final class PcalAssign: PcalStmt {
  override var kind: String { "Assign" }
  var ass: [PcalSingleAssign] = []
}

final class PcalSingleAssign: PcalNode {
  override var kind: String { "SingleAssign" }
  var lhs = PcalLhs()
  var rhs = PcalExpr()
}

final class PcalLhs: PcalNode {
  override var kind: String { "Lhs" }
  var variable = ""
  var sub = PcalExpr()
}

final class PcalIf: PcalStmt {
  override var kind: String { "If" }
  var test = PcalExpr()
  var thenStmts: [PcalStmt] = []
  var elseStmts: [PcalStmt] = []
}

final class PcalEither: PcalStmt {
  override var kind: String { "Either" }
  var ors: [[PcalStmt]] = []
}

final class PcalWith: PcalStmt {
  override var kind: String { "With" }
  var variable = ""
  var isEq = true
  var exp = PcalExpr()
  var doStmts: [PcalStmt] = []
}

final class PcalWhen: PcalStmt {
  override var kind: String { "When" }
  var exp = PcalExpr()
}

final class PcalPrintS: PcalStmt {
  override var kind: String { "PrintS" }
  var exp = PcalExpr()
}

final class PcalAssert: PcalStmt {
  override var kind: String { "Assert" }
  var exp = PcalExpr()
}

final class PcalSkip: PcalStmt {
  override var kind: String { "Skip" }
}

final class PcalLabelIf: PcalStmt {
  override var kind: String { "LabelIf" }
  var test = PcalExpr()
  var unlabThen: [PcalStmt] = []
  var labThen: [PcalLabeledStmt] = []
  var unlabElse: [PcalStmt] = []
  var labElse: [PcalLabeledStmt] = []
}

final class PcalLabelEither: PcalStmt {
  override var kind: String { "LabelEither" }
  var clauses: [PcalClause] = []
}

final class PcalClause: PcalNode {
  override var kind: String { "Clause" }
  var unlabOr: [PcalStmt] = []
  var labOr: [PcalLabeledStmt] = []
}

final class PcalCall: PcalStmt {
  override var kind: String { "Call" }
  var returnTo = ""
  var to = ""
  var args: [PcalExpr] = []
}

final class PcalReturn: PcalStmt {
  override var kind: String { "Return" }
  var from: String?
}

final class PcalCallReturn: PcalStmt {
  override var kind: String { "CallReturn" }
  var from: String?
  var to = ""
  var args: [PcalExpr] = []
}

final class PcalCallGoto: PcalStmt {
  override var kind: String { "CallGoto" }
  var after = ""
  var to = ""
  var args: [PcalExpr] = []
}

final class PcalGoto: PcalStmt {
  override var kind: String { "Goto" }
  var to = ""
}

final class PcalMacro: PcalNode {
  override var kind: String { "Macro" }
  var name = ""
  var params: [String] = []
  var body: [PcalStmt] = []
}

final class PcalMacroCall: PcalStmt {
  override var kind: String { "MacroCall" }
  var name = ""
  var args: [PcalExpr] = []
}

// MARK: - Formatting

func formatPcalExpr(_ expression: PcalExpr, _ version: String?) -> String {
  func getColumn(_ token: PcalToken) -> String {
    version == "1.7.4" ? "" : "(col\(token.column)) "
  }
  let tokens: [[String]] = expression.tokens.map { line in
    line.map { token in
      if token.type == PcalTokenKind.string {
        return "\"\\\"\", \"\(token.string)\", \"\\\"\""
      }
      if token.string == "\\/" {
        return "\"\(getColumn(token))\\\\/\""
      }
      if token.string.hasPrefix("\\") {
        return "\"\\\(token.string)\""
      }
      if token.string == "/\\" {
        return "\"\(getColumn(token))/\\\\\""
      }
      return "\"\(token.string)\""
    }
  }
  let firstTokenLine = tokens.firstIndex { !$0.isEmpty } ?? -1
  let text = tokens.enumerated().map { index, line in
    let isAfterToken = firstTokenLine != -1 && index > firstTokenLine
    return line.enumerated().map { item, token in
      isAfterToken || item > 0 ? ", \(token)" : token
    }.joined()
  }.joined(separator: "\n")
  return "<< \(text) >>"
}

func formatPcalNode(
  _ node: PcalNode, _ inputVersionNumber: Int, _ version: String? = nil
) -> String {
  var columns = [0]
  var depth = 0
  func indent(_ text: String) -> String {
    if columns.count <= depth + 1 {
      columns.append(columns[depth] + text.count)
    } else {
      columns[depth + 1] = columns[depth] + text.count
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
  let isOldVersion = inputVersionNumber < 1500
  func formatSeq(_ vector: [Any]) -> String {
    let open = indent("<<")
    let body = vector.enumerated().map { index, element in
      let prefix = index > 0 ? ", \(getNewLine())" : ""
      if let node = element as? PcalNode {
        return prefix + format(node)
      }
      if let expr = element as? PcalExpr {
        return prefix + formatPcalExpr(expr, version)
      }
      return prefix
    }.joined()
    return "\(open)\(body)>>\(endIndent())"
  }
  func formatQuotedSeq(_ vector: [String]) -> String {
    "\(indent("<<"))\(vector.map { "\"\($0)\"" }.joined(separator: ", "))>>\(endIndent())"
  }
  func formatSeqOfSeqs(_ vectors: [[PcalStmt]]) -> String {
    let open = indent("<< ")
    let body = vectors.enumerated().map { index, vector in
      (index > 0 ? ", \(getNewLine())" : "") + formatSeq(vector)
    }.joined()
    return "\(open)\(body) >>\(endIndent())"
  }
  func formatEqOrIn(_ isEq: Bool) -> String { isEq ? "\"=\"" : "\"\\\\in\"" }

  func format(_ innerNode: PcalNode) -> String {
    switch innerNode {
    case let n as PcalUniprocess:
      return "\(indent(""))[type     |-> \"uniprocess\", \(getNewLine()) name  |-> \"\(n.name)\", \(getNewLine())\(indent(" decls  |-> "))\(formatSeq(n.decls)),\(endIndent())\(getNewLine())\(indent(" defs   |-> "))\(formatPcalExpr(n.defs, version)),\(endIndent())\(getNewLine())\(indent(" prcds  |-> "))\(formatSeq(n.prcds)),\(endIndent())\(getNewLine())\(indent(" body  |-> "))\(formatSeq(n.body))]\(endIndent())\(endIndent())"
    case let n as PcalMultiprocess:
      return "\(indent(""))[type    |-> \"multiprocess\", \(getNewLine()) name  |-> \"\(n.name)\", \(getNewLine())\(indent(" decls |-> "))\(formatSeq(n.decls)),\(endIndent())\(getNewLine())\(indent(" defs  |-> "))\(formatPcalExpr(n.defs, version)),\(endIndent())\(getNewLine())\(indent(" prcds |-> "))\(formatSeq(n.prcds)),\(endIndent())\(getNewLine())\(indent(" procs |-> "))\(formatSeq(n.procs))]\(endIndent())\(endIndent())"
    case let n as PcalProcedure:
      if isOldVersion {
        return "\(indent(""))[name   |-> \"\(n.name)\", \(getNewLine())\(indent(" params |-> "))\(formatSeq(n.params)),\(endIndent())\(getNewLine())\(indent(" decls  |-> "))\(formatSeq(n.decls)),\(endIndent())\(getNewLine())\(indent(" body   |-> "))\(formatSeq(n.body))]\(endIndent())\(endIndent())"
      }
      return "\(indent(""))[name   |-> \"\(n.name)\", \(getNewLine())minusLabels |-> \(formatQuotedSeq(n.minusLabels)), plusLabels |->\(formatQuotedSeq(n.plusLabels)), proceduresCalled |->\(formatQuotedSeq(n.proceduresCalled)),\(getNewLine())\(indent(" params |-> "))\(formatSeq(n.params)),\(endIndent())\(getNewLine())\(indent(" decls  |-> "))\(formatSeq(n.decls)),\(endIndent())\(getNewLine())\(indent(" body   |-> "))\(formatSeq(n.body))]\(endIndent())\(endIndent())"
    case let n as PcalProcess:
      if isOldVersion {
        return "\(indent(""))[name   |-> \"\(n.name)\", \(getNewLine()) eqOrIn |-> \(formatEqOrIn(n.isEq)),\(getNewLine()) id     |-> \(formatPcalExpr(n.id, version)),\(getNewLine())\(indent(" decls  |-> "))\(formatSeq(n.decls)),\(endIndent())\(getNewLine())\(indent(" body   |-> "))\(formatSeq(n.body))]\(endIndent())\(endIndent())"
      }
      let fairness = ["unfair", "wf", "sf"][n.fairness]
      return "\(indent(""))[name   |-> \"\(n.name)\",\(getNewLine()) fairness |-> \"\(fairness)\", minusLabels |-> \(formatQuotedSeq(n.minusLabels)), plusLabels |->\(formatQuotedSeq(n.plusLabels)), proceduresCalled |->\(formatQuotedSeq(n.proceduresCalled)),\(getNewLine()) eqOrIn |-> \(formatEqOrIn(n.isEq)),\(getNewLine()) id     |-> \(formatPcalExpr(n.id, version)),\(getNewLine())\(indent(" decls  |-> "))\(formatSeq(n.decls)),\(endIndent())\(getNewLine())\(indent(" body   |-> "))\(formatSeq(n.body))]\(endIndent())\(endIndent())"
    case let n as PcalVarDecl:
      return "\(indent(""))[var |-> \"\(n.name)\", eqOrIn |-> \(formatEqOrIn(n.isEq)), val |-> \(formatPcalExpr(n.valExpr, version))]\(endIndent())"
    case let n as PcalPVarDecl:
      return "\(indent(""))[var |-> \"\(n.name)\", eqOrIn |-> \"=\", val |-> \(formatPcalExpr(n.valExpr, version))]\(endIndent())"
    case let n as PcalLabeledStmt:
      return "\(indent(""))[label |-> \"\(n.label)\",\(getNewLine())\(indent(" stmts |-> "))\(formatSeq(n.stmts))]\(endIndent())\(endIndent())"
    case let n as PcalWhile:
      return "\(indent(""))[type    |-> \"while\", \(getNewLine()) test    |-> \(formatPcalExpr(n.test, version)),\(getNewLine())\(indent(" labDo   |-> "))\(formatSeq(n.labDo)),\(endIndent())\(getNewLine())\(indent(" unlabDo |-> "))\(formatSeq(n.unlabDo))]\(endIndent())\(endIndent())"
    case let n as PcalAssign:
      return "\(indent(""))[type |-> \"assignment\",\(getNewLine())\(indent(" ass  |-> "))\(formatSeq(n.ass))]\(endIndent())\(endIndent())"
    case let n as PcalSingleAssign:
      return "\(indent(""))[lhs |-> \(format(n.lhs)),\(getNewLine()) rhs |-> \(formatPcalExpr(n.rhs, version))]\(endIndent())"
    case let n as PcalLhs:
      return "[var |-> \"\(n.variable)\", sub |-> \(formatPcalExpr(n.sub, version))]"
    case let n as PcalIf:
      return "\(indent(""))[type    |-> \"if\", \(getNewLine()) test    |-> \(formatPcalExpr(n.test, version)),\(getNewLine())\(indent(" then |-> "))\(formatSeq(n.thenStmts)),\(endIndent())\(getNewLine())\(indent(" else |-> "))\(formatSeq(n.elseStmts))]\(endIndent())\(endIndent())"
    case let n as PcalEither:
      return "\(indent(""))[type |-> \"either\", \(getNewLine())\(indent(" ors  |-> "))\(formatSeqOfSeqs(n.ors))]\(endIndent())\(endIndent())"
    case let n as PcalWith:
      return "\(indent(""))[type   |-> \"with\", \(getNewLine()) var    |-> \"\(n.variable)\",\(getNewLine()) eqOrIn |-> \(formatEqOrIn(n.isEq)),\(getNewLine()) exp    |-> \(formatPcalExpr(n.exp, version)),\(getNewLine())\(indent(" do     |-> "))\(formatSeq(n.doStmts))]\(endIndent())\(endIndent())"
    case let n as PcalWhen:
      return "\(indent(""))[type |-> \"when\", \(getNewLine()) exp |-> \(formatPcalExpr(n.exp, version))]\(endIndent())"
    case let n as PcalPrintS:
      return "\(indent(""))[type |-> \"print\", \(getNewLine()) exp |-> \(formatPcalExpr(n.exp, version))]\(endIndent())"
    case let n as PcalAssert:
      return "\(indent(""))[type |-> \"assert\", \(getNewLine()) exp |-> \(formatPcalExpr(n.exp, version))]\(endIndent())"
    case is PcalSkip:
      return "[type |-> \"skip\"]"
    case let n as PcalLabelIf:
      return "\(indent(""))[type      |-> \"labelIf\",\(getNewLine()) test      |-> \(formatPcalExpr(n.test, version)),\(getNewLine())\(indent(" unlabThen |-> "))\(formatSeq(n.unlabThen)),\(endIndent())\(getNewLine())\(indent(" labThen   |-> "))\(formatSeq(n.labThen)),\(endIndent())\(getNewLine())\(indent(" unlabElse |-> "))\(formatSeq(n.unlabElse)),\(endIndent())\(getNewLine())\(indent(" labElse   |-> "))\(formatSeq(n.labElse))]\(endIndent())\(getNewLine())\(endIndent())"
    case let n as PcalLabelEither:
      return "\(indent(""))[type    |-> \"labelEither\",\(getNewLine())\(indent(" clauses |-> "))\(formatSeq(n.clauses))]\(endIndent())\(getNewLine())\(endIndent())"
    case let n as PcalClause:
      return "\(indent(""))\(indent("[unlabOr |-> "))\(formatSeq(n.unlabOr)),\(endIndent())\(getNewLine())\(indent(" labOr   |-> "))\(formatSeq(n.labOr))]\(endIndent())\(getNewLine())\(endIndent())"
    case let n as PcalCall:
      return "\(indent(""))[type     |-> \"call\",\(getNewLine()) returnTo |-> \"\(n.returnTo)\",\(getNewLine()) to       |-> \"\(n.to)\",\(getNewLine())\(indent(" args     |-> "))\(formatSeq(n.args))]\(endIndent())\(endIndent())"
    case let n as PcalReturn:
      return "[type |-> \"return\", from |-> \"\(n.from ?? "null")\"]"
    case let n as PcalCallReturn:
      return "\(indent(""))[type     |-> \"callReturn\",\(getNewLine()) from     |-> \"\(n.from ?? "null")\",\(getNewLine()) to       |-> \"\(n.to)\",\(getNewLine())\(indent("args     |-> "))\(formatSeq(n.args))]\(getNewLine())\(endIndent())\(endIndent())"
    case let n as PcalCallGoto:
      return "\(indent(""))[type     |-> \"callGoto\",\(getNewLine()) after    |-> \"\(n.after)\",\(getNewLine()) to       |-> \"\(n.to)\",\(getNewLine())\(indent("args     |-> "))\(formatSeq(n.args))]\(getNewLine())\(endIndent())\(endIndent())"
    case let n as PcalGoto:
      return "[type |-> \"goto\",  to |-> \"\(n.to)\"]"
    case let n as PcalMacro:
      return "\(indent(""))[name   |-> \"\(n.name)\", \(getNewLine())\(indent(" params |-> "))\(indent("<<"))\(n.params.joined(separator: ", \(getNewLine())"))>>\(endIndent()),\(endIndent())\(getNewLine())\(indent(" body   |-> "))\(formatSeq(n.body))]\(endIndent())\(endIndent())"
    case let n as PcalMacroCall:
      return "\(indent(""))[type |-> \"macrocall\",\(getNewLine()) name |-> \"\(n.name)\",\(getNewLine())\(indent(" args     |-> "))\(formatSeq(n.args))]\(endIndent())\(endIndent())"
    default:
      return ""
    }
  }
  return format(node)
}
