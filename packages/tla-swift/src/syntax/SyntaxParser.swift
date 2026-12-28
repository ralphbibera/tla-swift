import Foundation

enum SyntaxParseMode {
  case tlc
  case sany
  case tlapm
}

final class SyntaxParseError: Error, CustomStringConvertible {
  let message: String
  let reason: String
  let line: Int
  let column: Int
  let isEnd: Bool
  var stackTrace: [String] = []
  var proofStop: SyntaxPoint? = nil
  var proofException: String? = nil
  var proofPrinted: String? = nil

  init(
    _ message: String, reason: String? = nil, line: Int = 0, column: Int = 0, isEnd: Bool = false
  ) {
    self.message = message
    self.reason = reason ?? message
    self.line = line
    self.column = column
    self.isEnd = isEnd
  }

  var description: String { message }
}


private struct SyntaxPrecedence {
  let low: Int
  let high: Int
}

private struct SyntaxInfixOperator {
  let text: String
  let low: Int
  let high: Int
  let isAssociative: Bool
}

private struct SyntaxRangedName {
  let name: String
  let range: SyntaxTokenRange
}

private struct SyntaxSpan {
  var start: SyntaxPoint
  var stop: SyntaxPoint
}

private enum SyntaxTlapmFixity {
  case prefix
  case infix
  case postfix
}

private struct SyntaxTlapmOperator {
  let name: String
  let low: Int
  let high: Int
  let start: Int
  let end: Int
  let fixity: SyntaxTlapmFixity
  let isLeft: Bool
  let apply: ([SyntaxExpression], Int) -> SyntaxExpression
}

private enum SyntaxTlapmItem {
  case expression(SyntaxExpression)
  case op(SyntaxTlapmOperator)
}

private enum SyntaxPreproof {
  case leaf(proof: SyntaxProof, span: SyntaxSpan, first: Int, end: Int)
  case step(
    token: SyntaxToken, isProof: Bool, body: SyntaxStepBody, head: SyntaxTokenRange,
    statement: SyntaxTokenRange, span: SyntaxSpan, first: Int, start: Int, end: Int)
}

private struct SyntaxNestedProof {
  var proof: SyntaxProof?
  var span: SyntaxSpan
  var next: Int
  var end: Int?
}

private struct SyntaxNestedStep {
  var level: Int
  var step: SyntaxProofStep
  var isLast: Bool
  var span: SyntaxSpan
  var next: Int
  var end: Int
}

private struct SyntaxNestedSteps {
  var level: Int
  var steps: [SyntaxProofStep]
  var span: SyntaxSpan
  var next: Int
  var end: Int
}

private enum SyntaxDefOrInstance {
  case definition(SyntaxDefinition)
  case instance(SyntaxInstance)
}

private enum SyntaxNewMethodSetting {
  case defaultValue
  case string(String)
  case float(Double)
}

private let syntaxPostfixPrecedence = SyntaxPrecedence(low: 15, high: 15)
private let syntaxFunctionPrecedence = SyntaxPrecedence(low: 16, high: 16)
private let syntaxNegationPrecedence = 12

private func syntaxCreateInfix(
  _ text: String, _ low: Int, _ high: Int, _ isAssociative: Bool
) -> (String, SyntaxInfixOperator) {
  (text, SyntaxInfixOperator(text: text, low: low, high: high, isAssociative: isAssociative))
}

private let syntaxRelations = [
  "=", "#", "<", ">", "<=", ">=", "\\in", "\\notin", "\\subseteq", "\\subset",
  "\\supseteq", "\\supset", "\\sqsubseteq", "\\sqsupseteq", "\\sqsubset", "\\sqsupset",
  "\\prec", "\\preceq", "\\succ", "\\succeq", "\\sim", "\\simeq", "\\approx", "\\cong",
  "\\asymp", "\\doteq", "\\propto", "\\ll", "\\gg", "|-", "-|", "|=", "=|", ":=", "::=",
]

private let syntaxInfixOperators: [String: SyntaxInfixOperator] = {
  var entries: [(String, SyntaxInfixOperator)] = [
    syntaxCreateInfix("=>", 1, 1, false),
    syntaxCreateInfix("<=>", 2, 2, false),
    syntaxCreateInfix("~>", 2, 2, false),
    syntaxCreateInfix("-+->", 2, 2, false),
    syntaxCreateInfix("/\\", 3, 3, true),
    syntaxCreateInfix("\\/", 3, 3, true),
  ]
  entries.append(contentsOf: syntaxRelations.map { syntaxCreateInfix($0, 5, 5, false) })
  entries.append(contentsOf: [
    syntaxCreateInfix("\\cdot", 5, 14, true),
    syntaxCreateInfix("@@", 6, 6, true),
    syntaxCreateInfix(":>", 7, 7, false),
    syntaxCreateInfix("<:", 7, 7, false),
    syntaxCreateInfix("\\cup", 8, 8, true),
    syntaxCreateInfix("\\cap", 8, 8, true),
    syntaxCreateInfix("\\", 8, 8, false),
    syntaxCreateInfix("..", 9, 9, false),
    syntaxCreateInfix("...", 9, 9, false),
    syntaxCreateInfix("##", 9, 13, true),
    syntaxCreateInfix("$", 9, 13, true),
    syntaxCreateInfix("$$", 9, 13, true),
    syntaxCreateInfix("??", 9, 13, true),
    syntaxCreateInfix("!!", 9, 13, false),
    syntaxCreateInfix("\\sqcap", 9, 13, true),
    syntaxCreateInfix("\\sqcup", 9, 13, true),
    syntaxCreateInfix("\\uplus", 9, 13, true),
    syntaxCreateInfix("\\wr", 9, 14, false),
    syntaxCreateInfix("+", 10, 10, true),
    syntaxCreateInfix("++", 10, 10, true),
    syntaxCreateInfix("(+)", 10, 10, true),
    syntaxCreateInfix("\\oplus", 10, 10, true),
    syntaxCreateInfix("%", 10, 11, false),
    syntaxCreateInfix("%%", 10, 11, true),
    syntaxCreateInfix("|", 10, 11, true),
    syntaxCreateInfix("||", 10, 11, true),
    syntaxCreateInfix("\\X", 10, 13, false),
    syntaxCreateInfix("-", 11, 11, true),
    syntaxCreateInfix("--", 11, 11, true),
    syntaxCreateInfix("(-)", 11, 11, true),
    syntaxCreateInfix("\\ominus", 11, 11, true),
    syntaxCreateInfix("*", 13, 13, true),
    syntaxCreateInfix("**", 13, 13, true),
    syntaxCreateInfix("/", 13, 13, false),
    syntaxCreateInfix("//", 13, 13, false),
    syntaxCreateInfix("\\div", 13, 13, false),
    syntaxCreateInfix("\\o", 13, 13, true),
    syntaxCreateInfix("(.)", 13, 13, true),
    syntaxCreateInfix("\\odot", 13, 13, true),
    syntaxCreateInfix("(/)", 13, 13, false),
    syntaxCreateInfix("\\oslash", 13, 13, false),
    syntaxCreateInfix("(\\X)", 13, 13, true),
    syntaxCreateInfix("\\otimes", 13, 13, true),
    syntaxCreateInfix("&", 13, 13, true),
    syntaxCreateInfix("&&", 13, 13, true),
    syntaxCreateInfix("\\star", 13, 13, true),
    syntaxCreateInfix("\\bullet", 13, 13, true),
    syntaxCreateInfix("\\bigcirc", 13, 13, true),
    syntaxCreateInfix("^", 14, 14, false),
    syntaxCreateInfix("^^", 14, 14, false),
  ])
  return Dictionary(uniqueKeysWithValues: entries)
}()

private let syntaxPrefixPrecedence: [String: SyntaxPrecedence] = [
  "~": SyntaxPrecedence(low: 4, high: 4),
  "[]": SyntaxPrecedence(low: 4, high: 15),
  "<>": SyntaxPrecedence(low: 4, high: 15),
  "ENABLED": SyntaxPrecedence(low: 4, high: 15),
  "UNCHANGED": SyntaxPrecedence(low: 4, high: 15),
  "SUBSET": SyntaxPrecedence(low: 8, high: 8),
  "UNION": SyntaxPrecedence(low: 8, high: 8),
  "DOMAIN": SyntaxPrecedence(low: 9, high: 9),
  "-": SyntaxPrecedence(low: syntaxNegationPrecedence, high: syntaxNegationPrecedence),
  "-.": SyntaxPrecedence(low: syntaxNegationPrecedence, high: syntaxNegationPrecedence),
]

private let syntaxPostfixOperators: Set<String> = ["^+", "^*", "^#"]
private let syntaxDefinablePostfixOperators = syntaxPostfixOperators.union(["'"])
private let syntaxPrefixOperatorReferences: Set<String> = ["-", "~", "-."]
private let syntaxCircledOperators: Set<String> = ["+", "-", "/", "\\X"]
private let syntaxSelectorSymbols: Set<String> = ["<<", ">>", ":", "@", "("]
private let syntaxUnitKeywords: Set<String> = [
  "ASSUME", "ASSUMPTION", "AXIOM", "CONSTANT", "CONSTANTS", "COROLLARY", "INSTANCE",
  "LEMMA", "LOCAL", "PROPOSITION", "RECURSIVE", "THEOREM", "VARIABLE", "VARIABLES",
]
private let syntaxTheoremKeywords: Set<String> = ["THEOREM", "LEMMA", "COROLLARY", "PROPOSITION"]
private let syntaxProofStarts: Set<String> = ["BY", "PROOF", "OBVIOUS", "OMITTED"]
private let syntaxProvableSteps: Set<SyntaxStepBodyKind> = [.qed, .pick, .caseOf, .assertion]
private let syntaxUnnamedStepLabels: Set<String> = ["", "*", "-"]
private let syntaxFactKeywords: Set<String> = [
  "CASE", "CHOOSE", "DOMAIN", "ENABLED", "IF", "LAMBDA", "LET", "MODULE", "SF_", "SUBSET",
  "UNCHANGED", "UNION", "WF_",
]
private let syntaxNewSymbolLevels: [String: SyntaxSymbolLevel] = [
  "CONSTANT": .constant, "CONSTANTS": .constant, "VARIABLE": .variable,
  "VARIABLES": .variable, "STATE": .state, "ACTION": .action, "ACTIONS": .action,
  "TEMPORAL": .temporal, "TEMPORALS": .temporal,
]
private let syntaxNewSymbolStarts = Set(["NEW"]).union(syntaxNewSymbolLevels.keys)
private let syntaxOpeningBrackets: Set<String> = ["(", "[", "{", "<<"]
private let syntaxClosingBrackets: Set<String> = [")", "]", "}", ">>", "]_", ">>_"]
private let syntaxBuiltinConstants: Set<String> = ["TRUE", "FALSE", "BOOLEAN", "STRING"]
private let syntaxNoOffside = -1
private let syntaxTlapmAtomStarts: Set<String> = [
  "(", "[", "{", "<<", "@", "\\A", "\\E", "\\AA", "\\EE", "IF", "CASE", "LET", "CHOOSE",
  "LAMBDA", "WF_", "SF_",
]

private let syntaxTlapmPunctuation: Set<String> = [
  ",", ".", "_", "(", ")", "[", "]", "{", "}", "<<", ">>", "]_", ">>_", "==", "!", "@", ":",
  "::", ";", "->", "<-", "|->", "\\A", "\\AA", "\\E", "\\EE", "\\forall", "\\exists",
  "WF_", "SF_", "(*{", "}*)",
]

private func syntaxIsChainExpression(_ expression: SyntaxExpression) -> Bool {
  expression.kind == .product
    || ((expression.kind == .and || expression.kind == .or) && expression.isBulleted != true)
}

private func syntaxIsOperatorExpression(_ expression: SyntaxExpression) -> Bool {
  if expression.kind == .prime || syntaxIsChainExpression(expression) { return true }
  guard expression.kind == .apply, let name = expression.operatorName else { return false }
  if expression.args.count == 2 { return syntaxInfixOperators[name] != nil }
  return syntaxPostfixOperators.contains(name)
}

private func syntaxIsJunction(_ text: String) -> Bool { text == "/\\" || text == "\\/" }

private func syntaxIsBullet(_ token: SyntaxToken) -> Bool {
  token.kind == .operatorToken && syntaxIsJunction(token.text)
    && token.spelling != "\\land" && token.spelling != "\\lor"
}

private func syntaxIsPrefixName(_ text: String) -> Bool {
  text != "-" && syntaxPrefixPrecedence[text] != nil
}

private func syntaxGetExpressionPrefix(_ token: SyntaxToken) -> SyntaxPrecedence? {
  guard token.kind == .operatorToken || token.kind == .keyword, token.text != "-." else {
    return nil
  }
  return syntaxPrefixPrecedence[token.text]
}

private func syntaxIsOperatorName(_ text: String) -> Bool {
  syntaxInfixOperators[text] != nil || syntaxPostfixOperators.contains(text) || text == "-."
}

private func syntaxGetOperatorApplication(
  _ op: String, _ argument: SyntaxExpression, _ location: SyntaxSourceLocation
) -> SyntaxExpression {
  switch op {
  case "ENABLED":
    let e = SyntaxExpression(kind: .enabled, location: location)
    e.expression = argument
    return e
  case "UNCHANGED":
    let e = SyntaxExpression(kind: .unchanged, location: location)
    e.expression = argument
    return e
  case "[]":
    let e = SyntaxExpression(kind: .always, location: location)
    e.expression = argument
    return e
  case "<>":
    let e = SyntaxExpression(kind: .eventually, location: location)
    e.expression = argument
    return e
  case "'":
    let e = SyntaxExpression(kind: .prime, location: location)
    e.expression = argument
    return e
  default:
    let e = SyntaxExpression(kind: .apply, location: location)
    e.operatorName = op
    e.args = [argument]
    return e
  }
}

private func syntaxComparePoints(_ left: SyntaxPoint, _ right: SyntaxPoint) -> Int {
  left.line - right.line != 0 ? left.line - right.line : left.column - right.column
}

private func syntaxMergeSpans(_ left: SyntaxSpan, _ right: SyntaxSpan) -> SyntaxSpan {
  SyntaxSpan(
    start: syntaxComparePoints(left.start, right.start) <= 0 ? left.start : right.start,
    stop: syntaxComparePoints(left.stop, right.stop) >= 0 ? left.stop : right.stop)
}

private func syntaxGetSpan(_ range: SyntaxSourceRange) -> SyntaxSpan {
  SyntaxSpan(
    start: SyntaxPoint(line: range.start.line, column: range.start.column),
    stop: SyntaxPoint(line: range.end.line, column: range.end.column + 1))
}

private struct SyntaxProofErrorEnds {
  let printed: String
  let set: String
}

private let syntaxNoNewlines = SyntaxProofErrorEnds(printed: "", set: "")
private let syntaxPrintedNewline = SyntaxProofErrorEnds(printed: "\n", set: "")
private let syntaxNewlines = SyntaxProofErrorEnds(printed: "\n", set: "\n")

private let syntaxLeafNames: [SyntaxProofKind: String] = [
  .obvious: "n OBVIOUS", .omitted: "n OMITTED", .by: " BY",
]

private final class SyntaxParserTable: SyntaxPositionTable {
  var module = ""
  var lines: [Int32]
  var columns: [Int32]
  var endColumns: [Int32]

  init(count: Int) {
    lines = [Int32](repeating: 0, count: count)
    columns = [Int32](repeating: 0, count: count)
    endColumns = [Int32](repeating: 0, count: count)
  }
}

final class SyntaxParser {
  let pragmas: Pragmas?
  private let source: String
  private let mode: SyntaxParseMode
  private let tokens: [SyntaxToken]
  private var cursor = 0
  private var offsideColumns: [Int] = []
  private var lastOperator: SyntaxPrecedence? = nil
  private var precedingOperator: SyntaxPrecedence? = nil
  private var recursiveScopes: [Set<String>] = []
  private var openModules: [SyntaxModule] = []
  private var recoverableError: SyntaxParseError? = nil
  private var restoreToken: SyntaxToken? = nil
  private var table: SyntaxParserTable
  private var tokenRanges: [SyntaxTokenRange?] = []
  private var lastArgumentsRange: SyntaxTokenRange? = nil
  private var parenthesizedRanges: [ObjectIdentifier: SyntaxTokenRange] = [:]
  private var proofLevels: [Int] = []
  private var incompletePragma: SyntaxToken? = nil
  private var didReachTab = false
  private var isKeywordModuleName = false
  private var callContexts: [(function: SyntaxSourceLocation, openParen: SyntaxSourceLocation)] = []

  init(source: String, mode: SyntaxParseMode, sourceTokens: [SyntaxToken]?, pragmas: Pragmas? = nil) throws {
    self.source = source
    self.mode = mode
    self.pragmas = pragmas
    let isTlapmMode = mode == .tlapm
    let raw = try PhaseTiming.measure("syntax.tokens") {
      try sourceTokens ?? tokenizeSyntax(source, isTlapm: isTlapmMode)
    }
    tokens = isTlapmMode ? raw : raw.map(readAtAsIdentifier)
    table = SyntaxParserTable(count: tokens.count)
    for index in 0..<tokens.count {
      let token = tokens[index]
      table.lines[index] = Int32(token.line)
      table.columns[index] = Int32(mode == .tlapm && token.kind == .string ? token.endColumn : token.column)
      table.endColumns[index] = Int32(token.endColumn)
    }
    tokenRanges = [SyntaxTokenRange?](repeating: nil, count: tokens.count)
  }

  private var lastIndex: Int { tokens.count - 1 }
  private var endToken: SyntaxToken { tokens[lastIndex] }

  private func isRecursiveName(_ name: String) -> Bool {
    recursiveScopes.last?.contains(name) ?? false
  }

  private func getLocation(_ token: SyntaxToken) -> SyntaxTokenLocation {
    SyntaxTokenLocation(line: token.line, column: token.column, table: table)
  }

  private func getRange(_ startIndex: Int, _ endIndex: Int? = nil) -> SyntaxTokenRange {
    let end = endIndex ?? cursor - 1
    if startIndex == end, let cached = tokenRanges[startIndex] { return cached }
    let range = SyntaxTokenRange(
      module: table.module, table: table, startToken: startIndex, endToken: end)
    if startIndex == end { tokenRanges[startIndex] = range }
    return range
  }

  private func getTokenLocation(_ location: SyntaxSourceLocation) throws -> SyntaxTokenLocation {
    guard let tokenLocation = location as? SyntaxTokenLocation else {
      throw createError("The parser gives a range only to a location that it made")
    }
    return tokenLocation
  }

  @discardableResult
  private func withRange<T>(_ node: T, _ location: SyntaxSourceLocation, _ startIndex: Int,
    _ endIndex: Int? = nil
  ) throws -> T {
    try getTokenLocation(location).setRange(startIndex, endIndex ?? cursor - 1)
    return node
  }

  private func ensureExpressionRange(_ expression: SyntaxExpression, _ start: Int) throws
    -> SyntaxExpression
  {
    try getTokenLocation(expression.location).range != nil ? expression
      : withRange(expression, expression.location, start)
  }

  private func peekRaw(_ offset: Int = 0) -> SyntaxToken {
    let index = cursor + offset
    if index < lastIndex { return tokens[index] }
    didReachTab = endToken.spelling == "\t"
    return endToken
  }

  private func peek(_ offset: Int = 0) -> SyntaxToken {
    let token = peekRaw(offset)
    guard let offsideColumn = offsideColumns.last, offsideColumn != syntaxNoOffside,
      token.kind != .end
    else { return token }
    if token.column <= offsideColumn {
      return SyntaxToken(
        kind: .end, text: "", spelling: token.spelling, line: token.line, column: token.column,
        endColumn: token.endColumn)
    }
    return token
  }

  private func describeToken(_ token: SyntaxToken) -> String {
    token.kind == .end ? "end of input" : syntaxJSONString(token.text)
  }

  private func getPreviousEnd(_ position: SyntaxPoint) -> SyntaxPoint {
    var previous: SyntaxToken? = nil
    for token in tokens.reversed() where token.kind != .end
      && (token.line < position.line
        || (token.line == position.line && token.column < position.column))
    {
      previous = token
      break
    }
    if let previous { return SyntaxPoint(line: previous.line, column: previous.endColumn + 1) }
    return position
  }

  private func createError(_ message: String, _ token: SyntaxToken? = nil,
    _ unexpected: SyntaxToken? = nil
  ) -> SyntaxParseError {
    let pointToken = token ?? peekRaw()
    let isEnd = didReachTab || (pointToken.line == endToken.line
      && pointToken.column == endToken.column)
    var reason = message
    var line = pointToken.line
    var column = pointToken.column
    if isTlapm {
      if let unexpected { reason = "Unexpected \(syntaxGetTlapmName(unexpected))" }
      if let restoreToken {
        line = restoreToken.line
        column = restoreToken.endColumn + 1
      } else if let unexpected {
        let position = getPreviousEnd(SyntaxPoint(line: unexpected.line, column: unexpected.column))
        line = position.line
        column = position.column
      }
    }
    let error = SyntaxParseError(
      "\(reason) at line \(line), column \(column)",
      reason: reason, line: line, column: column, isEnd: isEnd)
    recoverableError = error
    return error
  }

  private func syntaxGetTlapmName(_ token: SyntaxToken) -> String {
    if token.kind == .end { return "EOF" }
    if token.kind == .string { return "\"\(token.text)\"" }
    if token.text.range(of: "^-{4,}$", options: .regularExpression) != nil { return "----" }
    if token.text.range(of: "^={4,}$", options: .regularExpression) != nil { return "====" }
    let spelling = token.spelling ?? token.text
    if syntaxTlapmPunctuation.contains(token.text) || token.kind == .number
      || token.kind == .decimal || token.kind == .step
    {
      return spelling
    }
    if token.kind == .keyword && syntaxPrefixPrecedence[token.text] == nil {
      return "keyword \(token.text)"
    }
    return token.kind == .identifier ? "identifier \(token.text)" : "operator \(spelling)"
  }

  private func createUnexpected(_ message: String, _ token: SyntaxToken? = nil) -> SyntaxParseError {
    let target = token ?? peekRaw()
    return createError(message, target, target)
  }

  private func attempt<T>(_ parse: () throws -> T) throws -> T? {
    let start = cursor
    let savedRestoreToken = restoreToken
    let columnCount = offsideColumns.count
    let scopeCount = recursiveScopes.count
    do {
      return try parse()
    } catch let error as SyntaxParseError where error === recoverableError {
      recoverableError = nil
      cursor = start
      restoreToken = savedRestoreToken
      offsideColumns.removeLast(offsideColumns.count - columnCount)
      recursiveScopes.removeLast(recursiveScopes.count - scopeCount)
      return nil
    }
  }

  private func commit<T>(_ parse: () throws -> T) throws -> T {
    do { return try parse() } catch {
      recoverableError = nil
      throw error
    }
  }

  private func isFieldName(_ token: SyntaxToken) -> Bool {
    if token.kind == .identifier { return true }
    if token.kind != .keyword {
      return !isTlapm && token.kind == .operatorToken && token.text == "_"
    }
    return !isTlapm
      || (!syntaxTlapmPunctuation.contains(token.text)
        && syntaxPrefixPrecedence[token.text] == nil)
  }

  private func isAt(_ text: String, _ offset: Int = 0) -> Bool {
    let token = peek(offset)
    return token.text == text && token.kind != .string && token.kind != .end
  }

  private func isBoxAt(_ keyword: String, _ offset: Int = 0) -> Bool {
    let box = peek(offset)
    guard box.kind == .operatorToken, box.text == "[]" else { return false }
    let next = peek(offset + 1)
    return next.kind == .keyword && next.text == keyword && next.line == box.line
      && next.column == box.endColumn + 1
  }

  private func isAssumeAt(_ offset: Int = 0) -> Bool {
    isAt("ASSUME", offset) || isBoxAt("ASSUME", offset)
  }

  private func advance() throws -> SyntaxToken {
    let token = peek()
    if token.kind == .end { throw createUnexpected("Unexpected end of expression") }
    cursor += 1
    return token
  }

  @discardableResult
  private func accept(_ text: String) -> Bool {
    if !isAt(text) { return false }
    cursor += 1
    return true
  }

  @discardableResult
  private func expect(_ text: String) throws -> SyntaxToken {
    if !accept(text) {
      throw createUnexpected("Expected \(syntaxJSONString(text)) but found \(describeToken(peek()))")
    }
    return tokens[cursor - 1]
  }

  private func expectExpressionIdentifier() throws -> String {
    let token = peek()
    if token.kind != .identifier {
      throw createUnexpected("Expected an identifier but found \(describeToken(token))")
    }
    cursor += 1
    return token.text
  }

  private func rejectAt(_ use: String, _ token: SyntaxToken? = nil) throws {
    let target = token ?? peek()
    if target.kind == .identifier && target.text == "@" {
      throw createUnexpected(
        "The @ symbol has special syntactic meaning and cannot be used as \(use)", target)
    }
  }

  private func expectIdentifier() throws -> String {
    try rejectAt("an ordinary declared identifier")
    return try expectExpressionIdentifier()
  }

  private func expectName() throws -> SyntaxRangedName {
    let start = cursor
    let name = try expectIdentifier()
    return SyntaxRangedName(name: name, range: getRange(start))
  }

  private func getNames(_ names: [SyntaxRangedName]) -> ([String], [SyntaxSourceRange]) {
    (names.map(\.name), names.map(\.range.sourceRange))
  }

  private func isDefinablePrefix(_ token: SyntaxToken) -> Bool {
    token.kind != .string && syntaxIsPrefixName(token.text)
  }

  private func expectSubstitutionTarget() throws -> String {
    let token = peek()
    let isOperator = isDefinablePrefix(token)
      || (token.kind == .operatorToken
        && (syntaxInfixOperators[token.text] != nil
          || syntaxDefinablePostfixOperators.contains(token.text)))
    if !isOperator { return try expectIdentifier() }
    cursor += 1
    return token.text
  }

  private func expectModuleName() throws -> String {
    if peek().kind == .identifier || !isFieldName(peek()) {
      return try expectIdentifier()
    }
    isKeywordModuleName = true
    return try advance().text
  }

  private func parseSeparated<T>(_ parseItem: () throws -> T, _ separator: String = ",") throws
    -> [T]
  {
    var items = [try parseItem()]
    while accept(separator) { items.append(try parseItem()) }
    return items
  }

  private func parseTlapmList<T>(_ first: T, _ parseItem: () throws -> T, _ separator: String = ",")
    throws -> [T]
  {
    var items = [first]
    if !isAt(separator) { return items }
    func parseNext() throws -> T {
      _ = try advance()
      return try parseItem()
    }
    try withRestorePoint {
      while true {
        guard let item = try attempt(parseNext) else { break }
        items.append(item)
        if !isAt(separator) { break }
      }
    }
    return items
  }

  private func isIdentifier(_ token: SyntaxToken) -> Bool { token.kind == .identifier }

  private func isBindable(_ token: SyntaxToken) -> Bool {
    isIdentifier(token) && token.text != "@"
  }

  private func isBoundAhead(_ start: Int = 0) -> Bool {
    if isAt("<<", start) {
      var offset = start + 1
      while isBindable(peek(offset)) || isAt(",", offset) { offset += 1 }
      return isAt(">>", offset) && isAt("\\in", offset + 1)
    }
    var offset = start
    while isBindable(peek(offset)) {
      if isAt("\\in", offset + 1) { return true }
      if !isAt(",", offset + 1) { return false }
      offset += 2
    }
    return false
  }

  private func isFunctionConstructorAhead() -> Bool {
    if !isAt("<<") { return isBoundAhead() }
    var depth = 1
    var offset = 1
    var hasAt = false
    while depth != 0 {
      if peek(offset).kind == .end { return false }
      if isAt("<<", offset) { depth += 1 }
      if isAt(">>", offset) { depth -= 1 }
      if isAt("@", offset) { hasAt = true }
      offset += 1
    }
    return !hasAt && isAt("\\in", offset)
  }

  private func isLabelAhead() -> Bool {
    if isAt("::") { return true }
    if !isAt("(") { return false }
    var offset = 1
    while peek(offset).kind == .identifier && isAt(",", offset + 1) { offset += 2 }
    return peek(offset).kind == .identifier && isAt(")", offset + 1) && isAt("::", offset + 2)
  }

  private func parsePattern() throws -> SyntaxBoundPattern {
    if !accept("<<") {
      let named = try expectName()
      return SyntaxBoundPattern(
        kind: .name, name: named.name, names: [], ranges: [named.range.sourceRange])
    }
    let parsed = isAt(">>") ? ([], []) : try getNames(parseSeparated(expectName))
    try expect(">>")
    return SyntaxBoundPattern(kind: .tuple, name: nil, names: parsed.0, ranges: parsed.1)
  }

  private func parseBounds() throws -> [SyntaxBound] {
    func parseBound() throws -> [SyntaxBound] {
      let patterns = try parseSeparated(parsePattern)
      try expect("\\in")
      let set = try commit { try self.parseExpression() }
      return patterns.map { SyntaxBound(pattern: $0, set: set) }
    }
    var bounds = try parseBound()
    while isAt(",") && (!isTlapm || isBoundAhead(1)) {
      _ = try advance()
      bounds.append(contentsOf: try parseBound())
    }
    return bounds
  }

  private func parseSubscript(_ isFairness: Bool) throws -> (SyntaxExpression, [SyntaxExpression]) {
    let token = peek()
    if isTlapm && token.kind == .identifier && syntaxBuiltinConstants.contains(token.text) {
      let start = cursor
      _ = try advance()
      let constant = SyntaxExpression(kind: .identifier, location: getLocation(token))
      constant.name = token.text
      return (try withRange(constant, constant.location, start), [])
    }
    let isTlapmAtom =
      isTlapm && (token.kind == .number || token.kind == .string || isAt("@"))
    if token.kind == .identifier {
      let start = cursor
      var names: [String] = []
      var selectorRanges: [SyntaxSourceRange] = []
      var lastSelector = cursor
      func parseElement(_ isApplicable: Bool) throws -> [SyntaxExpression] {
        lastSelector = cursor
        selectorRanges.append(getRange(cursor, cursor).sourceRange)
        names.append(try expectExpressionIdentifier())
        return isApplicable && isAt("(") ? try parseArguments() : []
      }
      var elementArgs = [try parseElement(!isTlapm)]
      while isAt("!") && peek(1).kind == .identifier {
        _ = try advance()
        elementArgs.append(try parseElement(true))
      }
      let lastArgs = elementArgs.last ?? []
      let isHooked = isFairness && !isTlapm && !lastArgs.isEmpty && isAt("(")
      let appliedArgs = isHooked ? elementArgs : Array(elementArgs.dropLast()) + [[]]
      let argumentCounts = appliedArgs.map(\.count)
      let location = getLocation(token)
      location.setRange(start, isHooked ? cursor - 1 : lastSelector)
      let name = names.joined(separator: "!")
      let sub: SyntaxExpression
      if argumentCounts.allSatisfy({ $0 == 0 }) {
        if name == "@" {
          sub = SyntaxExpression(kind: .exceptAt, location: location)
        } else {
          sub = SyntaxExpression(kind: .identifier, location: location)
          sub.name = name
        }
      } else {
        sub = SyntaxExpression(kind: .apply, location: location)
        sub.operatorName = name
        sub.args = appliedArgs.flatMap { $0 }
        if argumentCounts.dropLast().contains(where: { $0 > 0 }) {
          sub.argumentCounts = argumentCounts
        }
        sub.argumentsRange = isHooked ? lastArgumentsRange?.sourceRange : location.range
        sub.selectorRanges = selectorRanges
      }
      return (sub, isHooked ? [] : lastArgs)
    }
    if isAt("<<") || isAt("(") || isAt("{") || isAt("[") || isTlapmAtom {
      let start = cursor
      let primarySubscript = try parsePrimary()
      return (try ensureExpressionRange(primarySubscript, start), [])
    }
    throw createUnexpected("Expected a subscript but found \(describeToken(token))")
  }

  private func isDefinitionAhead(_ operatorToken: SyntaxToken) -> Bool {
    let token = peek(1)
    let next = peek(2)
    if token.kind == .identifier && next.text == "==" { return true }
    if token.line == operatorToken.line { return false }
    return token.text == "-." || isDefinitionStart(1)
  }

  private func isStandalone(_ operatorToken: SyntaxToken) -> Bool {
    let token = peek(1)
    return token.kind == .end || token.kind == .moduleEnd || token.kind == .separator
      || isAt(",", 1) || isAt(")", 1) || (token.kind == .keyword && syntaxUnitKeywords.contains(token.text))
      || isDefinitionAhead(operatorToken)
  }

  private func isCircledOperator(_ token: SyntaxToken) -> Bool {
    if !syntaxCircledOperators.contains(token.text) { return false }
    let open = peek(-1)
    let close = peek(1)
    return open.text == "(" && open.line == token.line
      && open.endColumn + 1 == token.column && close.text == ")"
      && close.line == token.line && close.column == token.endColumn + 1
  }

  private func parseArgument() throws -> SyntaxExpression {
    let token = peek()
    let isOperator = token.kind == .operatorToken
      && (syntaxInfixOperators[token.text] != nil
        || syntaxPrefixOperatorReferences.contains(token.text))
    let isPrefix = token.kind != .string && syntaxPrefixPrecedence[token.text] != nil
    let isPostfix = token.kind == .operatorToken
      && syntaxDefinablePostfixOperators.contains(token.text)
    if (isOperator || isPrefix || isPostfix) && isStandalone(token) {
      if isTlapm && (isPrefix || isCircledOperator(token)) {
        throw createError("incomplete expression", token)
      }
      if !isTlapm && token.text == "\\X" && token.spelling != "×" {
        throw createError("\\X may not be used as an infix operator", token)
      }
      cursor += 1
      let location = getLocation(token)
      if isOperator || syntaxPostfixOperators.contains(token.text) {
        let reference = SyntaxExpression(kind: .operatorReference, location: location)
        reference.operatorName = token.text
        reference.spelling = token.spelling
        return try withRange(reference, location, cursor - 1)
      }
      let argument = SyntaxExpression(kind: .identifier, location: location)
      argument.name = getArgumentName(0)
      let lambda = SyntaxExpression(kind: .lambda, location: getLocation(token))
      lambda.params = [argument.name!]
      lambda.operatorName = token.text
      lambda.body = syntaxGetOperatorApplication(token.text, argument, location)
      return try withRange(lambda, lambda.location, cursor - 1)
    }
    if isAt("LAMBDA") {
      let start = cursor
      _ = try advance()
      let params = try getNames(parseSeparated(expectName))
      try expect(":")
      let body = try parseExpression()
      let lambda = SyntaxExpression(kind: .lambda, location: getLocation(token))
      lambda.params = params.0
      lambda.paramRanges = params.1
      lambda.body = body
      return try withRange(lambda, lambda.location, start)
    }
    return try parseExpression()
  }

  private func parseArguments() throws -> [SyntaxExpression] {
    let start = cursor
    try expect("(")
    let args = try parseSeparated(parseArgument)
    try expect(")")
    lastArgumentsRange = getRange(start)
    return args
  }

  private func parseCallArguments(_ function: SyntaxToken) throws -> [SyntaxExpression] {
    let open = peek()
    callContexts.append((getLocation(function), getLocation(open)))
    defer { callContexts.removeLast() }
    return try parseArguments()
  }

  private func precedenceStackTrace(_ left: SyntaxExpression?) -> [String] {
    guard let context = callContexts.last, let left else { return [] }
    let leftLocation: SyntaxSourceLocation
    let rightLocation: SyntaxSourceLocation
    if left.kind == .apply, left.args.count == 2 {
      leftLocation = left.args[0].location
      rightLocation = left.args[1].location
    } else {
      leftLocation = left.location
      rightLocation = left.location
    }
    return [
      "ExtendableExpr starting at line \(rightLocation.line), column \(rightLocation.column).",
      "ExtendableExpr starting at line \(leftLocation.line), column \(leftLocation.column).",
      "Expression starting at line \(leftLocation.line), column \(leftLocation.column).",
      "Optional Arguments starting at line \(context.openParen.line), column \(context.openParen.column).",
      "Primitive expression starting at line \(context.function.line), column \(context.function.column).",
    ]
  }

  private func parseJunctionList() throws -> SyntaxExpression {
    let bullet = try advance()
    offsideColumns.append(bullet.column)
    var operands = [try parseExpression()]
    while syntaxIsBullet(peekRaw()) && peekRaw().text == bullet.text
      && peekRaw().column == bullet.column
    {
      cursor += 1
      operands.append(try parseExpression())
    }
    offsideColumns.removeLast()
    let expression = SyntaxExpression(kind: bullet.text == "/\\" ? .and : .or,
      location: getLocation(bullet))
    expression.operands = operands
    expression.isBulleted = true
    return expression
  }

  private func parseBracket(_ start: SyntaxToken) throws -> SyntaxExpression {
    let location = getLocation(start)
    let field = peek()
    let isName = isFieldName(field)
    let isRecord = isName && isAt("|->", 1)
    if isRecord || ((isTlapm ? isName : field.kind == .identifier) && isAt(":", 1)) {
      let first = cursor
      let fields = try parseSeparated {
        let fieldStart = self.cursor
        let token = self.peek()
        let fieldLocation = self.getLocation(token)
        let isIdentifierRequired = isTlapm
          ? !self.isFieldName(token) : fieldStart != first || token.kind == .identifier
        let name = isIdentifierRequired ? try self.expectIdentifier() : try self.advance().text
        self.openModules[self.openModules.count - 1].recordFields.append(name)
        try self.expect(isRecord ? "|->" : ":")
        let value = isRecord ? try self.commit { try self.parseExpression() } : try self.parseExpression()
        fieldLocation.setRange(fieldStart, self.cursor - 1)
        return SyntaxRecordField(name: name, value: value, location: fieldLocation)
      }
      try expect("]")
      let expression = SyntaxExpression(kind: isRecord ? .record : .recordSet, location: location)
      expression.fields = fields
      return expression
    }
    if isTlapm ? isBoundAhead() : isFunctionConstructorAhead() {
      let checkpoint = cursor
      let bounds = try parseBounds()
      if !isTlapm || isAt("|->") {
        try expect("|->")
        let body = try commit { try self.parseExpression() }
        try expect("]")
        let expression = SyntaxExpression(kind: .functionConstruction, location: location)
        expression.bounds = bounds
        expression.body = body
        return expression
      }
      cursor = checkpoint
    }
    let expression = try parseExpression()
    if accept("->") {
      let range = try commit { try self.parseExpression() }
      try expect("]")
      let result = SyntaxExpression(kind: .functionSet, location: location)
      result.domain = expression
      result.range = range
      return result
    }
    if accept("EXCEPT") {
      let updates = try parseSeparated { () -> SyntaxExceptUpdate in
        var heirStarts = [self.cursor]
        try self.expect("!")
        enum ExceptComponent {
          case field(String)
          case index([SyntaxExpression])
        }
        var components: [ExceptComponent] = []
        repeat {
          heirStarts.append(self.cursor)
          if self.accept(".") {
            if !self.isFieldName(self.peek()) {
              throw self.createUnexpected(
                "Expected a field name but found \(self.describeToken(self.peek()))")
            }
            try self.rejectAt("a record field selector")
            components.append(.field(try self.advance().text))
            continue
          }
          try self.expect("[")
          let args = try self.parseSeparated { try self.parseExpression() }
          try self.expect("]")
          components.append(.index(args))
        } while self.isAt(".") || self.isAt("[")
        heirStarts.append(self.cursor)
        heirStarts.append(self.cursor + 1)
        try self.expect("=")
        let value = try self.parseExpression()
        heirStarts.append(self.cursor)
        func heirRange(_ index: Int) -> SyntaxSourceRange {
          self.getRange(heirStarts[index], heirStarts[index + 1] - 1).sourceRange
        }
        var path: [SyntaxExceptPathStep] = []
        for (index, component) in components.enumerated() {
          switch component {
          case .field(let name):
            path.append(SyntaxExceptPathStep(kind: .field, name: name))
          case .index(let args):
            path.append(SyntaxExceptPathStep(
              kind: .index, args: args,
              tupleRange: heirRange(
                2 * index + 1 < heirStarts.count - 1 ? 2 * index + 1 : index + 1)))
          }
        }
        return SyntaxExceptUpdate(path: path, value: value, range: self.getRange(heirStarts[0]).sourceRange)
      }
      try expect("]")
      let result = SyntaxExpression(kind: .except, location: location)
      result.function = expression
      result.updates = updates
      return result
    }
    if !isAt("]_") {
      var args = [expression]
      while accept(",") { args.append(try parseExpression()) }
      try expect("]")
      let result = SyntaxExpression(kind: .bracket, location: location)
      result.args = args
      return result
    }
    try expect("]_")
    let result = SyntaxExpression(kind: .boxAction, location: location)
    result.action = expression
    result.subscript = try parseSubscript(false).0
    return result
  }

  private func parseSetMembershipExpression() throws -> SyntaxExpression {
    let start = cursor
    let element = try parsePrefix()
    let locatedElement = try ensureExpressionRange(element, start)
    let location = getLocation(try advance())
    let apply = SyntaxExpression(kind: .apply, location: location)
    apply.operatorName = "\\in"
    apply.args = [locatedElement, try commit { try self.parseExpression() }]
    return try withRange(apply, location, start)
  }

  private func parseBrace(_ start: SyntaxToken) throws -> SyntaxExpression {
    let location = getLocation(start)
    if accept("}") {
      return SyntaxExpression(kind: .setEnumeration, location: location)
    }
    if isBoundAhead() && (peek(1).text == "\\in" || isAt("<<")) {
      let checkpoint = cursor
      let pattern = try parsePattern()
      try expect("\\in")
      let set = try commit { try self.parseExpression() }
      if accept(":") {
        let predicate = try commit { try self.parseExpression() }
        try expect("}")
        let result = SyntaxExpression(kind: .setFilter, location: location)
        result.bound = SyntaxBound(pattern: pattern, set: set)
        result.predicate = predicate
        return result
      }
      cursor = checkpoint
    }
    let first = peek().kind == .identifier && isAt("\\in", 1)
      ? try parseSetMembershipExpression() : try parseExpression()
    if accept(":") {
      let bounds = try parseBounds()
      try expect("}")
      let result = SyntaxExpression(kind: .setMap, location: location)
      result.expression = first
      result.bounds = bounds
      return result
    }
    var elements = [first]
    while accept(",") { elements.append(try parseExpression()) }
    try expect("}")
    let result = SyntaxExpression(kind: .setEnumeration, location: location)
    result.elements = elements
    return result
  }

  private func parseTuple(_ start: SyntaxToken) throws -> SyntaxExpression {
    let location = getLocation(start)
    let elements = isAt(">>") || isAt(">>_") ? []
      : try parseSeparated { try self.parseExpression() }
    if accept(">>_") {
      if elements.count != 1 {
        throw createError("Expected a single action inside <<A>>_v", start)
      }
      let result = SyntaxExpression(kind: .angleAction, location: location)
      result.action = elements[0]
      result.subscript = try commit { try self.parseSubscript(false) }.0
      return result
    }
    try expect(">>")
    let result = SyntaxExpression(kind: .tuple, location: location)
    result.elements = elements
    return result
  }

  private func parseQuantifier(_ start: SyntaxToken) throws -> SyntaxExpression {
    let location = getLocation(start)
    let isTemporal = start.text == "\\AA" || start.text == "\\EE"
    if !isTemporal && isBoundAhead() {
      let bounds = try parseBounds()
      try expect(":")
      let result = SyntaxExpression(kind: start.text == "\\A" ? .forall : .exists,
        location: location)
      result.bounds = bounds
      result.body = try parseExpression()
      return result
    }
    let names = try getNames(parseSeparated(expectName))
    try expect(":")
    let result = SyntaxExpression(kind: .unboundedQuantifier, location: location)
    result.quantifier = start.text == "\\A" || start.text == "\\AA" ? .forall : .exists
    result.names = names.0
    result.nameRanges = names.1
    result.isTemporal = isTemporal
    result.body = try parseExpression()
    return result
  }

  private func parseCase(_ start: SyntaxToken) throws -> SyntaxExpression {
    var arms: [SyntaxCaseArm] = []
    let location = getLocation(start)
    repeat {
      let armStart = cursor
      if accept("OTHER") {
        try expect("->")
        let other = try parseExpression()
        let result = SyntaxExpression(kind: .caseOf, location: location)
        result.arms = arms
        result.other = other
        result.otherRange = getRange(armStart).sourceRange
        return result
      }
      let condition = try parseExpression()
      try expect("->")
      let body = try parseExpression()
      arms.append(SyntaxCaseArm(condition: condition, body: body, range: getRange(armStart).sourceRange))
    } while !isBoxAt("PROVE") && accept("[]")
    let result = SyntaxExpression(kind: .caseOf, location: location)
    result.arms = arms
    return result
  }

  private func isSelectorAhead() throws -> Bool {
    if !isAt("!") { return false }
    let next = peek(1)
    if next.kind == .identifier || next.kind == .number { return true }
    if next.kind == .operatorToken
      && (syntaxSelectorSymbols.contains(next.text) || syntaxInfixOperators[next.text] != nil
        || syntaxDefinablePostfixOperators.contains(next.text))
    {
      return true
    }
    if (next.kind == .operatorToken || next.kind == .keyword) && syntaxIsPrefixName(next.text) {
      return true
    }
    return false
  }

  private func parseSelector() throws -> SyntaxSelector {
    let token = try advance()
    if token.kind == .number {
      return SyntaxSelector(
        kind: .operand, operand: .number(Int(getNumeralValue(token.text))))
    }
    switch token.text {
    case "<<": return SyntaxSelector(kind: .operand, operand: .openTuple)
    case ">>": return SyntaxSelector(kind: .operand, operand: .closeTuple)
    case ":": return SyntaxSelector(kind: .colon)
    case "@": return SyntaxSelector(kind: .at)
    case "(":
      cursor -= 1
      return SyntaxSelector(kind: .bound, args: try parseArguments())
    default:
      return SyntaxSelector(kind: .name, name: token.text,
        args: isAt("(") ? try parseArguments() : [])
    }
  }

  private func parseSelections(
    _ name: String, _ args: [SyntaxExpression], _ argumentsRange: SyntaxSourceRange?,
    _ start: Int, _ location: SyntaxSourceLocation
  ) throws -> SyntaxExpression {
    var selectors: [SyntaxSelector] = [SyntaxSelector(kind: .name, name: name, args: args)]
    var selectorRanges: [SyntaxSourceRange] = [getRange(start, start).sourceRange]
    var argumentRanges: [SyntaxSourceRange?] = [argumentsRange]
    while try isSelectorAhead() {
      _ = try advance()
      let selectorStart = cursor
      lastArgumentsRange = nil
      let selector = try parseSelector()
      selectorRanges.append(
        selector.kind == .bound
          ? getRange(selectorStart).sourceRange : getRange(selectorStart, selectorStart).sourceRange)
      selectors.append(selector)
      argumentRanges.append(lastArgumentsRange?.sourceRange)
    }
    let names = selectors.compactMap { $0.kind == .name ? $0.name : nil }
    let operatorName = names.joined(separator: "!")
    let qualifiedArgs = selectors.flatMap { $0.args }
    let argumentCounts = selectors.map(\.args.count)
    if names.count < selectors.count {
      let result = SyntaxExpression(kind: .subexpression, location: location)
      result.selectors = selectors
      result.selectorRanges = selectorRanges
      result.argumentRanges = argumentRanges
      return result
    }
    if qualifiedArgs.isEmpty {
      let result = SyntaxExpression(kind: .identifier, location: location)
      result.name = operatorName
      result.selectorRanges = selectorRanges
      return result
    }
    let result = SyntaxExpression(kind: .apply, location: location)
    result.operatorName = operatorName
    result.args = qualifiedArgs
    if argumentCounts.dropLast().contains(where: { $0 > 0 }) {
      result.argumentCounts = argumentCounts
    }
    result.argumentsRange = argumentRanges[argumentRanges.count - 1] ?? getRange(start).sourceRange
    result.selectorRanges = selectorRanges
    result.argumentRanges = argumentRanges
    return result
  }

  private func parsePrimary(_ preceding: SyntaxPrecedence? = nil) throws -> SyntaxExpression {
    let start = cursor
    let token = try advance()
    let location = getLocation(token)
    if token.kind == .number {
      if !isAt(".") || peek(1).kind != .number {
        let result = SyntaxExpression(kind: .number, location: location)
        result.value = getNumeralValue(token.text)
        result.text = token.text
        return result
      }
      _ = try advance()
      let fraction = try advance()
      let based = token.text.hasPrefix("\\") ? token : fraction
      if based.text.hasPrefix("\\") {
        throw createError("Expected decimal digits but found \(based.text)", based)
      }
      let result = SyntaxExpression(kind: .decimal, location: location)
      result.text = "\(token.text).\(fraction.text)"
      return result
    }
    if token.kind == .decimal {
      let result = SyntaxExpression(kind: .decimal, location: location)
      result.text = token.text
      return result
    }
    if token.kind == .string {
      let result = SyntaxExpression(kind: .string, location: location)
      result.stringValue = token.text
      return result
    }
    let isStep = token.kind == .step && isStepReference(token)
    if !isTlapm && isStep && getProofLevel() < 0 && proofLevels.count <= 1 {
      throw createError("Step number used outside proof", token)
    }
    if isStep, token.text.count > 1, Array(token.text)[1] == "+" {
      throw createError("<+> step number used in an expression", token)
    }
    if token.kind == .identifier || isStep {
      let name = isStep ? (getStepName(token) ?? token.text) : token.text
      if isLabelAhead() {
        let params: ([String], [SyntaxSourceRange])
        if accept("(") {
          params = getNames(try parseSeparated {
            try self.rejectAt("a label parameter")
            return try self.expectName()
          })
        } else {
          params = ([], [])
        }
        if !params.0.isEmpty { try expect(")") }
        try rejectAt("a label name", token)
        try expect("::")
        let head = getRange(start).sourceRange
        let body = try parseExpression()
        if let preceding, let lastOperator, syntaxIsOperatorExpression(body),
          preceding.high >= lastOperator.low
        {
          throw createError("Removing the label would change expression parsing", token)
        }
        let result = SyntaxExpression(kind: .label, location: location)
        result.name = name
        result.params = params.0
        result.paramRanges = params.1
        result.head = head
        result.body = body
        return result
      }
      let args: [SyntaxExpression]? = isAt("(") ? try parseCallArguments(token) : nil
      if try !isSelectorAhead() {
        if name == "@" && args == nil {
          return SyntaxExpression(kind: .exceptAt, location: location)
        }
        if let args {
          let result = SyntaxExpression(kind: .apply, location: location)
          result.operatorName = name
          result.args = args
          result.argumentsRange = lastArgumentsRange?.sourceRange
          return result
        }
        let result = SyntaxExpression(kind: .identifier, location: location)
        result.name = name
        return result
      }
      return try parseSelections(
        name, args ?? [], args != nil ? lastArgumentsRange?.sourceRange : nil, start, location)
    }
    let isOperatorNamed = token.kind == .operatorToken
      && (syntaxIsOperatorName(token.text) || token.text == "'")
    if isOperatorNamed && isAt("(") {
      let args = try parseCallArguments(token)
      if try isSelectorAhead() {
        return try parseSelections(token.text, args, lastArgumentsRange?.sourceRange, start, location)
      }
      if mode == .tlc && token.text == "\\X" && args.count == 2 {
        let result = SyntaxExpression(kind: .product, location: location)
        result.factors = args
        return result
      }
      if token.text == "'" && args.count == 1 {
        let result = SyntaxExpression(kind: .prime, location: location)
        result.expression = args[0]
        return result
      }
      let result = SyntaxExpression(kind: .apply, location: location)
      result.operatorName = token.text
      result.spelling = token.spelling
      result.args = args
      result.argumentsRange = lastArgumentsRange?.sourceRange
      return result
    }
    if isOperatorNamed {
      if try isSelectorAhead() {
        return try parseSelections(token.text, [], nil, start, location)
      }
      let result = SyntaxExpression(kind: .identifier, location: location)
      result.name = token.text
      result.spelling = token.spelling
      return result
    }
    switch token.text {
    case "(":
      let expression = try parseExpression()
      try expect(")")
      parenthesizedRanges[ObjectIdentifier(expression)] = getRange(start)
      expression.isParenthesized = true
      return expression
    case "[": return try parseBracket(token)
    case "{": return try parseBrace(token)
    case "<<": return try parseTuple(token)
    case "@": return SyntaxExpression(kind: .exceptAt, location: location)
    case "\\A", "\\E", "\\AA", "\\EE": return try parseQuantifier(token)
    case "IF":
      let condition = try parseExpression()
      try expect("THEN")
      let consequent = try parseExpression()
      try expect("ELSE")
      let result = SyntaxExpression(kind: .ifThenElse, location: location)
      result.condition = condition
      result.consequent = consequent
      result.alternative = try parseExpression()
      return result
    case "CASE": return try parseCase(token)
    case "LET":
      var definitions: [SyntaxDefinition] = []
      var instances: [SyntaxInstance] = []
      var recursive: [SyntaxDeclaration] = []
      var letUnits: [SyntaxLetUnit] = []
      recursiveScopes.append(Set())
      repeat {
        if isTlapm && isAt("RECURSIVE") {
          throw createUnexpected("Unexpected keyword RECURSIVE")
        }
        if accept("RECURSIVE") {
          let declarations = try declareRecursive()
          recursive.append(contentsOf: declarations)
          for declaration in declarations { letUnits.append(.recursive(declaration)) }
          openModules[openModules.count - 1].hasRecursiveLet = true
          continue
        }
        let unit = try parseDefinition(!isTlapm && accept("LOCAL"))
        switch unit {
        case .instance(let instance):
          instances.append(instance)
          letUnits.append(.instance(instance))
        case .definition(let definition):
          definitions.append(definition)
          letUnits.append(.definition(definition))
        }
      } while !accept("IN")
      recursiveScopes.removeLast()
      let result = SyntaxExpression(kind: .letIn, location: location)
      result.definitions = definitions
      if !instances.isEmpty { result.instances = instances }
      if !recursive.isEmpty { result.recursive = recursive }
      result.letUnits = letUnits
      result.body = try parseExpression()
      return result
    case "CHOOSE":
      let pattern = try parsePattern()
      let set = accept("\\in") ? try parseExpression() : nil
      try expect(":")
      let result = SyntaxExpression(kind: .choose, location: location)
      result.pattern = pattern
      result.set = set
      result.body = try parseExpression()
      return result
    case "WF_", "SF_":
      let parsedSubscript = try parseSubscript(true)
      let action: SyntaxExpression
      if !isAt("(") && parsedSubscript.1.count == 1 {
        action = parsedSubscript.1[0]
      } else {
        try expect("(")
        action = try parseExpression()
        try expect(")")
      }
      let result = SyntaxExpression(kind: token.text == "WF_" ? .weakFairness : .strongFairness,
        location: location)
      result.subscript = parsedSubscript.0
      result.action = action
      return result
    default:
      throw createUnexpected("Unexpected \(describeToken(token))", token)
    }
  }

  private func isParenthesized(_ expression: SyntaxExpression) -> Bool {
    parenthesizedRanges[ObjectIdentifier(expression)] != nil
  }

  private func parsePrefix() throws -> SyntaxExpression {
    let preceding = precedingOperator
    precedingOperator = nil
    let token = peek()
    if syntaxIsBullet(token) { return try parseJunctionList() }
    guard let prefix = syntaxGetExpressionPrefix(token) else {
      return try parsePrimary(preceding)
    }
    let location = getLocation(token)
    _ = try advance()
    lastOperator = prefix
    precedingOperator = prefix
    let operand = try parseExpression(prefix.high + 1)
    let next = peek()
    let nextHigh = syntaxDefinablePostfixOperators.contains(next.text)
      ? syntaxPostfixPrecedence.high : syntaxInfixOperators[next.text]?.high
    if next.kind == .operatorToken, let nextHigh, nextHigh >= prefix.low {
      throw createError("Precedence conflict between \(token.text) and \(next.text)", next)
    }
    return syntaxGetOperatorApplication(token.text == "-" ? "-." : token.text, operand, location)
  }

  private func getInfixApplication(
    _ token: SyntaxToken, _ left: SyntaxExpression, _ right: SyntaxExpression,
    _ isChained: Bool, _ endIndex: Int
  ) -> SyntaxExpression {
    if syntaxIsJunction(token.text) {
      let prefixEnd = SyntaxPoint(
        line: table.getLine(endIndex), column: table.getEndColumn(endIndex))
      let kind: SyntaxExpressionKind = token.text == "/\\" ? .and : .or
      if isChained && left.kind == kind {
        left.operands.append(right)
        left.prefixEnds = (left.prefixEnds ?? []) + [prefixEnd]
        return left
      }
      let result = SyntaxExpression(kind: kind, location: getLocation(token))
      result.operands = [left, right]
      result.prefixEnds = [prefixEnd]
      return result
    }
    if token.text == "\\X" {
      if isChained && left.kind == .product {
        left.factors.append(right)
        return left
      }
      let result = SyntaxExpression(kind: .product, location: getLocation(token))
      result.factors = [left, right]
      return result
    }
    let result = SyntaxExpression(kind: .apply, location: getLocation(token))
    result.operatorName = token.text
    result.spelling = token.spelling
    result.operatorRange = SyntaxSourceRange(
      module: "", start: SyntaxPoint(line: token.line, column: token.column),
      end: SyntaxPoint(line: token.line, column: token.endColumn))
    result.args = [left, right]
    return result
  }

  private func getPostfixApplication(_ token: SyntaxToken, _ operand: SyntaxExpression)
    -> SyntaxExpression
  {
    if token.text == "'" {
      let result = SyntaxExpression(kind: .prime, location: getLocation(token))
      result.expression = operand
      return result
    }
    let result = SyntaxExpression(kind: .apply, location: getLocation(token))
    result.operatorName = token.text
    result.spelling = token.spelling
    result.args = [operand]
    return result
  }

  private func parseFunctionArguments() throws -> [SyntaxExpression] {
    let bracket = try advance()
    let args: [SyntaxExpression]
    if isFunctionConstructorAhead() {
      _ = try parseBounds()
      try expect("|->")
      throw createUnexpected("Expected an operator before a function constructor", bracket)
    }
    args = try parseSeparated { try self.parseExpression() }
    try expect("]")
    return args
  }

  private func parseSanyExpression(_ minimumPrecedence: Int) throws -> SyntaxExpression {
    let start = cursor
    var left = try ensureExpressionRange(try parsePrefix(), start)
    var previous: SyntaxInfixOperator? = nil
    while true {
      let token = peek()
      if token.kind != .operatorToken { break }
      if syntaxDefinablePostfixOperators.contains(token.text) && minimumPrecedence <= 15 {
        _ = try advance()
        lastOperator = syntaxPostfixPrecedence
        let postfix = getPostfixApplication(token, left)
        left = try withRange(postfix, postfix.location, start)
        continue
      }
      if token.text == "[" {
        let location = getLocation(token)
        let args = try parseFunctionArguments()
        lastOperator = syntaxFunctionPrecedence
        let application = SyntaxExpression(kind: .functionApplication, location: location)
        application.function = left
        application.args = args
        left = try withRange(application, application.location, start)
        continue
      }
      if token.text == "." && isFieldName(peek(1)) {
        let location = getLocation(token)
        _ = try advance()
        try rejectAt("a record field selector")
        let field = try advance().text
        let access = SyntaxExpression(kind: .fieldAccess, location: location)
        access.record = left
        access.field = field
        left = try withRange(access, access.location, start)
        continue
      }
      guard let infix = syntaxInfixOperators[token.text], infix.low >= minimumPrecedence else {
        break
      }
      let isChained = previous?.text == infix.text
      if let previous {
        let isOverlapping = !(previous.low > infix.high || previous.high < infix.low)
        if isOverlapping && !(isChained && (infix.isAssociative || token.text == "\\X")) {
          let error = createError(
            "Precedence conflict between \(previous.text) and \(token.text)", token)
          error.stackTrace = precedenceStackTrace(left)
          throw error
        }
      }
      _ = try advance()
      if infix.low > syntaxNegationPrecedence && isAt("-") {
        throw createError("Precedence conflict between \(token.text) and -", peek())
      }
      lastOperator = SyntaxPrecedence(low: infix.low, high: infix.high)
      precedingOperator = SyntaxPrecedence(low: infix.low, high: infix.high)
      let right = try parseExpression(infix.high + 1)
      let application = getInfixApplication(token, left, right, isChained, cursor - 1)
      left = try withRange(application, application.location, start)
      previous = infix
    }
    return left
  }

  private func parseExpression(_ minimumPrecedence: Int = 0) throws -> SyntaxExpression {
    if isTlapm { return try parseTlapmExpression() }
    return try parseSanyExpression(minimumPrecedence)
  }

  private func withRestorePoint<T>(_ parse: () throws -> T) rethrows -> T {
    if restoreToken != nil { return try parse() }
    restoreToken = tokens[cursor - 1]
    defer { restoreToken = nil }
    return try parse()
  }

  private func withBracketLayout<T>(_ parse: () throws -> T) rethrows -> T {
    if !isTlapm { return try parse() }
    offsideColumns.append(syntaxNoOffside)
    defer { offsideColumns.removeLast() }
    return try parse()
  }

  private func isTlapmAtomStart(_ token: SyntaxToken) -> Bool {
    if [.number, .decimal, .string, .identifier].contains(token.kind) { return true }
    if token.kind == .step, isStepReference(token), token.text.hasPrefix("<"),
      token.text.count > 1, token.text.dropFirst().first?.isNumber == true
    {
      return true
    }
    if token.kind == .operatorToken || token.kind == .keyword {
      return syntaxTlapmAtomStarts.contains(token.text)
    }
    return false
  }

  private func getTlapmOperator(
    _ start: Int, _ fixity: SyntaxTlapmFixity, _ precedence: SyntaxPrecedence,
    _ isLeft: Bool = false,
    _ apply: @escaping ([SyntaxExpression], Int) -> SyntaxExpression
  ) -> SyntaxTlapmOperator {
    let token = tokens[start]
    return SyntaxTlapmOperator(
      name: fixity == .prefix && token.text == "-" ? "-." : token.text,
      low: precedence.low, high: precedence.high, start: start, end: cursor - 1,
      fixity: fixity, isLeft: isLeft, apply: apply)
  }

  private func parseTlapmNonfixPostfix(_ token: SyntaxToken) throws -> SyntaxExpression? {
    guard token.kind == .operatorToken, syntaxDefinablePostfixOperators.contains(token.text),
      isAt("(", 1)
    else { return nil }
    return try attempt {
      try self.withBracketLayout {
        let start = self.cursor
        _ = try self.advance()
        _ = try self.advance()
        let operand = try self.parseExpression()
        let end = self.cursor - 1
        try self.expect(")")
        let applied = self.getPostfixApplication(token, operand)
        return try self.withRange(applied, applied.location, start, end)
      }
    }
  }

  private func hasNonfixComma() -> Bool {
    var depth = 1
    var index = cursor + 2
    while index < tokens.count {
      let token = tokens[index]
      if depth == 1, token.kind == .operatorToken, token.text == "," { return true }
      depth += getBracketDepthChange(index)
      if depth == 0 { return false }
      index += 1
    }
    return false
  }

  private func parseTlapmNonfixInfix(_ token: SyntaxToken) throws -> SyntaxExpression? {
    guard isAt("(", 1), hasNonfixComma() else { return nil }
    return try attempt {
      try self.withBracketLayout {
        let start = self.cursor
        _ = try self.advance()
        _ = try self.advance()
        let left = try self.parseExpression()
        try self.expect(",")
        let right = try self.parseExpression()
        let end = self.cursor - 1
        try self.expect(")")
        let expression: SyntaxExpression
        if token.text == "\\X" {
          expression = self.getInfixApplication(
            token, left, right, !self.isParenthesized(left), end)
        } else {
          expression = SyntaxExpression(kind: .apply, location: self.getLocation(token))
          expression.operatorName = token.text
          expression.args = [left, right]
        }
        return try self.withRange(expression, expression.location, start, end)
      }
    }
  }

  private func isTlapmOperatorItem(_ item: SyntaxTlapmItem?) -> SyntaxTlapmOperator? {
    if case .op(let op) = item { return op }
    return nil
  }

  private func isTlapmOperandItem(_ item: SyntaxTlapmItem?) -> SyntaxExpression? {
    if case .expression(let expression) = item { return expression }
    return nil
  }

  private func applyTlapmOperator(
    _ op: SyntaxTlapmOperator, _ operands: [SyntaxExpression], _ end: Int
  ) throws -> SyntaxExpression {
    let first = operands[0]
    let last = operands[operands.count - 1]
    let start = min(
      op.start,
      (try getTokenLocation(first.location).range != nil
        ? getTokenLocation(first.location).startTokenIndex : op.start))
    let endIndex = max(
      op.end,
      (try getTokenLocation(last.location).range != nil
        ? getTokenLocation(last.location).endTokenIndex : op.end))
    let result = op.apply(operands, end)
    return try withRange(result, result.location, start, endIndex)
  }

  private func reduceTlapmItems(_ stack: inout [SyntaxTlapmItem]) throws {
    guard stack.count >= 2 else { throw createError("incomplete expression") }
    let rightItem = stack.removeLast()
    let operatorItem = stack.removeLast()
    guard let right = isTlapmOperandItem(rightItem), let op = isTlapmOperatorItem(operatorItem)
    else { throw createError("incomplete expression") }
    var operands: [SyntaxExpression]
    if op.fixity == .infix {
      guard let leftItem = stack.popLast(), let left = isTlapmOperandItem(leftItem) else {
        throw createError("incomplete expression")
      }
      operands = [left, right]
    } else {
      operands = [right]
    }
    let first = operands[0]
    let last = operands[operands.count - 1]
    let start = min(
      op.start,
      (try getTokenLocation(first.location).range != nil
        ? getTokenLocation(first.location).startTokenIndex : op.start))
    let end = max(
      op.end,
      (try getTokenLocation(last.location).range != nil
        ? getTokenLocation(last.location).endTokenIndex : op.end))
    let result = op.apply(operands, end)
    stack.append(.expression(try withRange(result, result.location, start, end)))
  }

  private func getPreviousTlapmOperator(_ stack: [SyntaxTlapmItem]) -> SyntaxTlapmOperator? {
    guard stack.count >= 2 else { return nil }
    return isTlapmOperatorItem(stack[stack.count - 2])
  }

  private func isTlapmBelow(_ left: SyntaxTlapmOperator, _ right: SyntaxTlapmOperator?) -> Bool {
    guard let right else { return false }
    return left.high < right.low
  }

  private func parseTlapmItem(_ isStart: Bool) throws -> SyntaxTlapmItem? {
    let start = cursor
    let token = peek()
    let isOperator = token.kind == .operatorToken || token.kind == .keyword
    let infix = isOperator ? syntaxInfixOperators[token.text] : nil
    if !isStart {
      if isAt("[") {
        let location = getLocation(token)
        guard let args = try attempt({ try self.parseFunctionArguments() }) else { return nil }
        return .op(getTlapmOperator(start, .postfix, SyntaxPrecedence(low: 17, high: 17)) {
          operands, _ in
          let result = SyntaxExpression(kind: .functionApplication, location: location)
          result.function = operands[0]
          result.args = args
          return result
        })
      }
      if isAt(".") && isFieldName(peek(1)) {
        let location = getLocation(token)
        _ = try advance()
        let field = try advance().text
        return .op(getTlapmOperator(start, .postfix, SyntaxPrecedence(low: 17, high: 17)) {
          operands, _ in
          let result = SyntaxExpression(kind: .fieldAccess, location: location)
          result.record = operands[0]
          result.field = field
          return result
        })
      }
      if let infix {
        if try parseTlapmNonfixInfix(token) != nil {
          cursor = start
          return nil
        }
        _ = try advance()
        let opToken = token
        return .op(getTlapmOperator(start, .infix, SyntaxPrecedence(low: infix.low, high: infix.high),
          infix.isAssociative || infix.text == "\\X")
        {
          operands, end in
          self.getInfixApplication(
            opToken, operands[0], operands[1],
            syntaxIsChainExpression(operands[0]) && !self.isParenthesized(operands[0]), end)
        })
      }
      if token.kind != .operatorToken || !syntaxDefinablePostfixOperators.contains(token.text) {
        return nil
      }
      if try parseTlapmNonfixPostfix(token) != nil {
        cursor = start
        return nil
      }
      _ = try advance()
      let postfixToken = token
      return .op(getTlapmOperator(start, .postfix, SyntaxPrecedence(low: 15, high: 15)) {
        operands, _ in
        self.getPostfixApplication(postfixToken, operands[0])
      })
    }
    if syntaxIsBullet(token) {
      if let junction = try attempt({ try self.parseJunctionList() }) {
        return .expression(try ensureExpressionRange(junction, start))
      }
    }
    if let infix {
      if let nonfix = try parseTlapmNonfixInfix(token) {
        _ = infix
        return .expression(nonfix)
      }
    }
    if let nonfixPostfix = try parseTlapmNonfixPostfix(token) {
      return .expression(nonfixPostfix)
    }
    if let prefix = isOperator ? syntaxPrefixPrecedence[token.text] : nil {
      let location = getLocation(token)
      _ = try advance()
      let prefixToken = token
      return .op(getTlapmOperator(start, .prefix, prefix) { operands, _ in
        syntaxGetOperatorApplication(
          prefixToken.text == "-" ? "-." : prefixToken.text, operands[0], location)
      })
    }
    if !isTlapmAtomStart(token) { return nil }
    let isTransparent = token.kind == .operatorToken && syntaxOpeningBrackets.contains(token.text)
    let atom = isTransparent ? try attempt({ try self.parsePrimary() }) : try commit { try self.parsePrimary() }
    guard let atom else { return nil }
    return .expression(try ensureExpressionRange(atom, start))
  }

  private func parseTlapmExpression() throws -> SyntaxExpression {
    try withRestorePoint {
      guard let first = try self.parseTlapmItem(true) else {
        let token = self.peekRaw()
        if token.kind == .end {
          throw self.createUnexpected("Unexpected end of expression", token)
        }
        throw self.createError(
          "required expressions(s) missing before '\(self.syntaxGetTlapmName(token))'", token)
      }
      return try self.commit {
        var stack: [SyntaxTlapmItem] = [first]
        while true {
          let item = try self.parseTlapmItem(self.isTlapmOperatorItem(stack.last) != nil)
          guard let item else { break }
          if self.isTlapmOperandItem(item) != nil {
            stack.append(item)
            continue
          }
          if let op = self.isTlapmOperatorItem(item), op.fixity == .prefix {
            stack.append(item)
            continue
          }
          while let op = self.isTlapmOperatorItem(item),
            self.isTlapmBelow(op, self.getPreviousTlapmOperator(stack))
          {
            try self.reduceTlapmItems(&stack)
          }
          guard let op = self.isTlapmOperatorItem(item) else { continue }
          let previous = self.getPreviousTlapmOperator(stack)
          let isLeftChain =
            previous?.fixity == .infix && op.fixity == .infix && op.isLeft
            && previous?.name == op.name
          if isLeftChain {
            try self.reduceTlapmItems(&stack)
          } else if let previous, !self.isTlapmBelow(previous, op) {
            throw self.createError(
              "ambiguous expression: operators \(previous.name) and \(op.name) have conflicting precedence; use parentheses")
          }
          if op.fixity == .postfix, let operand = self.isTlapmOperandItem(stack.last) {
            stack.removeLast()
            let applied = try self.applyTlapmOperator(op, [operand], 0)
            stack.append(.expression(applied))
            continue
          }
          stack.append(item)
        }
        while stack.count > 1 { try self.reduceTlapmItems(&stack) }
        guard let result = self.isTlapmOperandItem(stack[0]) else {
          throw self.createError("incomplete expression")
        }
        return result
      }
    }
  }

  private func parseParams() throws -> [SyntaxOperatorParam] {
    _ = try advance()
    let params = try parseDeclarations()
    try expect(")")
    return params.map { SyntaxOperatorParam(name: $0.name, arity: $0.arity, location: $0.location) }
  }

  private func parseBody() throws -> (SyntaxExpression, SyntaxSourceRange) {
    let start = cursor
    let body = try parseExpression()
    return (body, getRange(start).sourceRange)
  }

  private func parseDefinition(_ isLocal: Bool, _ start: Int? = nil) throws -> SyntaxDefOrInstance {
    let definitionStart = start ?? cursor
    let result = try parseDefinitionUnit(isLocal)
    if isTlapm, case .definition(let definition) = result, isAt("(*{"), let pragmas {
      let open = peek()
      var reader = SyntaxPragmaReader(
        tokens: tokens, cursor: cursor, file: pragmas.file, pragmas: pragmas)
      let groups = reader.parseNewMethod()
      cursor = reader.cursor
      if let groups {
        if definition.kind == .function {
          throw createError("A prover pragma requires an operator definition", open)
        }
        pragmas.settings[ObjectIdentifier(definition)] = groups
      }
    }
    switch result {
    case .definition(let definition):
      try withRange(definition, definition.location, definitionStart)
      return .definition(definition)
    case .instance(let instance):
      try withRange(instance, instance.location, definitionStart)
      return .instance(instance)
    }
  }

  private func toParam(_ named: SyntaxRangedName) -> SyntaxOperatorParam {
    SyntaxOperatorParam(
      name: named.name, arity: 0,
      location: SyntaxPoint(
        line: named.range.start.line, column: named.range.start.column,
        range: named.range.sourceRange))
  }

  private func parseDefinitionUnit(_ isLocal: Bool) throws -> SyntaxDefOrInstance {
    let token = peek()
    let start = cursor
    let location = getLocation(token)
    func parseOperator(_ name: String, _ params: [SyntaxOperatorParam]) throws
      -> SyntaxDefinition
    {
      let head = getRange(start, cursor - 2).sourceRange
      let parsedBody = try parseBody()
      let definition = SyntaxDefinition(
        kind: .operatorDef, name: name, body: parsedBody.0, isLocal: isLocal,
        isRecursive: isRecursiveName(name), location: location)
      definition.params = params
      definition.bodyRange = parsedBody.1
      definition.head = head
      return definition
    }
    if isIdentifier(token), peek(1).kind == .operatorToken,
      syntaxInfixOperators[peek(1).text] != nil, peek(2).kind == .identifier, isAt("==", 3)
    {
      let left = try expectName()
      let op = try advance().text
      let right = try expectName()
      try expect("==")
      return .definition(try parseOperator(op, [toParam(left), toParam(right)]))
    }
    let isPrefixDefinition = isDefinablePrefix(token)
    let isPostfixDefinition = isIdentifier(token) && peek(1).kind == .operatorToken
      && syntaxDefinablePostfixOperators.contains(peek(1).text) && isAt("==", 2)
    if isPrefixDefinition || isPostfixDefinition {
      let op = isPrefixDefinition ? token.text : peek(1).text
      if isPrefixDefinition { _ = try advance() }
      let param = try expectName()
      if isPostfixDefinition { _ = try advance() }
      try expect("==")
      return .definition(try parseOperator(op, [toParam(param)]))
    }
    let name = try expectIdentifier()
    if accept("[") {
      let bounds = try parseBounds()
      try expect("]")
      try expect("==")
      let body = try parseExpression()
      let definition = SyntaxDefinition(
        kind: .function, name: name, body: body, isLocal: isLocal,
        isRecursive: isRecursiveName(name), location: location)
      definition.bounds = bounds
      return .definition(definition)
    }
    let definitionStart = cursor
    let params = isAt("(") ? try parseParams() : []
    try expect("==")
    if isAt("INSTANCE") {
      let head = getRange(start, cursor - 2).sourceRange
      let instance = try parseInstance(name, params, isLocal, location)
      instance.definitionRange = getRange(definitionStart).sourceRange
      instance.head = head
      return .instance(instance)
    }
    return .definition(try parseOperator(name, params))
  }

  private func parseInstance(
    _ name: String?, _ params: [SyntaxOperatorParam], _ isLocal: Bool,
    _ location: SyntaxSourceLocation
  ) throws -> SyntaxInstance {
    let start = cursor
    try expect("INSTANCE")
    let module = try expectModuleName()
    let substitutions = accept("WITH")
      ? try parseSeparated { () -> SyntaxInstanceSubstitution in
        let targetStart = self.cursor
        let target = try self.expectSubstitutionTarget()
        let nameRange = self.getRange(targetStart).sourceRange
        try self.expect("<-")
        return SyntaxInstanceSubstitution(
          name: target, nameRange: nameRange, expression: try self.parseArgument())
      } : []
    return SyntaxInstance(
      name: name, params: params, module: module, substitutions: substitutions,
      isLocal: isLocal, location: location, instanceRange: getRange(start).sourceRange)
  }

  private func parseDeclaration() throws -> SyntaxDeclaration {
    let start = cursor
    let token = peek()
    let location = getLocation(token)
    let isOperatorDeclaration = isAt("_") && peek(1).kind == .operatorToken
      && (syntaxInfixOperators[peek(1).text] != nil
        || syntaxDefinablePostfixOperators.contains(peek(1).text))
    if isOperatorDeclaration {
      _ = try advance()
      let name = try advance().text
      let isInfix = syntaxInfixOperators[name] != nil
      if isInfix { try expect("_") }
      location.setRange(start, cursor - 1)
      return SyntaxDeclaration(name: name, arity: isInfix ? 2 : 1, location: location)
    }
    if isDefinablePrefix(peek()) && isAt("_", 1) {
      let op = try advance().text
      _ = try advance()
      location.setRange(start, cursor - 1)
      return SyntaxDeclaration(name: op == "-" ? "-." : op, arity: 1, location: location)
    }
    let name = try expectIdentifier()
    if !accept("(") {
      location.setRange(start, cursor - 1)
      return SyntaxDeclaration(name: name, arity: 0, location: location)
    }
    let placeholders = try parseSeparated { try self.expect("_") }
    try expect(")")
    location.setRange(start, cursor - 1)
    return SyntaxDeclaration(name: name, arity: placeholders.count, location: location)
  }

  private func parseDeclarations() throws -> [SyntaxDeclaration] {
    try parseSeparated(parseDeclaration)
  }

  private func declareRecursive() throws -> [SyntaxDeclaration] {
    let declarations = try parseDeclarations()
    for declaration in declarations {
      recursiveScopes[recursiveScopes.count - 1].insert(declaration.name)
    }
    return declarations
  }

  private func getBracketDepthChange(_ index: Int) -> Int {
    let token = tokens[index]
    if token.kind != .operatorToken { return 0 }
    if (token.text == "<<" || token.text == ">>") && index > 0
      && tokens[index - 1].kind == .operatorToken && tokens[index - 1].text == "!"
    {
      return 0
    }
    return syntaxOpeningBrackets.contains(token.text) ? 1
      : syntaxClosingBrackets.contains(token.text) ? -1 : 0
  }

  private func isDefinitionStart(_ start: Int) -> Bool {
    let token = peek(start)
    if token.kind != .identifier {
      return isDefinablePrefix(token) && peek(start + 1).kind == .identifier
        && isAt("==", start + 2)
    }
    let next = peek(start + 1)
    if isAt("(", start + 1) || isAt("[", start + 1) {
      var offset = start + 2
      var depth = 1
      while depth > 0 {
        if peek(offset).kind == .end { return false }
        depth += getBracketDepthChange(cursor + offset)
        offset += 1
      }
      return isAt("==", offset)
    }
    if next.kind == .operatorToken && syntaxDefinablePostfixOperators.contains(next.text) {
      return isAt("==", start + 2)
    }
    if next.kind == .operatorToken && syntaxInfixOperators[next.text] != nil {
      return peek(start + 2).kind == .identifier && isAt("==", start + 3)
    }
    return isAt("==", start + 1)
  }

  private func getProofLevel() -> Int { proofLevels.last ?? -1 }

  private func getStepLevel(_ step: SyntaxToken) -> Int {
    let chars = Array(step.text)
    if chars.count > 1 && chars[1] == "*" { return -1 }
    if chars.count > 1 && chars[1] == "+" { return -2 }
    guard let close = step.text.firstIndex(of: ">") else { return 0 }
    let start = step.text.index(after: step.text.startIndex)
    return Int(step.text[start..<close]) ?? 0
  }

  private func getStepLabel(_ step: SyntaxToken) -> String {
    guard let close = step.text.firstIndex(of: ">") else { return "" }
    var label = String(step.text[step.text.index(after: close)...])
    while label.hasSuffix(".") { label.removeLast() }
    return label
  }

  private func isStepReference(_ step: SyntaxToken) -> Bool {
    !step.text.hasSuffix(".") && !syntaxUnnamedStepLabels.contains(getStepLabel(step))
  }

  private func getStepName(_ step: SyntaxToken) -> String? {
    let label = getStepLabel(step)
    if syntaxUnnamedStepLabels.contains(label) { return nil }
    let level = getStepLevel(step)
    if level >= 0 { return "<\(level)>\(label)" }
    let current = getProofLevel()
    let outer = proofLevels.count >= 2 ? proofLevels[proofLevels.count - 2] : nil
    return "<\(current < 0 && outer != nil ? outer! : current)>\(label)"
  }

  private func isProofStart(_ token: SyntaxToken) -> Bool {
    if token.kind == .keyword { return syntaxProofStarts.contains(token.text) }
    if token.kind != .step { return false }
    let chars = Array(token.text)
    if chars.count > 1 && chars[1] == "*" { return proofLevels.isEmpty }
    if (chars.count > 1 && chars[1] == "+") || proofLevels.isEmpty { return true }
    let level = getProofLevel()
    return level >= 0 && getStepLevel(token) > level
  }

  private func isCorrectLevel(_ step: SyntaxToken) -> Bool {
    let level = getStepLevel(step)
    let top = proofLevels.count - 1
    let outer = top > 0 ? proofLevels[top - 1] : -1
    let isFirst = proofLevels[top] < 0
    if isFirst { proofLevels[top] = level < 0 ? outer + 1 : level }
    if level == -1 { return true }
    if level == -2 { return isFirst }
    return isFirst ? level > outer : proofLevels[top] == level
  }

  private func isFactAhead() -> Bool {
    let token = peek()
    if token.kind == .step { return isStepReference(token) }
    if token.kind == .keyword { return syntaxFactKeywords.contains(token.text) }
    if token.kind == .end || token.kind == .moduleEnd || token.kind == .separator { return false }
    return !isDefinitionStart(0)
  }

  private func parseFact() throws -> SyntaxFact {
    let start = cursor
    let token = peek()
    if token.kind == .operatorToken && !syntaxIsJunction(token.text)
      && syntaxGetExpressionPrefix(token) == nil && syntaxIsOperatorName(token.text)
    {
      cursor += 1
      let result = SyntaxExpression(kind: .operatorReference, location: getLocation(token))
      result.operatorName = token.text
      result.spelling = token.spelling
      return .expression(try withRange(result, result.location, start))
    }
    if !accept("MODULE") { return .expression(try parseExpression()) }
    let location = getLocation(token)
    let name = try expectIdentifier()
    location.setRange(start, cursor - 1)
    return .moduleFact(name: name, location: location)
  }

  private func parseDefinable() throws -> SyntaxFact {
    let start = cursor
    let token = peek()
    let parts = try parseSeparated({ () -> String in
      let part = self.peek()
      if !self.isIdentifier(part) && part.kind != .operatorToken {
        throw self.createUnexpected(
          "Expected a definition name but found \(self.describeToken(part))", part)
      }
      self.cursor += 1
      return part.text
    }, "!")
    let location = getLocation(token)
    if parts.count == 1 && token.kind == .operatorToken {
      let result = SyntaxExpression(kind: .operatorReference, location: location)
      result.operatorName = token.text
      return .expression(try withRange(result, location, start))
    }
    let result = SyntaxExpression(kind: .identifier, location: location)
    result.name = parts.joined(separator: "!")
    return .expression(try withRange(result, location, start))
  }

  private func parseDefs() throws -> ([SyntaxFact], [Int: [SyntaxDefEntryError]]?) {
    if isTlapm { return (try parseSeparated(parseDefinable), nil) }
    var defErrors: [Int: [SyntaxDefEntryError]] = [:]
    var count = 0
    let defs = try parseSeparated { () -> SyntaxFact in
      let fact = try self.parseFact()
      defer { count += 1 }
      let isName: Bool
      switch fact {
      case .expression(let expression):
        isName = (expression.kind == .identifier || expression.kind == .subexpression
          || expression.kind == .operatorReference) && !self.isParenthesized(expression)
      case .moduleFact:
        isName = false
      }
      if !isName {
        if case .moduleFact = fact { return fact }
        if case .expression(let expression) = fact {
          let name = self.openModules.first?.name ?? ""
          let errors =
            (try? createSourceFile(name: name, source: self.source)).map {
              getDefEntryErrors($0, expression)
            } ?? []
          if !errors.isEmpty { defErrors[count] = errors }
        }
      }
      return fact
    }
    return (defs, defErrors.isEmpty ? nil : defErrors)
  }

  private func parseTlapmFacts() throws -> [SyntaxFact] {
    guard let first = try attempt({ try self.parseExpression() }) else { return [] }
    return try parseTlapmList(first, { try self.parseExpression() }).map { .expression($0) }
  }

  private func parseFacts() throws -> ([SyntaxFact], [SyntaxFact], [Int: [SyntaxDefEntryError]]?) {
    let facts = isTlapm ? try parseTlapmFacts()
      : isFactAhead() ? try parseSeparated(parseFact) : []
    let isDef = accept("DEF") || accept("DEFS")
    if isTlapm && facts.isEmpty && !isDef {
      throw createUnexpected("Expected a fact")
    }
    if isDef {
      let parsed = try parseDefs()
      return (facts, parsed.0, parsed.1)
    }
    return (facts, [], nil)
  }

  private func parseUseOrHide() throws -> SyntaxUseOrHide {
    let start = cursor
    let keyword = try advance()
    let isOnly = keyword.text == "USE" && accept("ONLY")
    let keywordRange = getRange(start).sourceRange
    let parsed = try parseFacts()
    let use = SyntaxUseOrHide(
      kind: keyword.text == "USE" ? .use : .hide, isOnly: isOnly, facts: parsed.0,
      defs: parsed.1, keyword: keywordRange, location: getLocation(keyword))
    use.defErrors = parsed.2
    return try withRange(use, use.location, start)
  }

  private func parseNewSymbol() throws -> SyntaxNewSymbol {
    let newStart = cursor
    let newLocation = getLocation(peek())
    let isNew = accept("NEW")
    let start = isTlapm ? cursor : newStart
    let location = isTlapm ? getLocation(peek()) : newLocation
    let level = peek().kind == .keyword ? syntaxNewSymbolLevels[peek().text] : nil
    if !isNew && level == nil {
      throw createUnexpected("Expected a declaration but found \(describeToken(peek()))")
    }
    if level != nil { _ = try advance() }
    if level == .variable {
      let named = try expectName()
      let symbol = SyntaxNewSymbol(
        name: named.name, arity: 0, level: .variable, set: nil, nameRange: named.range.sourceRange,
        location: location)
      return try withRange(symbol, location, start)
    }
    let declaration = try parseDeclaration()
    let isBounded = (level ?? .constant) == .constant && isAt("\\in")
    if isBounded && declaration.arity > 0 {
      throw createError("declared symbol with arguments before \\in")
    }
    if isBounded { _ = try advance() }
    let symbol = SyntaxNewSymbol(
      name: declaration.name, arity: declaration.arity, level: level ?? .constant,
      set: isBounded ? try parseExpression() : nil,
      nameRange: declaration.location.range, location: location)
    return try withRange(symbol, location, start)
  }

  private func parseHypothesis() throws -> SyntaxAssumeProveItem {
    if peek().kind == .identifier && isAt("::", 1) && isAssumeAt(2) {
      let start = cursor
      try rejectAt("an ordinary declared identifier")
      let name = try advance()
      _ = try advance()
      let assumption = try parseAssumeProve()
      let labelLocation = getLocation(name)
      _ = try withRange(labelLocation, labelLocation, start)
      assumption.label = SyntaxAssumeProveLabel(name: name.text, location: labelLocation)
      return .assumeProve(assumption)
    }
    if isAssumeAt() { return .assumeProve(try parseAssumeProve()) }
    if peek().kind == .keyword && syntaxNewSymbolStarts.contains(peek().text) {
      return .newSymbol(try parseNewSymbol())
    }
    return .expression(try parseExpression())
  }

  private func parseAssumeProve() throws -> SyntaxAssumeProve {
    let start = cursor
    let location = getLocation(peek())
    let isBoxed = isBoxAt("ASSUME")
    if isBoxed { _ = try advance() }
    try expect("ASSUME")
    let assumptions = try parseSeparated(parseHypothesis)
    let isProveBoxed = isBoxAt("PROVE")
    if isProveBoxed { _ = try advance() }
    try expect("PROVE")
    let conclusion = try parseExpression()
    let result = SyntaxAssumeProve(
      isBoxed: isBoxed ? true : nil, isProveBoxed: isProveBoxed ? true : nil,
      assumptions: assumptions, conclusion: conclusion, location: location)
    return try withRange(result, location, start)
  }

  private func isNameListAhead(_ terminator: String) -> Bool {
    var offset = 0
    while peek(offset).kind == .identifier && isAt(",", offset + 1) { offset += 2 }
    return peek(offset).kind == .identifier && isAt(terminator, offset + 1)
  }

  private func parseMethodStep() throws -> SyntaxStepBody? {
    if isAt("USE") {
      let use = try parseUseOrHide()
      let body = SyntaxStepBody(kind: .useOrHide)
      body.useOrHide = use
      return body
    }
    if accept("HAVE") {
      let body = SyntaxStepBody(kind: .have)
      body.expression = try parseExpression()
      return body
    }
    if accept("TAKE") {
      let isBounded = isBoundAhead()
      let names = try getNames(isBounded ? [] : parseSeparated(expectName))
      let bounds = isBounded ? try parseBounds() : []
      let body = SyntaxStepBody(kind: .take)
      body.names = names.0
      body.nameRanges = names.1
      body.bounds = bounds
      return body
    }
    if accept("WITNESS") {
      let body = SyntaxStepBody(kind: .witness)
      body.expressions = try parseSeparated { try self.parseExpression() }
      return body
    }
    return nil
  }

  private func parseDefineStep() throws -> SyntaxStepBody {
    let token = peek()
    let start = cursor
    _ = accept("DEFINE")
    recursiveScopes.append(Set())
    var definitions = [try parseDefinition(false)]
    while isDefinitionStart(0) { definitions.append(try parseDefinition(false)) }
    recursiveScopes.removeLast()
    let location = getLocation(token)
    location.setRange(start, cursor - 1)
    let body = SyntaxStepBody(kind: .define)
    body.definitions = definitions.map { unit in
      switch unit {
      case .definition(let definition): return .definition(definition)
      case .instance(let instance): return .instance(instance)
      }
    }
    return body
  }

  private func parseStepStatement() throws -> SyntaxAssertStatement {
    isAssumeAt() ? .assumeProve(try parseAssumeProve()) : .expression(try parseExpression())
  }

  private func parseStepBody() throws -> SyntaxStepBody {
    let token = peek()
    if isAt("HIDE") {
      let body = SyntaxStepBody(kind: .useOrHide)
      body.useOrHide = try parseUseOrHide()
      return body
    }
    if accept("PICK") {
      let isNames = isNameListAhead(":")
      let names = try getNames(isNames ? parseSeparated(expectName) : [])
      let bounds = isNames ? [] : try parseBounds()
      try expect(":")
      let body = SyntaxStepBody(kind: .pick)
      body.names = names.0
      body.nameRanges = names.1
      body.bounds = bounds
      body.body = try parseExpression()
      return body
    }
    if accept("CASE") {
      let body = SyntaxStepBody(kind: .caseOf)
      body.expression = try parseExpression()
      return body
    }
    if accept("SUFFICES") {
      let body = SyntaxStepBody(kind: .assertion)
      body.isSuffices = true
      body.statement = try parseStepStatement()
      return body
    }
    let stepSuppression = try parseSuppression()
    if let method = try parseMethodStep() {
      if isTlapm, let pragmas {
        var reader = SyntaxPragmaReader(
          tokens: tokens, cursor: cursor, file: pragmas.file, pragmas: pragmas)
        reader.readProofMethod(method, stepSuppression)
        cursor = reader.cursor
      }
      return method
    }
    if !isTlapm && isAt("INSTANCE") {
      let start = cursor
      let instance = try parseInstance(nil, [], false, getLocation(token))
      try withRange(instance, instance.location, start)
      let body = SyntaxStepBody(kind: .instance)
      body.instance = instance
      return body
    }
    if isAt("DEFINE") || isDefinitionStart(0) {
      if !isTlapm { return try parseDefineStep() }
      guard let definition = try attempt({ try self.withRestorePoint { try self.parseDefineStep() } })
      else {
        // Fall through to an assertion step when a DEFINE-like token is not one.
        let body = SyntaxStepBody(kind: .assertion)
        body.statement = try parseStepStatement()
        return body
      }
      return definition
    }
    let body = SyntaxStepBody(kind: .assertion)
    body.statement = try parseStepStatement()
    return body
  }

  private func parseStepStart(_ isQed: Bool) throws -> (String?, String, SyntaxTokenLocation) {
    let step = peek()
    if step.kind != .step {
      throw createUnexpected("Expected a step number but found \(describeToken(step))", step)
    }
    if !isCorrectLevel(step) {
      throw createError("\(isQed ? "QED step" : "step")'s number has bad level", step)
    }
    cursor += 1
    return (getStepName(step), step.text, getLocation(step))
  }

  private func parseStep() throws -> SyntaxProofStep {
    let start = cursor
    let step = try parseStepStart(isAt("QED", 1))
    let statementStart = cursor
    let body = accept("QED") ? SyntaxStepBody(kind: .qed) : try parseStepBody()
    let head = getRange(start).sourceRange
    let statement = getRange(statementStart).sourceRange
    let hasProof = isProofStart(peek())
    if hasProof && !syntaxProvableSteps.contains(body.kind) {
      throw createError("Proof of a step that does not take a proof")
    }
    let proof = hasProof ? try parseProof() : nil
    let result = SyntaxProofStep(
      name: step.0, token: step.1, body: body, head: head, statement: statement, proof: proof,
      location: step.2)
    return try withRange(result, step.2, start)
  }

  private func parseLeafProof(_ location: SyntaxSourceLocation) throws -> SyntaxProof? {
    if accept("BY") {
      let keyword = getRange(cursor - 1).sourceRange
      let isOnly = accept("ONLY")
      let parsed = try parseFacts()
      let proof = SyntaxProof(kind: .by, location: location)
      proof.keyword = keyword
      proof.isOnly = isOnly
      proof.facts = parsed.0
      proof.defs = parsed.1
      proof.defErrors = parsed.2
      return proof
    }
    let terminal = peek()
    if terminal.kind != .keyword || (terminal.text != "OBVIOUS" && terminal.text != "OMITTED") {
      return nil
    }
    _ = try advance()
    let keyword = getRange(cursor - 1).sourceRange
    let proof = SyntaxProof(
      kind: terminal.text == "OBVIOUS" ? .obvious : .omitted, location: location)
    proof.keyword = keyword
    return proof
  }

  private func parseProofBody() throws -> SyntaxProof {
    let location = getLocation(peek())
    _ = accept("PROOF")
    if let leaf = try parseLeafProof(location) { return leaf }
    var steps = [try parseStep()]
    while steps.last!.body.kind != .qed { steps.append(try parseStep()) }
    let proof = SyntaxProof(kind: .steps, location: location)
    proof.level = getProofLevel()
    proof.steps = steps
    return proof
  }

  private func parseProof() throws -> SyntaxProof {
    let start = cursor
    proofLevels.append(-1)
    let proof = try parseProofBody()
    proofLevels.removeLast()
    return try withRange(proof, proof.location, start)
  }

  private func parseTlapmProof() throws -> SyntaxProof? {
    var items: [SyntaxPreproof] = []
    while isProofStart(peek()) || isAt("(*{") {
      guard let item = try parsePreproof() else { break }
      items.append(item)
    }
    guard let first = items.first else { return nil }
    if case .step(let token, _, let body, let head, let statement, let span, let firstIndex, let start, let end) = first {
      items[0] = .step(
        token: token, isProof: true, body: body, head: head, statement: statement, span: span,
        first: firstIndex, start: start, end: end)
    }
    let firstSpan: SyntaxSpan
    switch first {
    case .leaf(_, let span, _, _): firstSpan = span
    case .step(_, _, _, _, _, let span, _, _, _): firstSpan = span
    }
    let nested = try nestProof(items, 0, 0, firstSpan)
    if nested.next < items.count {
      let extra = items[nested.next]
      let extraSpan: SyntaxSpan
      switch extra {
      case .leaf(_, let span, _, _): extraSpan = span
      case .step(_, _, _, _, _, let span, _, _, _): extraSpan = span
      }
      throw createProofError(
        peekRaw(), "extra step(s) after finished proof", extraSpan, syntaxNoNewlines,
        "Proof.Parser.toplevel")
    }
    return nested.proof
  }

  private func parseSuppression() throws -> SyntaxToken? {
    if !accept("(*{") { return nil }
    let open = tokens[cursor - 1]
    if (accept("_") || accept("suppress")) && accept("}*)") { return open }
    if incompletePragma == nil { incompletePragma = open }
    return nil
  }

  private func getStepSpan(_ head: SyntaxSourceRange, _ body: SyntaxStepBody) -> SyntaxSpan {
    if body.kind != .useOrHide { return syntaxGetSpan(head) }
    let lastDef = body.useOrHide?.defs.last.flatMap { fact -> SyntaxSourceLocation? in
      if case .expression(let expression) = fact { return expression.location }
      if case .moduleFact(_, let location) = fact { return location }
      return nil
    }
    let lastRange = lastDef?.range ?? body.useOrHide?.keyword
    return syntaxMergeSpans(
      syntaxGetSpan(withRangeEnd(head, head.start)), syntaxGetSpan(lastRange ?? head))
  }

  private func parsePreproof() throws -> SyntaxPreproof? {
    let first = cursor
    let isProof = accept("PROOF")
    let suppression = try parseSuppression()
    let keywordStart = cursor
    if let leaf = try parseLeafProof(getLocation(tokens[first])) {
      if leaf.kind != .omitted {
        if isTlapm, let pragmas {
          var reader = SyntaxPragmaReader(
            tokens: tokens, cursor: cursor, file: pragmas.file, pragmas: pragmas)
          reader.readProofMethod(leaf, suppression)
          cursor = reader.cursor
        }
        if leaf.kind == .obvious && cursor > keywordStart + 1 {
          leaf.keyword = getRange(keywordStart).sourceRange
        }
      }
      let proof = try withRange(leaf, leaf.location, first)
      return .leaf(proof: proof, span: syntaxGetSpan(proof.keyword!), first: first, end: cursor - 1)
    }
    let token = peek()
    if token.kind != .step {
      if isProof {
        throw createUnexpected("Expected a step number but found \(describeToken(token))")
      }
      return nil
    }
    let start = cursor
    _ = try advance()
    let statementStart = cursor
    let body = accept("QED") ? SyntaxStepBody(kind: .qed) : try parseStepBody()
    let head = getRange(start)
    _ = suppression
    return .step(
      token: token, isProof: isProof, body: body, head: head,
      statement: getRange(statementStart), span: getStepSpan(head.sourceRange, body), first: first,
      start: start, end: cursor - 1)
  }

  private func createProofError(
    _ next: SyntaxToken, _ message: String, _ span: SyntaxSpan, _ ends: SyntaxProofErrorEnds,
    _ exception: String = "Proof.Parser"
  ) -> SyntaxParseError {
    let error = SyntaxParseError(
      message, reason: "\(message)\(ends.set)", line: span.start.line,
      column: span.start.column, isEnd: next.kind == .end)
    error.proofStop = span.stop
    error.proofException = exception
    error.proofPrinted = "\(message)\(ends.printed)"
    recoverableError = nil
    return error
  }

  private func nestProof(
    _ items: [SyntaxPreproof], _ index: Int, _ level: Int, _ levelSpan: SyntaxSpan
  ) throws -> SyntaxNestedProof {
    guard index < items.count else {
      return SyntaxNestedProof(proof: nil, span: levelSpan, next: index, end: nil)
    }
    let item = items[index]
    switch item {
    case .leaf(let proof, let span, _, let end):
      return SyntaxNestedProof(proof: proof, span: span, next: index + 1, end: end)
    case .step:
      guard let nested = try nestSteps(items, index, level, levelSpan) else {
        return SyntaxNestedProof(proof: nil, span: levelSpan, next: index, end: nil)
      }
      let itemFirst: Int
      if case .step(_, _, _, _, _, _, let first, _, _) = item { itemFirst = first } else {
        itemFirst = 0
      }
      let location = getLocation(tokens[itemFirst])
      location.setRange(itemFirst, nested.end)
      let proof = SyntaxProof(kind: .steps, location: location)
      proof.level = nested.level
      proof.steps = nested.steps
      return SyntaxNestedProof(proof: proof, span: nested.span, next: nested.next, end: nested.end)
    }
  }

  private func nestStep(
    _ items: [SyntaxPreproof], _ index: Int, _ level: Int, _ levelSpan: SyntaxSpan,
    _ isFirst: Bool
  ) throws -> SyntaxNestedStep? {
    guard index < items.count else {
      throw createProofError(
        peekRaw(), "Unexpected end of (sub)proof at level \(level) before QED step",
        levelSpan, syntaxNewlines)
    }
    let item = items[index]
    if case .leaf(let proof, let span, _, _) = item {
      throw createProofError(
        peekRaw(), "Expecting a proof step but found a\(syntaxLeafNames[proof.kind] ?? "") leaf proof",
        span, syntaxNewlines)
    }
    guard case .step(
      let token, let isProof, let body, let head, let statement, let span, _, let start,
      let itemEnd) = item
    else { throw createProofError(peekRaw(), "Unexpected proof item", levelSpan, syntaxNoNewlines) }
    if !isFirst && isProof {
      throw createProofError(
        peekRaw(), "PROOF keyword found in step that does not begin subproof", span,
        syntaxPrintedNewline)
    }
    let chars = Array(token.text)
    let implicit = chars.count > 1 ? chars[1] : "\0"
    if implicit == "+" && !isFirst {
      throw createProofError(
        peekRaw(), "<+> used but no subproof expected", span, syntaxPrintedNewline)
    }
    let stepLevel =
      implicit == "*" ? level - (isFirst && !isProof ? 1 : 0)
      : implicit == "+" ? level : getStepLevel(token)
    if stepLevel < level || (!isFirst && stepLevel > level) { return nil }
    let proof: SyntaxNestedProof
    if syntaxProvableSteps.contains(body.kind) {
      proof = try nestProof(items, index + 1, stepLevel + 1, span)
    } else {
      proof = SyntaxNestedProof(proof: nil, span: span, next: index + 1, end: nil)
    }
    let end = proof.end ?? itemEnd
    let location = getLocation(token)
    location.setRange(start, end)
    let proofStep = SyntaxProofStep(
      name: getStepName(token), token: token.text, body: body, head: head.sourceRange,
      statement: statement.sourceRange, proof: proof.proof, location: location)
    return SyntaxNestedStep(
      level: stepLevel, step: proofStep, isLast: body.kind == .qed,
      span: syntaxMergeSpans(span, proof.span), next: proof.next, end: end)
  }

  private func nestSteps(
    _ items: [SyntaxPreproof], _ index: Int, _ level: Int, _ levelSpan: SyntaxSpan
  ) throws -> SyntaxNestedSteps? {
    guard let first = try nestStep(items, index, level, levelSpan, true) else { return nil }
    var steps = [first.step]
    var last = first
    var span = first.span
    while !last.isLast {
      guard let following = try nestStep(
        items, last.next, last.level, SyntaxSpan(start: last.span.stop, stop: last.span.stop),
        false)
      else { return nil }
      steps.append(following.step)
      span = syntaxMergeSpans(span, following.span)
      last = following
    }
    return SyntaxNestedSteps(
      level: first.level, steps: steps, span: span, next: last.next, end: last.end)
  }

  private func addFactDefinition(
    _ module: SyntaxModule, _ name: String, _ body: SyntaxExpression,
    _ location: SyntaxSourceLocation
  ) {
    if module.definitions.contains(where: { $0.name == name }) { return }
    let definition = SyntaxDefinition(
      kind: .operatorDef, name: name, body: body, isLocal: false, isRecursive: false,
      location: location)
    module.definitions.append(definition)
  }

  private func parseFactName() throws -> String? {
    if peek().kind != .identifier || !isAt("==", 1) { return nil }
    let name = try expectIdentifier()
    _ = try advance()
    return name
  }

  private func parseTheorem(_ module: SyntaxModule) throws {
    let start = cursor
    let keyword = try advance()
    let name = try parseFactName()
    let statement: SyntaxTheoremStatement
    if isAssumeAt() {
      statement = .assumeProve(try parseAssumeProve())
    } else if isTlapm {
      let token = peekRaw()
      guard let parsed = try attempt({ try self.parseExpression() }) else {
        throw createUnexpected("Expected \"====\" but found \(describeToken(token))", token)
      }
      statement = .expression(parsed)
    } else {
      statement = .expression(try parseExpression())
    }
    if isTlapm, let pragmas {
      let owner: AnyObject
      switch statement {
      case .expression(let expression): owner = expression
      case .assumeProve(let assumeProve): owner = assumeProve
      }
      var reader = SyntaxPragmaReader(
        tokens: tokens, cursor: cursor, file: pragmas.file, pragmas: pragmas)
      reader.readOldMethod(owner)
      cursor = reader.cursor
    }
    let proof =
      isTlapm ? try parseTlapmProof() : isProofStart(peek()) ? try parseProof() : nil
    let theorem = SyntaxTheorem(
      name: name, statement: statement, proof: proof, location: getLocation(keyword))
    try withRange(theorem, theorem.location, start)
    module.theorems.append(theorem)
    module.units.append(SyntaxModuleUnit(kind: .theorem, location: theorem.location))
    module.units[module.units.count - 1].theorem = theorem
    if name == nil { return }
    if case .assumeProve = statement { return }
    if case .expression(let expression) = statement {
      addFactDefinition(module, name!, expression, theorem.location)
    }
  }

  private func parseAssumption() throws -> SyntaxAssumption {
    let start = cursor
    let keyword = try advance()
    let name = try parseFactName()
    let expression = try parseExpression()
    if isTlapm, let pragmas {
      var reader = SyntaxPragmaReader(
        tokens: tokens, cursor: cursor, file: pragmas.file, pragmas: pragmas)
      reader.readOldMethod(expression)
      cursor = reader.cursor
    }
    let location = getLocation(keyword)
    location.setRange(start, cursor - 1)
    return SyntaxAssumption(
      name: name, expression: expression, isAxiom: keyword.text == "AXIOM",
      location: location)
  }

  private func parseModuleBody() throws -> SyntaxModule {
    let moduleStart = cursor
    let location = getLocation(try expect("----"))
    try expect("MODULE")
    let name = try expectModuleName()
    try expect("----")
    let module = SyntaxModule(name: name, location: location)
    if openModules.isEmpty { table.module = name }
    openModules.append(module)
    recursiveScopes.append(Set())
    if accept("EXTENDS") {
      _ = try parseSeparated {
        let start = self.cursor
        module.extends.append(try self.expectModuleName())
        module.extendsRanges.append(self.getRange(start).sourceRange)
      }
    }
    while true {
      let tokenIndex = cursor
      let first = peek()
      let keyword = first.kind == .keyword ? first.text : nil
      switch keyword {
      case "CONSTANT", "CONSTANTS":
        let unitLocation = getLocation(try advance())
        let declarations = try parseDeclarations()
        module.constants.append(contentsOf: declarations)
        unitLocation.setRange(tokenIndex, cursor - 1)
        let unit = SyntaxModuleUnit(kind: .constants, location: unitLocation)
        unit.declarations = declarations
        module.units.append(unit)
        continue
      case "VARIABLE", "VARIABLES":
        let unitLocation = getLocation(try advance())
        let declarations = try parseSeparated { () -> SyntaxDeclaration in
          let start = self.cursor
          let innerLocation = self.getLocation(self.peek())
          let name = try self.expectIdentifier()
          innerLocation.setRange(start, self.cursor - 1)
          return SyntaxDeclaration(name: name, arity: 0, location: innerLocation)
        }
        module.variables.append(contentsOf: declarations)
        unitLocation.setRange(tokenIndex, cursor - 1)
        let unit = SyntaxModuleUnit(kind: .variables, location: unitLocation)
        unit.declarations = declarations
        module.units.append(unit)
        continue
      case "RECURSIVE":
        let unitLocation = getLocation(try advance())
        let declarations = try declareRecursive()
        unitLocation.setRange(tokenIndex, cursor - 1)
        let unit = SyntaxModuleUnit(kind: .recursive, location: unitLocation)
        unit.declarations = declarations
        module.units.append(unit)
        continue
      case "INSTANCE":
        let instance = try parseInstance(nil, [], false, getLocation(first))
        try withRange(instance, instance.location, tokenIndex)
        addDefinitionUnit(module, .instance(instance))
        continue
      case "LOCAL":
        _ = try advance()
        if isAt("INSTANCE") {
          let instance = try parseInstance(nil, [], true, getLocation(first))
          try withRange(instance, instance.location, tokenIndex)
          addDefinitionUnit(module, .instance(instance))
        } else {
          let unit = try parseDefinition(true, tokenIndex)
          addDefinitionUnit(module, unit)
        }
        continue
      default:
        break
      }
      let suppression = try parseSuppression()
      let token = peek()
      if token.kind == .moduleEnd {
        location.setRange(moduleStart, tokenIndex)
        module.recordFields = Array(Set(module.recordFields)).sorted()
        openModules.removeLast()
        recursiveScopes.removeLast()
        return module
      }
      if token.kind == .separator {
        if isAt("MODULE", 1) {
          let submodule = try parseModuleBody()
          module.modules.append(submodule)
          let unit = SyntaxModuleUnit(kind: .module, location: submodule.location)
          unit.module = submodule
          module.units.append(unit)
          try expect("====")
          continue
        }
        _ = try advance()
        continue
      }
      switch token.kind == .keyword ? token.text : nil {
      case "ASSUME", "ASSUMPTION", "AXIOM":
        let assumption = try parseAssumption()
        module.assumptions.append(assumption)
        let unit = SyntaxModuleUnit(kind: .assumption, location: assumption.location)
        unit.assumption = assumption
        module.units.append(unit)
        if let name = assumption.name {
          addFactDefinition(module, name, assumption.expression, assumption.location)
        }
        continue
      case "USE", "HIDE":
        if isAt("USE") && isAt("ONLY", 1) {
          throw createUnexpected("Expected a module unit but found \(describeToken(token))")
        }
        let use = try parseUseOrHide()
        if isTlapm, let suppression, let pragmas {
          pragmas.suppressions[ObjectIdentifier(use)] = SourceASTToken(
            text: suppression.text,
            location: Locus(
              file: pragmas.file, startLine: suppression.line, startColumn: suppression.column,
              endLine: suppression.line, endColumn: suppression.column))
        }
        module.uses.append(use)
        let unit = SyntaxModuleUnit(kind: .use, location: use.location)
        unit.use = use
        module.units.append(unit)
        continue
      default:
        break
      }
      if token.kind == .keyword && syntaxTheoremKeywords.contains(token.text) {
        try parseTheorem(module)
        continue
      }
      if tokenIndex != cursor { throw createUnexpected("Expected a module unit") }
      let unit = try parseDefinition(false)
      addDefinitionUnit(module, unit)
    }
  }

  private func addDefinitionUnit(_ module: SyntaxModule, _ unit: SyntaxDefOrInstance) {
    switch unit {
    case .instance(let instance):
      module.instances.append(instance)
      let moduleUnit = SyntaxModuleUnit(kind: .instance, location: instance.location)
      moduleUnit.instance = instance
      module.units.append(moduleUnit)
    case .definition(let definition):
      module.definitions.append(definition)
      let moduleUnit = SyntaxModuleUnit(kind: .definition, location: definition.location)
      moduleUnit.definition = definition
      module.units.append(moduleUnit)
    }
  }

  func parseModuleBodyEntry() throws -> SyntaxModule {
    let module = try parseModuleBody()
    try checkAfterModule()
    return module
  }

  func parseAllTopLevelModulesEntry() throws -> [SyntaxModule] {
    var modules = [try parseModuleBody()]
    while accept("====") {
      guard isAt("----") else { break }
      modules.append(try parseModuleBody())
    }
    try checkAfterModule()
    return modules
  }

  private func checkAfterModule() throws {
    if let pragma = incompletePragma {
      throw createError("Unterminated pragma", pragma)
    }
    if isKeywordModuleName, let sanyError = getSanyParseError(source) {
      throw SyntaxParseError(sanyError)
    }
  }

  private var isTlapm: Bool { mode == .tlapm }
}

func parse(
  _ source: String, _ mode: SyntaxParseMode = .tlc, sourceTokens: [SyntaxToken]? = nil,
  pragmas: Pragmas? = nil
) throws -> SyntaxModule {
  try PhaseTiming.measure("syntax.tree") {
    let parser = try SyntaxParser(
      source: source, mode: mode, sourceTokens: sourceTokens, pragmas: pragmas)
    return try parser.parseModuleBodyEntry()
  }
}

func parseModule(_ source: String, pragmas: Pragmas? = nil) throws -> SyntaxModule {
  try parse(source, pragmas == nil ? .tlc : .tlapm, pragmas: pragmas)
}


func parseModules(_ source: String) throws -> [SyntaxModule] {
  let cache = CheckSession.current.parsedSources
  let key = Data(source.utf8)
  if let modules = cache?.modules[key] { return modules }
  let modules = try PhaseTiming.measure("syntax.tree") {
    let parser = try SyntaxParser(source: source, mode: .tlc, sourceTokens: nil)
    return try parser.parseAllTopLevelModulesEntry()
  }
  cache?.modules[key] = modules
  return modules
}
