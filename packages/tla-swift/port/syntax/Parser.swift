import Foundation

enum ParseMode {
  case tlc
  case sany
  case tlapm
}

private struct Precedence {
  let low: Int
  let high: Int
}

private struct InfixOperator {
  let text: String
  let low: Int
  let high: Int
  let isAssociative: Bool
}

private struct RangedName {
  let name: String
  let range: TokenRange
}

private struct Span {
  var start: Point
  var stop: Point
}

private enum TlapmFixity {
  case prefix
  case infix
  case postfix
}

private struct TlapmOperator {
  let name: String
  let low: Int
  let high: Int
  let start: Int
  let end: Int
  let fixity: TlapmFixity
  let isLeft: Bool
  let apply: ([Expression], Int) -> Expression
}

private enum TlapmItem {
  case expression(Expression)
  case op(TlapmOperator)
}

private enum Preproof {
  case leaf(proof: Proof, span: Span, first: Int, end: Int)
  case step(
    token: Token, isProof: Bool, body: StepBody, head: TokenRange,
    statement: TokenRange, span: Span, first: Int, start: Int, end: Int)
}

private struct NestedProof {
  var proof: Proof?
  var span: Span
  var next: Int
  var end: Int?
}

private struct NestedStep {
  var level: Int
  var step: ProofStep
  var isLast: Bool
  var span: Span
  var next: Int
  var end: Int
}

private struct NestedSteps {
  var level: Int
  var steps: [ProofStep]
  var span: Span
  var next: Int
  var end: Int
}

private enum DefOrInstance {
  case definition(Definition)
  case instance(Instance)
}

private enum NewMethodSetting {
  case defaultValue
  case string(String)
  case float(Double)
}

private let postfixPrecedence = Precedence(low: 15, high: 15)
private let functionPrecedence = Precedence(low: 16, high: 16)
private let negationPrecedence = 12

private func createInfix(
  _ text: String, _ low: Int, _ high: Int, _ isAssociative: Bool
) -> (String, InfixOperator) {
  (text, InfixOperator(text: text, low: low, high: high, isAssociative: isAssociative))
}

private let relations = [
  "=", "#", "<", ">", "<=", ">=", "\\in", "\\notin", "\\subseteq", "\\subset",
  "\\supseteq", "\\supset", "\\sqsubseteq", "\\sqsupseteq", "\\sqsubset", "\\sqsupset",
  "\\prec", "\\preceq", "\\succ", "\\succeq", "\\sim", "\\simeq", "\\approx", "\\cong",
  "\\asymp", "\\doteq", "\\propto", "\\ll", "\\gg", "|-", "-|", "|=", "=|", ":=", "::=",
]

private let infixOperators: [String: InfixOperator] = {
  var entries: [(String, InfixOperator)] = [
    createInfix("=>", 1, 1, false),
    createInfix("<=>", 2, 2, false),
    createInfix("~>", 2, 2, false),
    createInfix("-+->", 2, 2, false),
    createInfix("/\\", 3, 3, true),
    createInfix("\\/", 3, 3, true),
  ]
  entries.append(contentsOf: relations.map { createInfix($0, 5, 5, false) })
  entries.append(contentsOf: [
    createInfix("\\cdot", 5, 14, true),
    createInfix("@@", 6, 6, true),
    createInfix(":>", 7, 7, false),
    createInfix("<:", 7, 7, false),
    createInfix("\\cup", 8, 8, true),
    createInfix("\\cap", 8, 8, true),
    createInfix("\\", 8, 8, false),
    createInfix("..", 9, 9, false),
    createInfix("...", 9, 9, false),
    createInfix("##", 9, 13, true),
    createInfix("$", 9, 13, true),
    createInfix("$$", 9, 13, true),
    createInfix("??", 9, 13, true),
    createInfix("!!", 9, 13, false),
    createInfix("\\sqcap", 9, 13, true),
    createInfix("\\sqcup", 9, 13, true),
    createInfix("\\uplus", 9, 13, true),
    createInfix("\\wr", 9, 14, false),
    createInfix("+", 10, 10, true),
    createInfix("++", 10, 10, true),
    createInfix("(+)", 10, 10, true),
    createInfix("\\oplus", 10, 10, true),
    createInfix("%", 10, 11, false),
    createInfix("%%", 10, 11, true),
    createInfix("|", 10, 11, true),
    createInfix("||", 10, 11, true),
    createInfix("\\X", 10, 13, false),
    createInfix("-", 11, 11, true),
    createInfix("--", 11, 11, true),
    createInfix("(-)", 11, 11, true),
    createInfix("\\ominus", 11, 11, true),
    createInfix("*", 13, 13, true),
    createInfix("**", 13, 13, true),
    createInfix("/", 13, 13, false),
    createInfix("//", 13, 13, false),
    createInfix("\\div", 13, 13, false),
    createInfix("\\o", 13, 13, true),
    createInfix("(.)", 13, 13, true),
    createInfix("\\odot", 13, 13, true),
    createInfix("(/)", 13, 13, false),
    createInfix("\\oslash", 13, 13, false),
    createInfix("(\\X)", 13, 13, true),
    createInfix("\\otimes", 13, 13, true),
    createInfix("&", 13, 13, true),
    createInfix("&&", 13, 13, true),
    createInfix("\\star", 13, 13, true),
    createInfix("\\bullet", 13, 13, true),
    createInfix("\\bigcirc", 13, 13, true),
    createInfix("^", 14, 14, false),
    createInfix("^^", 14, 14, false),
  ])
  return Dictionary(uniqueKeysWithValues: entries)
}()

private let prefixPrecedence: [String: Precedence] = [
  "~": Precedence(low: 4, high: 4),
  "[]": Precedence(low: 4, high: 15),
  "<>": Precedence(low: 4, high: 15),
  "ENABLED": Precedence(low: 4, high: 15),
  "UNCHANGED": Precedence(low: 4, high: 15),
  // Deviation from SANY 1.7.4: it gives SUBSET, UNION and DOMAIN precedence 10-13, not the documented 8-8 and 9-9, so it reads SUBSET 1..2 as (SUBSET 1)..2.
  "SUBSET": Precedence(low: 8, high: 8),
  "UNION": Precedence(low: 8, high: 8),
  "DOMAIN": Precedence(low: 9, high: 9),
  "-": Precedence(low: negationPrecedence, high: negationPrecedence),
  "-.": Precedence(low: negationPrecedence, high: negationPrecedence),
]

private let postfixOperators: Set<String> = ["^+", "^*", "^#"]
private let definablePostfixOperators = postfixOperators.union(["'"])
private let prefixOperatorReferences: Set<String> = ["-", "~", "-."]
private let circledOperators: Set<String> = ["+", "-", "/", "\\X"]
private let selectorSymbols: Set<String> = ["<<", ">>", ":", "@", "("]
// Deviation from SANY: TLAplusParser#OpOrExpr's lookahead omits PROPOSITION, LEMMA and COROLLARY, so SANY parses an operator argument before them as an expression.
private let unitKeywords: Set<String> = [
  "ASSUME", "ASSUMPTION", "AXIOM", "CONSTANT", "CONSTANTS", "COROLLARY", "INSTANCE",
  "LEMMA", "LOCAL", "PROPOSITION", "RECURSIVE", "THEOREM", "VARIABLE", "VARIABLES",
]
private let theoremKeywords: Set<String> = ["THEOREM", "LEMMA", "COROLLARY", "PROPOSITION"]
private let proofStarts: Set<String> = ["BY", "PROOF", "OBVIOUS", "OMITTED"]
private let provableSteps: Set<StepBodyKind> = [.qed, .pick, .caseOf, .assertion]
private let unnamedStepLabels: Set<String> = ["", "*", "-"]
private let factKeywords: Set<String> = [
  "CASE", "CHOOSE", "DOMAIN", "ENABLED", "IF", "LAMBDA", "LET", "MODULE", "SF_", "SUBSET",
  "UNCHANGED", "UNION", "WF_",
]
private let newSymbolLevels: [String: SymbolLevel] = [
  "CONSTANT": .constant, "CONSTANTS": .constant, "VARIABLE": .variable,
  "VARIABLES": .variable, "STATE": .state, "ACTION": .action, "ACTIONS": .action,
  "TEMPORAL": .temporal, "TEMPORALS": .temporal,
]
private let newSymbolStarts = Set(["NEW"]).union(newSymbolLevels.keys)
private let openingBrackets: Set<String> = ["(", "[", "{", "<<"]
private let closingBrackets: Set<String> = [")", "]", "}", ">>", "]_", ">>_"]
private let builtinConstants: Set<String> = ["TRUE", "FALSE", "BOOLEAN", "STRING"]
private let noOffside = -1
private let tlapmAtomStarts: Set<String> = [
  "(", "[", "{", "<<", "@", "\\A", "\\E", "\\AA", "\\EE", "IF", "CASE", "LET", "CHOOSE",
  "LAMBDA", "WF_", "SF_",
]

private let tlapmPunctuation: Set<String> = [
  ",", ".", "_", "(", ")", "[", "]", "{", "}", "<<", ">>", "]_", ">>_", "==", "!", "@", ":",
  "::", ";", "->", "<-", "|->", "\\A", "\\AA", "\\E", "\\EE", "\\forall", "\\exists",
  "WF_", "SF_", "(*{", "}*)",
]

private func isChainExpression(_ expression: Expression) -> Bool {
  expression.kind == .product
    || ((expression.kind == .and || expression.kind == .or) && expression.isBulleted != true)
}

private func isOperatorExpression(_ expression: Expression) -> Bool {
  if expression.kind == .prime || isChainExpression(expression) { return true }
  guard expression.kind == .apply, let name = expression.operatorName else { return false }
  if expression.args.count == 2 { return infixOperators[name] != nil }
  return postfixOperators.contains(name)
}

private func isJunction(_ text: String) -> Bool { text == "/\\" || text == "\\/" }

private func isBullet(_ token: Token) -> Bool {
  token.kind == .operatorToken && isJunction(token.text)
    && token.spelling != "\\land" && token.spelling != "\\lor"
}

private func isPrefixName(_ text: String) -> Bool {
  text != "-" && prefixPrecedence[text] != nil
}

private func getExpressionPrefix(_ token: Token) -> Precedence? {
  guard token.kind == .operatorToken || token.kind == .keyword, token.text != "-." else {
    return nil
  }
  return prefixPrecedence[token.text]
}

private func isOperatorName(_ text: String) -> Bool {
  infixOperators[text] != nil || postfixOperators.contains(text) || text == "-."
}

private func getOperatorApplication(
  _ op: String, _ argument: Expression, _ location: SourceLocation
) -> Expression {
  switch op {
  case "ENABLED":
    let e = Expression(kind: .enabled, location: location)
    e.expression = argument
    return e
  case "UNCHANGED":
    let e = Expression(kind: .unchanged, location: location)
    e.expression = argument
    return e
  case "[]":
    let e = Expression(kind: .always, location: location)
    e.expression = argument
    return e
  case "<>":
    let e = Expression(kind: .eventually, location: location)
    e.expression = argument
    return e
  case "'":
    let e = Expression(kind: .prime, location: location)
    e.expression = argument
    return e
  default:
    let e = Expression(kind: .apply, location: location)
    e.operatorName = op
    e.args = [argument]
    return e
  }
}

private func comparePoints(_ left: Point, _ right: Point) -> Int {
  left.line - right.line != 0 ? left.line - right.line : left.column - right.column
}

private func mergeSpans(_ left: Span, _ right: Span) -> Span {
  Span(
    start: comparePoints(left.start, right.start) <= 0 ? left.start : right.start,
    stop: comparePoints(left.stop, right.stop) >= 0 ? left.stop : right.stop)
}

private func getSpan(_ range: SourceRange) -> Span {
  Span(
    start: Point(line: range.start.line, column: range.start.column),
    stop: Point(line: range.end.line, column: range.end.column + 1))
}

private struct ProofErrorEnds {
  let printed: String
  let set: String
}

private let noNewlines = ProofErrorEnds(printed: "", set: "")
private let printedNewline = ProofErrorEnds(printed: "\n", set: "")
private let newlines = ProofErrorEnds(printed: "\n", set: "\n")

private let leafNames: [ProofKind: String] = [
  .obvious: "n OBVIOUS", .omitted: "n OMITTED", .by: " BY",
]

private final class ParserTable: PositionTable {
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

nonisolated(unsafe) let parenthesizedRanges = WeakMap<Expression, SourceRange>()

func getDefEntryBinder(_ expression: Expression) -> Expression? {
  if parenthesizedRanges.has(expression) { return nil }
  let name: String?
  let range: SourceRange?
  switch expression.kind {
  case .unboundedQuantifier:
    name = expression.names?.first
    range = expression.nameRanges?.first
  case .choose where expression.pattern?.kind == .name:
    name = expression.pattern?.name
    range = expression.pattern?.ranges?.first
  case .setFilter where expression.bound?.pattern.kind == .name:
    name = expression.bound?.pattern.name
    range = expression.bound?.pattern.ranges?.first
  default: return nil
  }
  guard let name, let range else { return nil }
  let identifier = Expression(
    kind: .identifier,
    location: Point(line: range.start.line, column: range.start.column, range: range))
  identifier.name = name
  return identifier
}

struct AtStep {
  let operatorName: String
  let at: Expression
  let right: Expression
}

func getAtSteps(_ steps: [ProofStep]) -> OrderedMap<ObjectIdentifier, AtStep> {
  let atSteps = OrderedMap<ObjectIdentifier, AtStep>()
  var isPreviousInfix = false
  for step in steps {
    let body = step.body
    guard body.kind == .assertion, case .expression(let statement) = body.statement else {
      isPreviousInfix = false
      continue
    }
    // SANY keeps the right side of the step before a SUFFICES step for an @ after it.
    if body.isSuffices { continue }
    var infix: (operatorName: String, operands: [Expression])?
    if !parenthesizedRanges.has(statement) {
      if statement.kind == .apply && statement.args.count == 2 && statement.argumentsRange == nil {
        infix = (statement.operatorName!, statement.args)
      } else if (statement.kind == .and || statement.kind == .or) && statement.isBulleted != true {
        infix = (statement.kind == .and ? "\\land" : "\\lor", statement.operands)
      }
    }
    if isPreviousInfix, let infix, infix.operands.count == 2, infix.operands[0].kind == .exceptAt,
      !parenthesizedRanges.has(infix.operands[0])
    {
      atSteps.set(
        ObjectIdentifier(step),
        AtStep(
          operatorName: infix.operatorName, at: infix.operands[0], right: infix.operands[1]))
    }
    isPreviousInfix = infix != nil
  }
  return atSteps
}

/// The lines of a text without one last line break, where \r\n, \r and \n each end a line.
private func getLines(_ source: String) -> [String] {
  var lines: [String] = []
  var line = String.UnicodeScalarView()
  var isAfterReturn = false
  for scalar in source.unicodeScalars {
    if scalar == "\n" && isAfterReturn {
      isAfterReturn = false
      continue
    }
    isAfterReturn = scalar == "\r"
    if scalar == "\r" || scalar == "\n" {
      lines.append(String(line))
      line = String.UnicodeScalarView()
    } else {
      line.append(scalar)
    }
  }
  if lines.isEmpty || !line.isEmpty { lines.append(String(line)) }
  return lines
}

// TLC's markers use Java's `.`, which excludes \u0085, \u2028 and \u2029, and Java's \s, which matches only ASCII whitespace.
func getMonolithSection(_ source: String, _ isStart: (String) -> Bool) -> (
  lines: [String], isEnded: Bool
)? {
  let lines = getLines(source)
  guard let start = lines.firstIndex(where: isStart) else { return nil }
  let end = lines[(start + 1)...].firstIndex { line in
    line.hasPrefix("====")
      && !line.unicodeScalars.contains { $0 == "\u{85}" || $0 == "\u{2028}" || $0 == "\u{2029}" }
  }
  return (Array(lines[start..<(end.map { $0 + 1 } ?? lines.count)]), end != nil)
}

private let monolithModule = createPattern(
  "\\A-{4,}[ \\t\\x0B\\f]*MODULE[ \\t\\x0B\\f]+([A-Za-z0-9_]+)[ \\t\\x0B\\f]*-{3,}\\z")

func extractModule(_ source: String, _ name: String) -> String? {
  let section = getMonolithSection(source) { line in
    let text = line as NSString
    let match = monolithModule.firstMatch(
      in: line, range: NSRange(location: 0, length: text.length))
    return match.map { text.substring(with: $0.range(at: 1)) == name } ?? false
  }
  return section.map { "\($0.lines.joined(separator: "\n"))\n" }
}

final class Parser {
  let pragmas: Pragmas
  private let source: String
  private let mode: ParseMode
  private let tokens: [Token]
  private var cursor = 0
  private var offsideColumns: [Int] = []
  private var lastOperator: Precedence? = nil
  private var precedingOperator: Precedence? = nil
  private var recursiveScopes: [Set<String>] = []
  private var openModules: [Module] = []
  private var recoverableError: TlaSyntaxError? = nil
  private var restoreToken: Token? = nil
  private var table: ParserTable
  private var tokenRanges: [TokenRange?] = []
  private var lastArgumentsRange: TokenRange? = nil
  private var proofLevels: [Int] = []
  private var incompletePragma: Token? = nil
  private var didReachTab = false
  private var isKeywordModuleName = false

  init(source: String, mode: ParseMode, sourceTokens: [Token]?, pragmas: Pragmas? = nil) throws {
    self.source = source
    self.mode = mode
    self.pragmas = pragmas ?? createPragmas("")
    let isTlapmMode = mode == .tlapm
    let raw = try sourceTokens ?? tokenize(source, isTlapm: isTlapmMode)
    tokens = isTlapmMode ? raw : raw.map(readAtAsIdentifier)
    table = ParserTable(count: tokens.count)
    for index in 0..<tokens.count {
      let token = tokens[index]
      table.lines[index] = Int32(token.line)
      table.columns[index] = Int32(
        mode == .tlapm && token.kind == .string ? token.endColumn : token.column)
      table.endColumns[index] = Int32(token.endColumn)
    }
    tokenRanges = [TokenRange?](repeating: nil, count: tokens.count)
  }

  private var lastIndex: Int { tokens.count - 1 }
  private var endToken: Token { tokens[lastIndex] }

  private func isRecursiveName(_ name: String) -> Bool {
    recursiveScopes.last?.contains(name) ?? false
  }

  private func getLocation(_ token: Token) -> TokenLocation {
    TokenLocation(
      line: token.line,
      column: isTlapm && token.kind == .string ? token.endColumn : token.column, table: table)
  }

  private func getRange(_ startIndex: Int, _ endIndex: Int? = nil) -> TokenRange {
    let end = endIndex ?? cursor - 1
    if startIndex == end, let cached = tokenRanges[startIndex] { return cached }
    let range = TokenRange(
      module: table.module, table: table, startToken: startIndex, endToken: end)
    if startIndex == end { tokenRanges[startIndex] = range }
    return range
  }

  private func getTokenLocation(_ location: SourceLocation) throws -> TokenLocation {
    guard let tokenLocation = location as? TokenLocation else {
      throw createError("The parser gives a range only to a location that it made")
    }
    return tokenLocation
  }

  @discardableResult
  private func withRange<T>(
    _ node: T, _ location: SourceLocation, _ startIndex: Int,
    _ endIndex: Int? = nil
  ) throws -> T {
    try getTokenLocation(location).setRange(startIndex, endIndex ?? cursor - 1)
    return node
  }

  private func ensureExpressionRange(_ expression: Expression, _ start: Int) throws
    -> Expression
  {
    try getTokenLocation(expression.location).range != nil
      ? expression
      : withRange(expression, expression.location, start)
  }

  private func peekRaw(_ offset: Int = 0) -> Token {
    let index = cursor + offset
    if index < lastIndex { return tokens[index] }
    didReachTab = endToken.spelling == "\t"
    return endToken
  }

  private func peek(_ offset: Int = 0) -> Token {
    let token = peekRaw(offset)
    guard let offsideColumn = offsideColumns.last, offsideColumn != noOffside,
      token.kind != .end
    else { return token }
    if token.column <= offsideColumn {
      return Token(
        kind: .end, text: "", spelling: token.spelling, line: token.line, column: token.column,
        endColumn: token.endColumn)
    }
    return token
  }

  private func describeToken(_ token: Token) -> String {
    token.kind == .end ? "end of input" : toJsonText(token.text)
  }

  private func getPreviousEnd(_ position: Point) -> Point {
    var previous: Token? = nil
    for token in tokens.reversed()
    where token.kind != .end
      && (token.line < position.line
        || (token.line == position.line && token.column < position.column))
    {
      previous = token
      break
    }
    if let previous { return Point(line: previous.line, column: previous.endColumn + 1) }
    return position
  }

  private func createError(
    _ message: String, _ token: Token? = nil,
    _ unexpected: Token? = nil
  ) -> TlaSyntaxError {
    let token = token ?? peekRaw()
    let isEnd =
      didReachTab || (token.line == endToken.line && token.column == endToken.column)
    let error = TlaSyntaxError(
      "\(message) at line \(token.line), column \(token.column)",
      failure: getFailure(message, token, isEnd, unexpected))
    recoverableError = error
    return error
  }

  // tlapm reports a failure after the last token it read before the outermost attempt around it.
  private func getFailure(
    _ message: String, _ token: Token, _ isEnd: Bool, _ unexpected: Token?
  ) -> SyntaxFailure {
    if !isTlapm {
      return SyntaxFailure(
        reason: message, line: token.line, column: token.column, isEnd: isEnd)
    }
    let reason = unexpected.map { "Unexpected \(getTlapmName($0))" } ?? message
    if let restoreToken {
      return SyntaxFailure(
        reason: reason, line: restoreToken.line, column: restoreToken.endColumn + 1, isEnd: isEnd)
    }
    guard let unexpected else {
      return SyntaxFailure(reason: reason, line: token.line, column: token.column, isEnd: isEnd)
    }
    let position = getPreviousEnd(Point(line: unexpected.line, column: unexpected.column))
    return SyntaxFailure(
      reason: reason, line: position.line, column: position.column, isEnd: isEnd)
  }

  private func isTlapmKeyword(_ token: Token) -> Bool {
    isTlapm && (token.kind == .keyword || builtinConstants.contains(token.text))
  }

  private func getTlapmName(_ token: Token) -> String {
    if token.kind == .end { return "EOF" }
    if token.kind == .string { return "\"\(token.text)\"" }
    if token.text.range(of: "^-{4,}$", options: .regularExpression) != nil { return "----" }
    if token.text.range(of: "^={4,}$", options: .regularExpression) != nil { return "====" }
    let spelling = token.spelling ?? token.text
    if tlapmPunctuation.contains(token.text) || token.kind == .number
      || token.kind == .decimal || token.kind == .step
    {
      return spelling
    }
    if isTlapmKeyword(token) && prefixPrecedence[token.text] == nil {
      return "keyword \(token.text)"
    }
    return token.kind == .identifier ? "identifier \(token.text)" : "operator \(spelling)"
  }

  private func createUnexpected(_ message: String, _ token: Token? = nil) -> TlaSyntaxError {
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
    } catch let error as TlaSyntaxError where error === recoverableError {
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

  // Deviation from SANY: TLAplusParser#belchDEF reads a field named THEOREM, AXIOM, DOMAIN or a like keyword as that keyword, so SANY rejects the definition after it.
  private func isFieldName(_ token: Token) -> Bool {
    if token.kind == .identifier { return true }
    if token.kind != .keyword {
      return !isTlapm && token.kind == .operatorToken && token.text == "_"
    }
    return !isTlapm
      || (!tlapmPunctuation.contains(token.text)
        && prefixPrecedence[token.text] == nil)
  }

  private func isAt(_ text: String, _ offset: Int = 0) -> Bool {
    let token = peek(offset)
    return token.text == text && token.kind != .string && token.kind != .end
  }

  // SANY's lexer reads a [] right before ASSUME or PROVE as one token, []ASSUME or []PROVE; tlapm has neither.
  private func isBoxAt(_ keyword: String, _ offset: Int = 0) -> Bool {
    if isTlapm { return false }
    let box = peek(offset)
    guard box.kind == .operatorToken, box.text == "[]" else { return false }
    let next = peek(offset + 1)
    return next.kind == .keyword && next.text == keyword && next.line == box.line
      && next.column == box.endColumn + 1
  }

  private func isAssumeAt(_ offset: Int = 0) -> Bool {
    isAt("ASSUME", offset) || isBoxAt("ASSUME", offset)
  }

  private func advance() throws -> Token {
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
  private func expect(_ text: String) throws -> Token {
    if !accept(text) {
      throw createUnexpected("Expected \(toJsonText(text)) but found \(describeToken(peek()))")
    }
    return tokens[cursor - 1]
  }

  private func expectExpressionIdentifier() throws -> String {
    let token = peek()
    if token.kind != .identifier {
      throw createUnexpected("Expected an identifier but found \(describeToken(token))")
    }
    if isTlapmKeyword(token) { throw createUnexpected("Unexpected keyword \(token.text)") }
    cursor += 1
    return token.text
  }

  private func rejectAt(_ use: String, _ token: Token? = nil) throws {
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

  private func expectName() throws -> RangedName {
    let start = cursor
    let name = try expectIdentifier()
    return RangedName(name: name, range: getRange(start))
  }

  private func getNames(_ names: [RangedName]) -> ([String], [SourceRange]) {
    (names.map(\.name), names.map(\.range.sourceRange))
  }

  private func isDefinablePrefix(_ token: Token) -> Bool {
    token.kind != .string
      && (isTlapm
        ? prefixPrecedence[token.text] != nil || token.text == "\\X" : isPrefixName(token.text))
  }

  private func expectSubstitutionTarget() throws -> String {
    let token = peek()
    let isOperator =
      isDefinablePrefix(token)
      || (token.kind == .operatorToken
        && (infixOperators[token.text] != nil
          || definablePostfixOperators.contains(token.text)))
    if !isOperator { return try expectIdentifier() }
    cursor += 1
    return token.text
  }

  private func expectModuleName() throws -> String {
    if isTlapm || peek().kind == .identifier || !isFieldName(peek()) {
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

  private func parseRequiredList<T>(_ parseItem: () throws -> T) throws -> [T] {
    isTlapm
      ? try parseTlapmList(try commit(parseItem), parseItem) : try parseSeparated(parseItem)
  }

  private func isIdentifier(_ token: Token) -> Bool {
    token.kind == .identifier && !isTlapmKeyword(token)
  }

  private func isBindable(_ token: Token) -> Bool {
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

  // SANY's SBracketCases takes a tuple that holds no @ before \in for a function constructor's bound, as matchFcnConst does.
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

  private func parsePattern() throws -> BoundPattern {
    if !accept("<<") {
      let named = try expectName()
      return BoundPattern(
        kind: .name, name: named.name, names: [], ranges: [named.range.sourceRange])
    }
    let parsed = isAt(">>") ? ([], []) : try getNames(parseSeparated(expectName))
    try expect(">>")
    return BoundPattern(kind: .tuple, name: nil, names: parsed.0, ranges: parsed.1)
  }

  // tlapm's func_boundeds reads another bound only where names and \in follow the comma.
  private func parseBounds() throws -> [Bound] {
    func parseBound() throws -> [Bound] {
      let patterns = try parseSeparated(parsePattern)
      try expect("\\in")
      let set = try commit { try self.parseExpression() }
      return patterns.map { Bound(pattern: $0, set: set) }
    }
    var bounds = try parseBound()
    while isAt(",") && (!isTlapm || isBoundAhead(1)) {
      _ = try advance()
      bounds.append(contentsOf: try parseBound())
    }
    return bounds
  }

  private func parseSubscript(_ isFairness: Bool) throws -> (Expression, [Expression]) {
    let token = peek()
    if isTlapm && token.kind == .identifier && builtinConstants.contains(token.text) {
      let start = cursor
      _ = try advance()
      let constant = Expression(kind: .identifier, location: getLocation(token))
      constant.name = token.text
      return (try withRange(constant, constant.location, start), [])
    }
    let isTlapmAtom =
      isTlapm && (token.kind == .number || token.kind == .string || isAt("@"))
    if token.kind == .identifier {
      let start = cursor
      var names: [String] = []
      var selectorRanges: [SourceRange] = []
      var lastSelector = cursor
      func parseElement(_ isApplicable: Bool) throws -> [Expression] {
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
      let sub: Expression
      if argumentCounts.allSatisfy({ $0 == 0 }) {
        if name == "@" {
          sub = Expression(kind: .exceptAt, location: location)
        } else {
          sub = Expression(kind: .identifier, location: location)
          sub.name = name
        }
      } else {
        sub = Expression(kind: .apply, location: location)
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

  private func isDefinitionAhead(_ operatorToken: Token) -> Bool {
    let token = peek(1)
    let next = peek(2)
    if token.kind == .identifier && next.text == "==" { return true }
    if token.line == operatorToken.line { return false }
    return token.text == "-." || isDefinitionStart(1)
  }

  private func isStandalone(_ operatorToken: Token) -> Bool {
    let token = peek(1)
    return token.kind == .end || token.kind == .moduleEnd || token.kind == .separator
      || isAt(",", 1) || isAt(")", 1)
      || (token.kind == .keyword && unitKeywords.contains(token.text))
      || isDefinitionAhead(operatorToken)
  }

  private func isCircledOperator(_ token: Token) -> Bool {
    if !circledOperators.contains(token.text) { return false }
    let open = peek(-1)
    let close = peek(1)
    return open.text == "(" && open.line == token.line
      && open.endColumn + 1 == token.column && close.text == ")"
      && close.line == token.line && close.column == token.endColumn + 1
  }

  private func parseArgument() throws -> Expression {
    let token = peek()
    let isOperator =
      token.kind == .operatorToken
      && (infixOperators[token.text] != nil
        || prefixOperatorReferences.contains(token.text))
    let isPrefix = token.kind != .string && prefixPrecedence[token.text] != nil
    let isPostfix =
      token.kind == .operatorToken
      && definablePostfixOperators.contains(token.text)
    if (isOperator || isPrefix || isPostfix) && isStandalone(token) {
      if isTlapm && (isPrefix || isCircledOperator(token)) {
        throw createError("incomplete expression", token)
      }
      if !isTlapm && token.text == "\\X" && token.spelling != "×" {
        throw createError("\\X may not be used as an infix operator", token)
      }
      cursor += 1
      let location = getLocation(token)
      if isOperator || postfixOperators.contains(token.text) {
        let reference = Expression(kind: .operatorReference, location: location)
        reference.operatorName = token.text
        reference.spelling = token.spelling
        return try withRange(reference, location, cursor - 1)
      }
      let argument = Expression(kind: .identifier, location: location)
      argument.name = getArgumentName(0)
      let lambda = Expression(kind: .lambda, location: getLocation(token))
      lambda.params = [argument.name!]
      lambda.operatorName = token.text
      lambda.body = getOperatorApplication(token.text, argument, location)
      return try withRange(lambda, lambda.location, cursor - 1)
    }
    if isAt("LAMBDA") {
      let start = cursor
      _ = try advance()
      let params = try getNames(parseSeparated(expectName))
      try expect(":")
      let body = try parseExpression()
      let lambda = Expression(kind: .lambda, location: getLocation(token))
      lambda.params = params.0
      lambda.paramRanges = params.1
      lambda.body = body
      return try withRange(lambda, lambda.location, start)
    }
    if !isTlapm { return try parseExpression() }
    // tlapm's oparg reads an operator where an expression doesn't start, and fails otherwise.
    if let argument = try attempt({ try parseExpression() }) { return argument }
    throw createUnexpected("Unexpected \(describeToken(peek()))")
  }

  private func parseOptionalList<T>(_ parseList: () throws -> [T]) throws -> [T]? {
    if !isAt("(") { return nil }
    return isTlapm ? try attempt(parseList) : try parseList()
  }

  private func parseArguments() throws -> [Expression] {
    try withBracketLayout { () throws -> [Expression] in
      let start = cursor
      try expect("(")
      let args = try parseRequiredList(parseArgument)
      try expect(")")
      lastArgumentsRange = getRange(start)
      return args
    }
  }

  private func parseJunctionList() throws -> Expression {
    let bullet = try advance()
    offsideColumns.append(bullet.column)
    var operands = [try parseExpression()]
    func parseItems() throws {
      while isBullet(peekRaw()) && peekRaw().text == bullet.text
        && peekRaw().column == bullet.column
      {
        cursor += 1
        operands.append(try parseExpression())
      }
    }
    if isTlapm { try commit(parseItems) } else { try parseItems() }
    offsideColumns.removeLast()
    let expression = Expression(
      kind: bullet.text == "/\\" ? .and : .or,
      location: getLocation(bullet))
    expression.operands = operands
    expression.isBulleted = true
    return expression
  }

  private func parseBracket(_ start: Token) throws -> Expression {
    try withBracketLayout { () throws -> Expression in
      let location = getLocation(start)
      let field = peek()
      let isName = isFieldName(field)
      let isRecord = isName && isAt("|->", 1)
      if isRecord || ((isTlapm ? isName : field.kind == .identifier) && isAt(":", 1)) {
        let first = cursor
        let fields = try parseRequiredList { () throws -> RecordField in
          let fieldStart = self.cursor
          let token = self.peek()
          let fieldLocation = self.getLocation(token)
          let isIdentifierRequired =
            isTlapm
            ? !self.isFieldName(token) : fieldStart != first || token.kind == .identifier
          let name = isIdentifierRequired ? try self.expectIdentifier() : try self.advance().text
          self.openModules[self.openModules.count - 1].recordFields.append(name)
          try self.expect(isRecord ? "|->" : ":")
          let value =
            isRecord ? try self.commit { try self.parseExpression() } : try self.parseExpression()
          fieldLocation.setRange(fieldStart, self.cursor - 1)
          return RecordField(name: name, value: value, location: fieldLocation)
        }
        try expect("]")
        let expression = Expression(kind: isRecord ? .record : .recordSet, location: location)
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
          let expression = Expression(kind: .functionConstruction, location: location)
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
        let result = Expression(kind: .functionSet, location: location)
        result.domain = expression
        result.range = range
        return result
      }
      if accept("EXCEPT") {
        let updates = try parseRequiredList { () -> ExceptUpdate in
          var heirStarts = [self.cursor]
          try self.expect("!")
          enum ExceptComponent {
            case field(String)
            case index([Expression])
          }
          var components: [ExceptComponent] = []
          repeat {
            heirStarts.append(self.cursor)
            if self.accept(".") {
              // Deviation from tlapm: it discards the dot in !.[1] and accepts the update as ![1].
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
          func heirRange(_ index: Int) -> SourceRange {
            self.getRange(heirStarts[index], heirStarts[index + 1] - 1).sourceRange
          }
          var path: [ExceptPathStep] = []
          for (index, component) in components.enumerated() {
            switch component {
            case .field(let name):
              path.append(ExceptPathStep(kind: .field, name: name))
            case .index(let args):
              // Deviation from SANY: past the last heir it throws; tla-swift locates the $Tuple at the component.
              path.append(
                ExceptPathStep(
                  kind: .index, args: args,
                  tupleRange: heirRange(
                    2 * index + 1 < heirStarts.count - 1 ? 2 * index + 1 : index + 1)))
            }
          }
          return ExceptUpdate(
            path: path, value: value, range: self.getRange(heirStarts[0]).sourceRange)
        }
        try expect("]")
        let result = Expression(kind: .except, location: location)
        result.function = expression
        result.updates = updates
        return result
      }
      if !isTlapm && !isAt("]_") {
        var args = [expression]
        while accept(",") { args.append(try parseExpression()) }
        try expect("]")
        let result = Expression(kind: .bracket, location: location)
        result.args = args
        return result
      }
      try expect("]_")
      let result = Expression(kind: .boxAction, location: location)
      result.action = expression
      result.subscript = try parseSubscript(false).0
      return result
    }
  }

  private func parseSetMembership() throws -> Expression {
    let start = cursor
    let element = try parsePrefix()
    let locatedElement = try ensureExpressionRange(element, start)
    let location = getLocation(try advance())
    let apply = Expression(kind: .apply, location: location)
    apply.operatorName = "\\in"
    apply.args = [locatedElement, try commit { try self.parseExpression() }]
    return try withRange(apply, location, start)
  }

  private func parseBrace(_ start: Token) throws -> Expression {
    try withBracketLayout { () throws -> Expression in
      let location = getLocation(start)
      if accept("}") {
        return Expression(kind: .setEnumeration, location: location)
      }
      if isBoundAhead() && (peek(1).text == "\\in" || isAt("<<")) {
        let checkpoint = cursor
        let pattern = try parsePattern()
        try expect("\\in")
        let set = try commit { try self.parseExpression() }
        if accept(":") {
          let predicate = try commit { try self.parseExpression() }
          try expect("}")
          let result = Expression(kind: .setFilter, location: location)
          result.bound = Bound(pattern: pattern, set: set)
          result.predicate = predicate
          return result
        }
        cursor = checkpoint
      }
      // Deviation from SANY: TLAplusParser#matchFcnConst reads the a, e in {a, e \in S} or the <<1, 2>> in {<<1, 2>> \in S} as a bound, a bug its comment names; tla-swift reads a set enumeration, as the grammar does.
      let first =
        peek().kind == .identifier && isAt("\\in", 1)
        ? try parseSetMembership() : try parseExpression()
      // Deviation from SANY: TLAplusParser#BraceCases rejects {e \in S : x \in T} for an e that binds no name, as in {1 \in S : x \in T} or {@ \in S : x \in T}, an incorrect error its comment names; tla-swift reads a set of all.
      if accept(":") {
        let bounds = try parseBounds()
        try expect("}")
        let result = Expression(kind: .setMap, location: location)
        result.expression = first
        result.bounds = bounds
        return result
      }
      var elements = [first]
      while accept(",") { elements.append(try parseExpression()) }
      try expect("}")
      let result = Expression(kind: .setEnumeration, location: location)
      result.elements = elements
      return result
    }
  }

  private func parseTuple(_ start: Token) throws -> Expression {
    let location = getLocation(start)
    let elements = try withBracketLayout {
      isAt(">>") || isAt(">>_") ? [] : try parseSeparated { try self.parseExpression() }
    }
    if accept(">>_") {
      // Deviation from SANY: Generator#processAction reads <<A, B>>_v as <<A>>_B and throws on <<>>_v.
      if elements.count != 1 {
        throw createError("Expected a single action inside <<A>>_v", start)
      }
      let result = Expression(kind: .angleAction, location: location)
      result.action = elements[0]
      result.subscript = try commit { try self.parseSubscript(false) }.0
      return result
    }
    try expect(">>")
    // tlapm's tuple parser keeps only the location of the closing >>.
    if isTlapm { location.setRange(cursor - 1, cursor - 1) }
    let result = Expression(kind: .tuple, location: location)
    result.elements = elements
    return result
  }

  private func parseQuantifier(_ start: Token) throws -> Expression {
    let location = getLocation(start)
    let isTemporal = start.text == "\\AA" || start.text == "\\EE"
    if !isTemporal && isBoundAhead() {
      let bounds = try parseBounds()
      try expect(":")
      let result = Expression(
        kind: start.text == "\\A" ? .forall : .exists,
        location: location)
      result.bounds = bounds
      result.body = try parseExpression()
      return result
    }
    let names = try getNames(parseSeparated(expectName))
    try expect(":")
    let result = Expression(kind: .unboundedQuantifier, location: location)
    result.quantifier = start.text == "\\A" || start.text == "\\AA" ? .forall : .exists
    result.names = names.0
    result.nameRanges = names.1
    result.isTemporal = isTemporal
    result.body = try parseExpression()
    return result
  }

  private func parseCase(_ start: Token) throws -> Expression {
    var arms: [CaseArm] = []
    let location = getLocation(start)
    repeat {
      let armStart = cursor
      if accept("OTHER") {
        try expect("->")
        let other = try parseExpression()
        let result = Expression(kind: .caseOf, location: location)
        result.arms = arms
        result.other = other
        result.otherRange = getRange(armStart).sourceRange
        return result
      }
      let condition = try parseExpression()
      try expect("->")
      let body = try parseExpression()
      arms.append(CaseArm(condition: condition, body: body, range: getRange(armStart).sourceRange))
    } while !isBoxAt("PROVE") && accept("[]")
    let result = Expression(kind: .caseOf, location: location)
    result.arms = arms
    return result
  }

  private func isSelectorAhead() throws -> Bool {
    if !isAt("!") { return false }
    let next = peek(1)
    if next.kind == .identifier || next.kind == .number { return true }
    if next.kind == .operatorToken
      && (selectorSymbols.contains(next.text) || infixOperators[next.text] != nil
        || definablePostfixOperators.contains(next.text))
    {
      return true
    }
    if (next.kind == .operatorToken || next.kind == .keyword) && isPrefixName(next.text) {
      return true
    }
    if isTlapm { throw createUnexpected("Expected a selector", peekRaw(1)) }
    return false
  }

  private func parseSelector() throws -> Selector {
    let token = try advance()
    if token.kind == .number {
      return Selector(
        kind: .operand, operand: .number(Int(getNumeralValue(token.text))))
    }
    switch token.text {
    case "<<": return Selector(kind: .operand, operand: .openTuple)
    case ">>": return Selector(kind: .operand, operand: .closeTuple)
    case ":": return Selector(kind: .colon)
    case "@": return Selector(kind: .at)
    case "(":
      cursor -= 1
      return Selector(kind: .bound, args: try parseArguments())
    default:
      return Selector(
        kind: .name, name: token.text,
        args: isAt("(") ? try parseArguments() : [])
    }
  }

  private func parseSelections(
    _ name: String, _ args: [Expression], _ argumentsRange: SourceRange?,
    _ start: Int, _ location: SourceLocation
  ) throws -> Expression {
    var selectors: [Selector] = [Selector(kind: .name, name: name, args: args)]
    var selectorRanges: [SourceRange] = [getRange(start, start).sourceRange]
    var argumentRanges: [SourceRange?] = [argumentsRange]
    while try isSelectorAhead() {
      _ = try advance()
      let selectorStart = cursor
      lastArgumentsRange = nil
      let selector = try parseSelector()
      selectorRanges.append(
        selector.kind == .bound
          ? getRange(selectorStart).sourceRange : getRange(selectorStart, selectorStart).sourceRange
      )
      selectors.append(selector)
      argumentRanges.append(lastArgumentsRange?.sourceRange)
    }
    let names = selectors.compactMap { $0.kind == .name ? $0.name : nil }
    let operatorName = names.joined(separator: "!")
    let qualifiedArgs = selectors.flatMap { $0.args }
    let argumentCounts = selectors.map(\.args.count)
    if names.count < selectors.count {
      let result = Expression(kind: .subexpression, location: location)
      result.selectors = selectors
      result.selectorRanges = selectorRanges
      result.argumentRanges = argumentRanges
      return result
    }
    if qualifiedArgs.isEmpty {
      let result = Expression(kind: .identifier, location: location)
      result.name = operatorName
      result.selectorRanges = selectorRanges
      return result
    }
    let result = Expression(kind: .apply, location: location)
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

  private func parsePrimary(_ preceding: Precedence? = nil) throws -> Expression {
    let start = cursor
    let token = try advance()
    let location = getLocation(token)
    if isTlapm && token.kind == .keyword && token.text == "LAMBDA" {
      let params = try parseSeparated(expectIdentifier)
      try expect(":")
      let result = Expression(kind: .lambda, location: location)
      result.params = params
      result.body = try parseExpression()
      return result
    }
    if token.kind == .number {
      // SANY's Number() reads NUMBER_LITERAL [DOT NUMBER_LITERAL], so spaces and comments may surround the point.
      if isTlapm || !isAt(".") || peek(1).kind != .number {
        let result = Expression(kind: .number, location: location)
        result.value = getNumeralValue(token.text)
        result.text = token.text
        return result
      }
      _ = try advance()
      let fraction = try advance()
      let based = token.text.hasPrefix("\\") ? token : fraction
      // Deviation from SANY: DecimalNode throws NumberFormatException on a based part, as in \b1.1; tla-swift rejects the part as a syntax error.
      if based.text.hasPrefix("\\") {
        throw createError("Expected decimal digits but found \(based.text)", based)
      }
      let result = Expression(kind: .decimal, location: location)
      result.text = "\(token.text).\(fraction.text)"
      return result
    }
    if token.kind == .decimal {
      let result = Expression(kind: .decimal, location: location)
      result.text = token.text
      return result
    }
    if token.kind == .string {
      let result = Expression(kind: .string, location: location)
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
        let params: ([String], [SourceRange])
        if accept("(") {
          params = getNames(
            try parseSeparated {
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
        if !isTlapm, let preceding, let lastOperator, isOperatorExpression(body),
          preceding.high >= lastOperator.low
        {
          throw createError("Removing the label would change expression parsing", token)
        }
        let result = Expression(kind: .label, location: location)
        result.name = name
        result.params = params.0
        result.paramRanges = params.1
        result.head = head
        result.body = body
        return result
      }
      let args = try parseOptionalList(parseArguments)
      if try !isSelectorAhead() {
        if name == "@" && args == nil {
          return Expression(kind: .exceptAt, location: location)
        }
        if let args {
          let result = Expression(kind: .apply, location: location)
          result.operatorName = name
          result.args = args
          result.argumentsRange = lastArgumentsRange?.sourceRange
          return result
        }
        let result = Expression(kind: .identifier, location: location)
        result.name = name
        return result
      }
      return try parseSelections(
        name, args ?? [], args != nil ? lastArgumentsRange?.sourceRange : nil, start, location)
    }
    let isOperatorNamed =
      token.kind == .operatorToken
      && (isOperatorName(token.text) || (token.text == "'" && !isTlapm))
    if isOperatorNamed && isAt("(") {
      let args = try parseArguments()
      if try !isTlapm && isSelectorAhead() {
        return try parseSelections(
          token.text, args, lastArgumentsRange?.sourceRange, start, location)
      }
      // Deviation from TLC: SANY's built-in \X has no definition for TLC to evaluate, a TLC bug.
      if mode == .tlc && token.text == "\\X" && args.count == 2 {
        let result = Expression(kind: .product, location: location)
        result.factors = args
        return result
      }
      if token.text == "'" && args.count == 1 {
        let result = Expression(kind: .prime, location: location)
        result.expression = args[0]
        return result
      }
      let result = Expression(kind: .apply, location: location)
      result.operatorName = token.text
      result.spelling = token.spelling
      result.args = args
      result.argumentsRange = lastArgumentsRange?.sourceRange
      return result
    }
    if isOperatorNamed && !isTlapm {
      if try isSelectorAhead() {
        return try parseSelections(token.text, [], nil, start, location)
      }
      let result = Expression(kind: .identifier, location: location)
      result.name = token.text
      result.spelling = token.spelling
      return result
    }
    switch token.text {
    case "(":
      let expression = try withBracketLayout { try parseExpression() }
      try expect(")")
      parenthesizedRanges.set(expression, getRange(start).sourceRange)
      return expression
    case "[": return try parseBracket(token)
    case "{": return try parseBrace(token)
    case "<<": return try parseTuple(token)
    case "@": return Expression(kind: .exceptAt, location: location)
    case "\\A", "\\E", "\\AA", "\\EE": return try parseQuantifier(token)
    case "IF":
      let condition = try parseExpression()
      try expect("THEN")
      let consequent = try parseExpression()
      try expect("ELSE")
      let result = Expression(kind: .ifThenElse, location: location)
      result.condition = condition
      result.consequent = consequent
      result.alternative = try parseExpression()
      return result
    case "CASE": return try parseCase(token)
    case "LET":
      var definitions: [Definition] = []
      var instances: [Instance] = []
      var recursive: [Declaration] = []
      recursiveScopes.append(Set())
      repeat {
        if isTlapm && isAt("RECURSIVE") {
          throw createUnexpected("Unexpected keyword RECURSIVE")
        }
        if accept("RECURSIVE") {
          recursive.append(contentsOf: try declareRecursive())
          openModules[openModules.count - 1].hasRecursiveLet = true
          continue
        }
        let unit = try parseDefinition(!isTlapm && accept("LOCAL"))
        switch unit {
        case .instance(let instance): instances.append(instance)
        case .definition(let definition): definitions.append(definition)
        }
      } while !accept("IN")
      recursiveScopes.removeLast()
      let result = Expression(kind: .letIn, location: location)
      result.definitions = definitions
      if !instances.isEmpty { result.instances = instances }
      if !recursive.isEmpty { result.recursive = recursive }
      result.body = try parseExpression()
      return result
    case "CHOOSE":
      let pattern = try parsePattern()
      let set = accept("\\in") ? try parseExpression() : nil
      try expect(":")
      let result = Expression(kind: .choose, location: location)
      result.pattern = pattern
      result.set = set
      result.body = try parseExpression()
      return result
    case "WF_", "SF_":
      let parsedSubscript = try parseSubscript(true)
      let action: Expression
      if !isAt("(") && parsedSubscript.1.count == 1 {
        action = parsedSubscript.1[0]
      } else {
        action = try withBracketLayout {
          try expect("(")
          let expression = try parseExpression()
          try expect(")")
          return expression
        }
      }
      let result = Expression(
        kind: token.text == "WF_" ? .weakFairness : .strongFairness,
        location: location)
      result.subscript = parsedSubscript.0
      result.action = action
      return result
    default:
      throw createUnexpected("Unexpected \(describeToken(token))", token)
    }
  }

  private func parsePrefix() throws -> Expression {
    let preceding = precedingOperator
    precedingOperator = nil
    let token = peek()
    if isBullet(token) { return try parseJunctionList() }
    guard let prefix = getExpressionPrefix(token) else {
      return try parsePrimary(preceding)
    }
    let location = getLocation(token)
    _ = try advance()
    lastOperator = prefix
    precedingOperator = prefix
    let operand = try parseExpression(prefix.high + 1)
    let next = peek()
    let nextHigh =
      definablePostfixOperators.contains(next.text)
      ? postfixPrecedence.high : infixOperators[next.text]?.high
    if next.kind == .operatorToken, let nextHigh, nextHigh >= prefix.low {
      throw createError("Precedence conflict between \(token.text) and \(next.text)", next)
    }
    return getOperatorApplication(token.text == "-" ? "-." : token.text, operand, location)
  }

  private func getInfixApplication(
    _ token: Token, _ left: Expression, _ right: Expression,
    _ isChained: Bool, _ endIndex: Int
  ) -> Expression {
    if isJunction(token.text) {
      let prefixEnd = Point(
        line: table.getLine(endIndex), column: table.getEndColumn(endIndex))
      let kind: ExpressionKind = token.text == "/\\" ? .and : .or
      if isChained && left.kind == kind {
        left.operands.append(right)
        left.prefixEnds = (left.prefixEnds ?? []) + [prefixEnd]
        return left
      }
      let result = Expression(kind: kind, location: getLocation(token))
      result.operands = [left, right]
      result.prefixEnds = [prefixEnd]
      return result
    }
    if token.text == "\\X" {
      if isChained && left.kind == .product {
        left.factors.append(right)
        return left
      }
      let result = Expression(kind: .product, location: getLocation(token))
      result.factors = [left, right]
      return result
    }
    let result = Expression(kind: .apply, location: getLocation(token))
    result.operatorName = token.text
    result.spelling = token.spelling
    result.operatorRange = SourceRange(
      module: "", start: Point(line: token.line, column: token.column),
      end: Point(line: token.line, column: token.endColumn))
    result.args = [left, right]
    return result
  }

  private func getPostfixApplication(_ token: Token, _ operand: Expression)
    -> Expression
  {
    if token.text == "'" {
      let result = Expression(kind: .prime, location: getLocation(token))
      result.expression = operand
      return result
    }
    let result = Expression(kind: .apply, location: getLocation(token))
    result.operatorName = token.text
    result.spelling = token.spelling
    result.args = [operand]
    return result
  }

  private func parseFunctionArguments() throws -> [Expression] {
    let bracket = try advance()
    let args = try withBracketLayout { () throws -> [Expression] in
      // SANY's SBracketCases also parses a function's argument, so f[x \in S] fails as a function constructor without |->, and f[x \in S |-> e] as f next to one.
      if !isTlapm && isFunctionConstructorAhead() {
        _ = try parseBounds()
        try expect("|->")
        throw createUnexpected("Expected an operator before a function constructor", bracket)
      }
      return try parseSeparated { try parseExpression() }
    }
    _ = try withBracketLayout { try expect("]") }
    return args
  }

  private func parseSanyExpression(_ minimumPrecedence: Int) throws -> Expression {
    let start = cursor
    var left = try ensureExpressionRange(try parsePrefix(), start)
    var previous: InfixOperator? = nil
    while true {
      let token = peek()
      if token.kind != .operatorToken { break }
      if definablePostfixOperators.contains(token.text) && minimumPrecedence <= 15 {
        _ = try advance()
        lastOperator = postfixPrecedence
        let postfix = getPostfixApplication(token, left)
        left = try withRange(postfix, postfix.location, start)
        continue
      }
      if token.text == "[" {
        let location = getLocation(token)
        let args = try parseFunctionArguments()
        lastOperator = functionPrecedence
        let application = Expression(kind: .functionApplication, location: location)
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
        let access = Expression(kind: .fieldAccess, location: location)
        access.record = left
        access.field = field
        left = try withRange(access, access.location, start)
        continue
      }
      guard let infix = infixOperators[token.text], infix.low >= minimumPrecedence else {
        break
      }
      let isChained = previous?.text == infix.text
      if let previous {
        let isOverlapping = !(previous.low > infix.high || previous.high < infix.low)
        if isOverlapping && !(isChained && (infix.isAssociative || token.text == "\\X")) {
          throw createError(
            "Precedence conflict between \(previous.text) and \(token.text)", token)
        }
      }
      _ = try advance()
      if infix.low > negationPrecedence && isAt("-") {
        throw createError("Precedence conflict between \(token.text) and -", peek())
      }
      lastOperator = Precedence(low: infix.low, high: infix.high)
      precedingOperator = Precedence(low: infix.low, high: infix.high)
      let right = try parseExpression(infix.high + 1)
      let application = getInfixApplication(token, left, right, isChained, cursor - 1)
      left = try withRange(application, application.location, start)
      previous = infix
    }
    return left
  }

  private func parseExpression(_ minimumPrecedence: Int = 0) throws -> Expression {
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
    offsideColumns.append(noOffside)
    defer { offsideColumns.removeLast() }
    return try parse()
  }

  private func isTlapmAtomStart(_ token: Token) -> Bool {
    if [.number, .decimal, .string, .identifier].contains(token.kind) { return true }
    if token.kind == .step, isStepReference(token), token.text.hasPrefix("<"),
      token.text.count > 1, token.text.dropFirst().first?.isNumber == true
    {
      return true
    }
    if token.kind == .operatorToken || token.kind == .keyword {
      return tlapmAtomStarts.contains(token.text)
    }
    return false
  }

  private func getTlapmOperator(
    _ start: Int, _ fixity: TlapmFixity, _ precedence: Precedence,
    _ isLeft: Bool = false,
    _ apply: @escaping ([Expression], Int) -> Expression
  ) -> TlapmOperator {
    let token = tokens[start]
    return TlapmOperator(
      name: fixity == .prefix && token.text == "-" ? "-." : token.text,
      low: precedence.low, high: precedence.high, start: start, end: cursor - 1,
      fixity: fixity, isLeft: isLeft, apply: apply)
  }

  private func parseTlapmNonfixPostfix(_ token: Token) throws -> Expression? {
    guard token.kind == .operatorToken, definablePostfixOperators.contains(token.text),
      isAt("(", 1)
    else { return nil }
    return try attempt {
      try self.withBracketLayout {
        let start = self.cursor
        _ = try self.advance()
        _ = try self.advance()
        let operand = try self.parseExpression()
        try self.expect(")")
        let end = try self.getTokenLocation(operand.location).endToken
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

  private func parseTlapmNonfixInfix(_ token: Token) throws -> Expression? {
    guard isAt("(", 1), hasNonfixComma() else { return nil }
    return try attempt {
      try self.withBracketLayout {
        let start = self.cursor
        _ = try self.advance()
        _ = try self.advance()
        let left = try self.parseExpression()
        try self.expect(",")
        let right = try self.parseExpression()
        try self.expect(")")
        let end = try self.getTokenLocation(right.location).endToken
        let expression: Expression
        if token.text == "\\X" {
          expression = self.getInfixApplication(
            token, left, right, !parenthesizedRanges.has(left), end)
        } else {
          expression = Expression(kind: .apply, location: self.getLocation(token))
          expression.operatorName = token.text
          expression.args = [left, right]
        }
        return try self.withRange(expression, expression.location, start, end)
      }
    }
  }

  private func isTlapmOperator(_ item: TlapmItem?) -> TlapmOperator? {
    if case .op(let op) = item { return op }
    return nil
  }

  private func isTlapmOperand(_ item: TlapmItem?) -> Expression? {
    if case .expression(let expression) = item { return expression }
    return nil
  }

  private func applyTlapmOperator(_ op: TlapmOperator, _ operands: [Expression]) throws
    -> Expression
  {
    let start = min(op.start, try getTokenLocation(operands[0].location).startToken)
    let end = max(
      op.end, try getTokenLocation(operands[operands.count - 1].location).endToken)
    let applied = op.apply(operands, end)
    return try withRange(applied, applied.location, start, end)
  }

  private func reduceTlapmItems(_ stack: inout [TlapmItem]) throws {
    let right = isTlapmOperand(stack.popLast())
    let op = isTlapmOperator(stack.popLast())
    guard let right, let op else { throw createError("incomplete expression") }
    let left = op.fixity == .infix ? isTlapmOperand(stack.popLast()) : nil
    if op.fixity == .infix && left == nil { throw createError("incomplete expression") }
    stack.append(.expression(try applyTlapmOperator(op, left.map { [$0, right] } ?? [right])))
  }

  private func getPreviousOperator(_ stack: [TlapmItem]) -> TlapmOperator? {
    guard stack.count >= 2 else { return nil }
    return isTlapmOperator(stack[stack.count - 2])
  }

  private func isBelow(_ left: TlapmOperator, _ right: TlapmOperator?) -> Bool {
    guard let right else { return false }
    return left.high < right.low
  }

  private func parseTlapmItem(_ isStart: Bool) throws -> TlapmItem? {
    let start = cursor
    let token = peek()
    let isOperator = token.kind == .operatorToken || token.kind == .keyword
    let infix = isOperator ? infixOperators[token.text] : nil
    if !isStart {
      if isAt("[") {
        let location = getLocation(token)
        guard let args = try attempt({ try self.parseFunctionArguments() }) else { return nil }
        return .op(
          getTlapmOperator(start, .postfix, Precedence(low: 17, high: 17)) {
            operands, _ in
            let result = Expression(kind: .functionApplication, location: location)
            result.function = operands[0]
            result.args = args
            return result
          })
      }
      if isAt(".") && isFieldName(peek(1)) {
        let location = getLocation(token)
        _ = try advance()
        let field = try advance().text
        return .op(
          getTlapmOperator(start, .postfix, Precedence(low: 17, high: 17)) {
            operands, _ in
            let result = Expression(kind: .fieldAccess, location: location)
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
        return .op(
          getTlapmOperator(
            start, .infix, Precedence(low: infix.low, high: infix.high),
            infix.isAssociative || infix.text == "\\X"
          ) {
            operands, end in
            self.getInfixApplication(
              opToken, operands[0], operands[1],
              isChainExpression(operands[0]) && !parenthesizedRanges.has(operands[0]), end)
          })
      }
      if token.kind != .operatorToken || !definablePostfixOperators.contains(token.text) {
        return nil
      }
      if try parseTlapmNonfixPostfix(token) != nil {
        cursor = start
        return nil
      }
      _ = try advance()
      let postfixToken = token
      return .op(
        getTlapmOperator(start, .postfix, Precedence(low: 15, high: 15)) {
          operands, _ in
          self.getPostfixApplication(postfixToken, operands[0])
        })
    }
    if isBullet(token) {
      guard let junction = try attempt({ try self.parseJunctionList() }) else { return nil }
      return .expression(try ensureExpressionRange(junction, start))
    }
    if infix != nil, let nonfix = try parseTlapmNonfixInfix(token) { return .expression(nonfix) }
    if let nonfixPostfix = try parseTlapmNonfixPostfix(token) {
      return .expression(nonfixPostfix)
    }
    if let prefix = isOperator ? prefixPrecedence[token.text] : nil {
      let location = getLocation(token)
      _ = try advance()
      let prefixToken = token
      return .op(
        getTlapmOperator(start, .prefix, prefix) { operands, _ in
          getOperatorApplication(
            prefixToken.text == "-" ? "-." : prefixToken.text, operands[0], location)
        })
    }
    if !isTlapmAtomStart(token) { return nil }
    let isTransparent = token.kind == .operatorToken && openingBrackets.contains(token.text)
    let atom =
      isTransparent
      ? try attempt({ try self.parsePrimary() }) : try commit { try self.parsePrimary() }
    guard let atom else { return nil }
    return .expression(try ensureExpressionRange(atom, start))
  }

  private func parseTlapmExpression() throws -> Expression {
    try withRestorePoint {
      guard let first = try self.parseTlapmItem(true) else {
        let token = self.peekRaw()
        if token.kind == .end {
          throw self.createUnexpected("Unexpected end of expression", token)
        }
        throw self.createError(
          "required expressions(s) missing before '\(self.getTlapmName(token))'", token)
      }
      return try self.commit {
        var stack: [TlapmItem] = [first]
        while true {
          let item = try self.parseTlapmItem(self.isTlapmOperator(stack.last) != nil)
          guard let item else { break }
          if self.isTlapmOperand(item) != nil {
            stack.append(item)
            continue
          }
          if let op = self.isTlapmOperator(item), op.fixity == .prefix {
            stack.append(item)
            continue
          }
          while let op = self.isTlapmOperator(item),
            self.isBelow(op, self.getPreviousOperator(stack))
          {
            try self.reduceTlapmItems(&stack)
          }
          guard let op = self.isTlapmOperator(item) else { continue }
          let previous = self.getPreviousOperator(stack)
          let isLeftChain =
            previous?.fixity == .infix && op.fixity == .infix && op.isLeft
            && previous?.name == op.name
          // Deviation from tlapm: b91fb6c groups `x % 2 + 1` without an error, which 96391e1 fixed.
          if isLeftChain {
            try self.reduceTlapmItems(&stack)
          } else if let previous, !self.isBelow(previous, op) {
            throw self.createError(
              "ambiguous expression: operators \(previous.name) and \(op.name) have conflicting precedence; use parentheses"
            )
          }
          if op.fixity == .postfix, let operand = self.isTlapmOperand(stack.last) {
            stack.removeLast()
            let applied = try self.applyTlapmOperator(op, [operand])
            stack.append(.expression(applied))
            continue
          }
          stack.append(item)
        }
        while stack.count > 1 { try self.reduceTlapmItems(&stack) }
        guard let result = self.isTlapmOperand(stack[0]) else {
          throw self.createError("incomplete expression")
        }
        return result
      }
    }
  }

  private func parseParams() throws -> [OperatorParam] {
    _ = try advance()
    let params = try parseDeclarations()
    try expect(")")
    return params.map { OperatorParam(name: $0.name, arity: $0.arity, location: $0.location) }
  }

  private func parseBody() throws -> (Expression, SourceRange) {
    let start = cursor
    let body = try parseExpression()
    return (body, getRange(start).sourceRange)
  }

  private func readOldMethod(_ owner: AnyObject) throws {
    if !isTlapm || !isAt("(*{") || !isAt("by", 1) { return }
    let method = try attempt { () throws -> OldMethod? in
      cursor += 2
      var depth = 0
      var outer: OldMethod?
      repeat {
        _ = try expect("(")
        let name = try expectExpressionIdentifier()
        depth += 1
        if name != "zenon" && name != "isabelle" {
          guard let known = pragmas.oldNames[name] else {
            throw createUnexpected("Expected a prover method", tokens[cursor - 1])
          }
          if outer == nil { outer = OldMethod(name: known) }
          break
        }
        if name == "isabelle" {
          if peek().kind != .string { throw createUnexpected("Expected an Isabelle tactic") }
          let tactic = try advance().text
          if outer == nil { outer = OldMethod(name: name, tactic: tactic) }
        }
        if outer == nil { outer = OldMethod(name: name) }
        let number = peek()
        if number.kind == .number || number.kind == .decimal {
          cursor += 1
          if depth == 1 { outer!.timeout = getNumeralValue(number.text) }
        }
        if name == "isabelle" { break }
      } while isAt("(")
      while depth > 0 {
        _ = try expect(")")
        depth -= 1
      }
      _ = try expect("}*)")
      return outer
    }
    if let method = method ?? nil { pragmas.methods.set(owner, method) }
  }

  private func readProofMethod(_ owner: AnyObject, _ suppression: Token?) throws {
    if isTlapm, let suppression { pragmas.suppressions.set(owner, suppression) }
    try readOldMethod(owner)
  }

  private func parseNewMethod(_ file: String) throws -> [[PragmaSetting]] {
    func parseValue() throws -> PragmaValue {
      let token = peek()
      if accept("@") { return .default }
      if token.kind == .string { return .string(try advance().text) }
      if token.kind == .number || token.kind == .decimal {
        return .float(getNumeralValue(try advance().text))
      }
      throw createUnexpected("Expected a method value")
    }
    func parseSetting() throws -> PragmaSetting {
      let hint = try expectIdentifier()
      let token = tokens[cursor - 1]
      _ = try expect(":")
      return PragmaSetting(
        hint: hint, value: try commit(parseValue),
        location: Locus(
          file: file, startLine: token.line, startColumn: token.column, endLine: token.line,
          endColumn: token.endColumn + 1))
    }
    cursor += 1
    var groups: [[PragmaSetting]] = []
    while accept("by") || accept("set") {
      _ = try expect("(")
      groups.append(try parseTlapmList(try commit(parseSetting), parseSetting, ";"))
      _ = try expect(")")
    }
    _ = try expect("}*)")
    return groups
  }

  private func parseDefinition(_ isLocal: Bool, _ start: Int? = nil) throws -> DefOrInstance {
    let definitionStart = start ?? cursor
    let result = try parseDefinitionUnit(isLocal)
    switch result {
    case .definition(let definition):
      try withRange(definition, definition.location, definitionStart)
    case .instance(let instance):
      try withRange(instance, instance.location, definitionStart)
    }
    if isTlapm, case .definition(let definition) = result, isAt("(*{") {
      let open = peek()
      let groups = try attempt { try withRestorePoint { try parseNewMethod(pragmas.file) } }
      if let groups {
        try commit {
          // Deviation from tlapm: It asserts on a prover pragma attached to a function definition.
          if definition.kind == .function {
            throw createError("A prover pragma requires an operator definition", open)
          }
          pragmas.settings.set(definition, groups)
        }
      }
    }
    return result
  }

  private func toParam(_ named: RangedName) -> OperatorParam {
    OperatorParam(
      name: named.name, arity: 0,
      location: Point(
        line: named.range.start.line, column: named.range.start.column,
        range: named.range.sourceRange))
  }

  private func parseDefinitionUnit(_ isLocal: Bool) throws -> DefOrInstance {
    let token = peek()
    let start = cursor
    let location = getLocation(token)
    func parseOperator(_ name: String, _ params: [OperatorParam]) throws
      -> Definition
    {
      let head = getRange(start, cursor - 2).sourceRange
      let parsedBody = isTlapm ? try commit(parseBody) : try parseBody()
      let definition = Definition(
        kind: .operatorDef, name: name, body: parsedBody.0, isLocal: isLocal,
        isRecursive: isRecursiveName(name), location: location)
      definition.params = params
      definition.bodyRange = parsedBody.1
      definition.head = head
      return definition
    }
    if isIdentifier(token), peek(1).kind == .operatorToken,
      infixOperators[peek(1).text] != nil, peek(2).kind == .identifier, isAt("==", 3)
    {
      let left = try expectName()
      let op = try advance().text
      let right = try expectName()
      try expect("==")
      return .definition(try parseOperator(op, [toParam(left), toParam(right)]))
    }
    let isPrefixDefinition = isDefinablePrefix(token)
    let isPostfixDefinition =
      isIdentifier(token) && peek(1).kind == .operatorToken
      && definablePostfixOperators.contains(peek(1).text) && isAt("==", 2)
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
      // Deviation from SANY: TLAplusParser#belchDEF takes the LET's == in f[v \in LET N == 1 IN {N}] == v for the definition's and rejects it; tla-swift reads it as the grammar does.
      let bounds = try withBracketLayout { try parseBounds() }
      try expect("]")
      try expect("==")
      let body = isTlapm ? try commit { try parseExpression() } : try parseExpression()
      let definition = Definition(
        kind: .function, name: name, body: body, isLocal: isLocal,
        isRecursive: isRecursiveName(name), location: location)
      definition.bounds = bounds
      return .definition(definition)
    }
    let definitionStart = cursor
    let params = try parseOptionalList(parseParams) ?? []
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
    _ name: String?, _ params: [OperatorParam], _ isLocal: Bool,
    _ location: SourceLocation
  ) throws -> Instance {
    let start = cursor
    try expect("INSTANCE")
    let module = try expectModuleName()
    let substitutions =
      accept("WITH")
      ? try parseSeparated { () -> InstanceSubstitution in
        let targetStart = self.cursor
        let target = try self.expectSubstitutionTarget()
        let nameRange = self.getRange(targetStart).sourceRange
        try self.expect("<-")
        return InstanceSubstitution(
          name: target, nameRange: nameRange, expression: try self.parseArgument())
      } : []
    return Instance(
      name: name, params: params, module: module, substitutions: substitutions,
      isLocal: isLocal, location: location, instanceRange: getRange(start).sourceRange)
  }

  private func parseDeclaration() throws -> Declaration {
    let start = cursor
    let declaration = try parseDeclarationUnit()
    return try withRange(declaration, declaration.location, start)
  }

  private func parseDeclarationUnit() throws -> Declaration {
    let token = peek()
    let location = getLocation(token)
    let isOperatorDeclaration =
      isAt("_") && peek(1).kind == .operatorToken
      && (infixOperators[peek(1).text] != nil
        || definablePostfixOperators.contains(peek(1).text))
    if isOperatorDeclaration {
      _ = try advance()
      let name = try advance().text
      let isInfix = infixOperators[name] != nil
      if isInfix { try expect("_") }
      return Declaration(name: name, arity: isInfix ? 2 : 1, location: location)
    }
    if isDefinablePrefix(peek()) && isAt("_", 1) {
      let op = try advance().text
      _ = try advance()
      return Declaration(name: op == "-" ? "-." : op, arity: 1, location: location)
    }
    let name = try expectIdentifier()
    if !accept("(") {
      return Declaration(name: name, arity: 0, location: location)
    }
    let placeholders = try parseSeparated { try self.expect("_") }
    try expect(")")
    return Declaration(name: name, arity: placeholders.count, location: location)
  }

  private func parseDeclarations() throws -> [Declaration] {
    try parseSeparated(parseDeclaration)
  }

  private func declareRecursive() throws -> [Declaration] {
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
    return openingBrackets.contains(token.text)
      ? 1
      : closingBrackets.contains(token.text) ? -1 : 0
  }

  private func isDefinitionStart(_ start: Int) -> Bool {
    let token = peek(start)
    if token.kind != .identifier {
      return isDefinablePrefix(token) && peek(start + 1).kind == .identifier
        && isAt("==", start + 2)
    }
    let next = peek(start + 1)
    // Deviation from SANY: TLAplusParser#belchDEF marks the definition at the first == it meets, so SANY rejects F[x \in LET y == 1 IN {y}] == x.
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
    if next.kind == .operatorToken && definablePostfixOperators.contains(next.text) {
      return isAt("==", start + 2)
    }
    if next.kind == .operatorToken && infixOperators[next.text] != nil {
      return peek(start + 2).kind == .identifier && isAt("==", start + 3)
    }
    return isAt("==", start + 1)
  }

  private func getProofLevel() -> Int { proofLevels.last ?? -1 }

  private func getStepLevel(_ step: Token) -> Int {
    let chars = Array(step.text)
    if chars.count > 1 && chars[1] == "*" { return -1 }
    if chars.count > 1 && chars[1] == "+" { return -2 }
    guard let close = step.text.firstIndex(of: ">") else { return 0 }
    let start = step.text.index(after: step.text.startIndex)
    return Int(step.text[start..<close]) ?? 0
  }

  private func getStepLabel(_ step: Token) -> String {
    guard let close = step.text.firstIndex(of: ">") else { return "" }
    var label = String(step.text[step.text.index(after: close)...])
    while label.hasSuffix(".") { label.removeLast() }
    return label
  }

  private func isStepReference(_ step: Token) -> Bool {
    !step.text.hasSuffix(".") && !unnamedStepLabels.contains(getStepLabel(step))
  }

  private func getStepName(_ step: Token) -> String? {
    let label = getStepLabel(step)
    if unnamedStepLabels.contains(label) { return nil }
    let level = getStepLevel(step)
    if level >= 0 { return "<\(level)>\(label)" }
    let current = getProofLevel()
    let outer = proofLevels.count >= 2 ? proofLevels[proofLevels.count - 2] : nil
    return "<\(current < 0 && outer != nil ? outer! : current)>\(label)"
  }

  private func isProofStart(_ token: Token) -> Bool {
    if token.kind == .keyword { return proofStarts.contains(token.text) }
    if token.kind != .step { return false }
    let chars = Array(token.text)
    if chars.count > 1 && chars[1] == "*" { return proofLevels.isEmpty }
    if (chars.count > 1 && chars[1] == "+") || proofLevels.isEmpty { return true }
    let level = getProofLevel()
    return level >= 0 && getStepLevel(token) > level
  }

  private func isCorrectLevel(_ step: Token) -> Bool {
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
    if token.kind == .keyword { return factKeywords.contains(token.text) }
    if token.kind == .end || token.kind == .moduleEnd || token.kind == .separator { return false }
    return !isDefinitionStart(0)
  }

  private func parseFact() throws -> Fact {
    let start = cursor
    let token = peek()
    if token.kind == .operatorToken && !isJunction(token.text)
      && getExpressionPrefix(token) == nil && isOperatorName(token.text)
    {
      cursor += 1
      let result = Expression(kind: .operatorReference, location: getLocation(token))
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

  private func parseDefinable() throws -> Fact {
    let start = cursor
    let token = peek()
    let parts = try parseSeparated(
      { () -> String in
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
      let result = Expression(kind: .operatorReference, location: location)
      result.operatorName = token.text
      return .expression(try withRange(result, location, start))
    }
    let result = Expression(kind: .identifier, location: location)
    result.name = parts.joined(separator: "!")
    return .expression(try withRange(result, location, start))
  }

  private func parseDefs() throws -> ([Fact], [Int: [DefEntryError]]?) {
    if isTlapm { return (try parseSeparated(parseDefinable), nil) }
    var defErrors: [Int: [DefEntryError]] = [:]
    var count = 0
    let defs = try parseSeparated { () -> Fact in
      let fact = try self.parseFact()
      defer { count += 1 }
      let isName: Bool
      switch fact {
      case .expression(let expression):
        isName =
          (expression.kind == .identifier || expression.kind == .subexpression
            || expression.kind == .operatorReference) && !parenthesizedRanges.has(expression)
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

  // tlapm's usebody reads facts while an expression starts after the comma.
  private func parseTlapmFacts() throws -> [Fact] {
    guard let first = try attempt({ try self.parseExpression() }) else { return [] }
    return try parseTlapmList(first, { try self.parseExpression() }).map { .expression($0) }
  }

  private func parseFacts() throws -> ([Fact], [Fact], [Int: [DefEntryError]]?) {
    let facts =
      isTlapm
      ? try parseTlapmFacts()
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

  private func parseUseOrHide() throws -> UseOrHide {
    let start = cursor
    let keyword = try advance()
    let isOnly = keyword.text == "USE" && accept("ONLY")
    let keywordRange = getRange(start).sourceRange
    let parsed = try parseFacts()
    let use = UseOrHide(
      kind: keyword.text == "USE" ? .use : .hide, isOnly: isOnly, facts: parsed.0,
      defs: parsed.1, keyword: keywordRange, location: getLocation(keyword))
    use.defErrors = parsed.2
    return try withRange(use, use.location, start)
  }

  private func parseNewSymbol() throws -> NewSymbol {
    let newStart = cursor
    let newLocation = getLocation(peek())
    let isNew = accept("NEW")
    let start = isTlapm ? cursor : newStart
    let location = isTlapm ? getLocation(peek()) : newLocation
    let level = peek().kind == .keyword ? newSymbolLevels[peek().text] : nil
    if !isNew && level == nil {
      throw createUnexpected("Expected a declaration but found \(describeToken(peek()))")
    }
    if level != nil { _ = try advance() }
    if level == .variable {
      let named = try expectName()
      let symbol = NewSymbol(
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
    let symbol = NewSymbol(
      name: declaration.name, arity: declaration.arity, level: level ?? .constant,
      set: isBounded ? try parseExpression() : nil,
      nameRange: declaration.location.range, location: location)
    return try withRange(symbol, location, start)
  }

  private func parseHypothesis() throws -> AssumeProveItem {
    if peek().kind == .identifier && isAt("::", 1) && isAssumeAt(2) {
      let start = cursor
      try rejectAt("an ordinary declared identifier")
      let name = try advance()
      _ = try advance()
      let assumption = try parseAssumeProve()
      let labelLocation = getLocation(name)
      _ = try withRange(labelLocation, labelLocation, start)
      assumption.label = AssumeProveLabel(name: name.text, location: labelLocation)
      return .assumeProve(assumption)
    }
    if isAssumeAt() { return .assumeProve(try parseAssumeProve()) }
    if peek().kind == .keyword && newSymbolStarts.contains(peek().text) {
      return .newSymbol(isTlapm ? try commit(parseNewSymbol) : try parseNewSymbol())
    }
    if !isTlapm { return .expression(try parseExpression()) }
    guard let expression = try attempt({ try parseExpression() }) else {
      throw createUnexpected("Expected a hypothesis")
    }
    return .expression(expression)
  }

  private func parseAssumeProve() throws -> AssumeProve {
    let start = cursor
    let location = getLocation(peek())
    let isBoxed = isBoxAt("ASSUME")
    if isBoxed { _ = try advance() }
    try expect("ASSUME")
    func parseSequent() throws -> AssumeProve {
      let assumptions = try parseRequiredList(parseHypothesis)
      let isProveBoxed = isBoxAt("PROVE")
      if isProveBoxed { _ = try advance() }
      try expect("PROVE")
      let result = AssumeProve(
        isBoxed: isBoxed ? true : nil, isProveBoxed: isProveBoxed ? true : nil,
        assumptions: assumptions, conclusion: try parseExpression(), location: location)
      return try withRange(result, location, start)
    }
    return isTlapm ? try commit(parseSequent) : try parseSequent()
  }

  private func isNameListAhead(_ terminator: String) -> Bool {
    var offset = 0
    while peek(offset).kind == .identifier && isAt(",", offset + 1) { offset += 2 }
    return peek(offset).kind == .identifier && isAt(terminator, offset + 1)
  }

  private func parseMethodStep() throws -> StepBody? {
    if isAt("USE") {
      let use = try parseUseOrHide()
      let body = StepBody(kind: .useOrHide)
      body.useOrHide = use
      return body
    }
    if accept("HAVE") {
      let body = StepBody(kind: .have)
      body.expression = try parseExpression()
      return body
    }
    if accept("TAKE") {
      let isBounded = isBoundAhead()
      let names = try getNames(isBounded ? [] : parseSeparated(expectName))
      let bounds = isBounded ? try parseBounds() : []
      let body = StepBody(kind: .take)
      body.names = names.0
      body.nameRanges = names.1
      body.bounds = bounds
      return body
    }
    if accept("WITNESS") {
      let body = StepBody(kind: .witness)
      body.expressions = try parseSeparated { try self.parseExpression() }
      return body
    }
    return nil
  }

  private func parseDefineStep() throws -> StepBody {
    let token = peek()
    let start = cursor
    _ = accept("DEFINE")
    recursiveScopes.append(Set())
    var definitions = [try parseDefinition(false)]
    while isDefinitionStart(0) { definitions.append(try parseDefinition(false)) }
    recursiveScopes.removeLast()
    let location = getLocation(token)
    location.setRange(start, cursor - 1)
    let body = StepBody(kind: .define)
    body.definitions = definitions.map { unit in
      switch unit {
      case .definition(let definition): return .definition(definition)
      case .instance(let instance): return .instance(instance)
      }
    }
    return body
  }

  private func parseStepStatement() throws -> AssertStatement {
    isAssumeAt() ? .assumeProve(try parseAssumeProve()) : .expression(try parseExpression())
  }

  private func parseStepBody() throws -> StepBody {
    let token = peek()
    if isAt("HIDE") {
      let body = StepBody(kind: .useOrHide)
      body.useOrHide = try parseUseOrHide()
      return body
    }
    if accept("PICK") {
      let isNames = isNameListAhead(":")
      let names = try getNames(isNames ? parseSeparated(expectName) : [])
      let bounds = isNames ? [] : try parseBounds()
      try expect(":")
      let body = StepBody(kind: .pick)
      body.names = names.0
      body.nameRanges = names.1
      body.bounds = bounds
      body.body = try parseExpression()
      return body
    }
    if accept("CASE") {
      let body = StepBody(kind: .caseOf)
      body.expression = try parseExpression()
      return body
    }
    if accept("SUFFICES") {
      let body = StepBody(kind: .assertion)
      body.isSuffices = true
      body.statement = try parseStepStatement()
      return body
    }
    let suppression = isTlapm ? try parseSuppression() : nil
    if let method = try parseMethodStep() {
      try readProofMethod(method.useOrHide ?? method, suppression)
      return method
    }
    if !isTlapm && isAt("INSTANCE") {
      let start = cursor
      let instance = try parseInstance(nil, [], false, getLocation(token))
      try withRange(instance, instance.location, start)
      let body = StepBody(kind: .instance)
      body.instance = instance
      return body
    }
    if isAt("DEFINE") || isDefinitionStart(0) {
      if !isTlapm { return try parseDefineStep() }
      if let definition = try attempt({ try withRestorePoint(parseDefineStep) }) {
        return definition
      }
    }
    let body = StepBody(kind: .assertion)
    body.statement = try parseStepStatement()
    return body
  }

  private func parseStepStart(_ isQed: Bool) throws -> (String?, String, TokenLocation) {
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

  private func parseStep() throws -> ProofStep {
    let start = cursor
    let step = try parseStepStart(isAt("QED", 1))
    let statementStart = cursor
    let body = accept("QED") ? StepBody(kind: .qed) : try parseStepBody()
    let head = getRange(start).sourceRange
    let statement = getRange(statementStart).sourceRange
    let hasProof = isProofStart(peek())
    if hasProof && !provableSteps.contains(body.kind) {
      throw createError("Proof of a step that does not take a proof")
    }
    let proof = hasProof ? try parseProof() : nil
    let result = ProofStep(
      name: step.0, token: step.1, body: body, head: head, statement: statement, proof: proof,
      location: step.2)
    return try withRange(result, step.2, start)
  }

  private func parseLeafProof(_ location: SourceLocation) throws -> Proof? {
    if accept("BY") {
      let keyword = getRange(cursor - 1).sourceRange
      let isOnly = accept("ONLY")
      let parsed = try parseFacts()
      let proof = Proof(kind: .by, location: location)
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
    let proof = Proof(
      kind: terminal.text == "OBVIOUS" ? .obvious : .omitted, location: location)
    proof.keyword = keyword
    return proof
  }

  private func parseProofBody() throws -> Proof {
    let location = getLocation(peek())
    _ = accept("PROOF")
    if let leaf = try parseLeafProof(location) { return leaf }
    var steps = [try parseStep()]
    while steps.last!.body.kind != .qed { steps.append(try parseStep()) }
    let proof = Proof(kind: .steps, location: location)
    proof.level = getProofLevel()
    proof.steps = steps
    return proof
  }

  private func parseProof() throws -> Proof {
    let start = cursor
    proofLevels.append(-1)
    let proof = try parseProofBody()
    proofLevels.removeLast()
    return try withRange(proof, proof.location, start)
  }

  private func parseTlapmProof() throws -> Proof? {
    var items: [Preproof] = []
    while isProofStart(peek()) || isAt("(*{") {
      guard let item = try parsePreproof() else { break }
      items.append(item)
    }
    guard let first = items.first else { return nil }
    if case .step(
      let token, _, let body, let head, let statement, let span, let firstIndex, let start, let end) =
      first
    {
      items[0] = .step(
        token: token, isProof: true, body: body, head: head, statement: statement, span: span,
        first: firstIndex, start: start, end: end)
    }
    let firstSpan: Span
    switch first {
    case .leaf(_, let span, _, _): firstSpan = span
    case .step(_, _, _, _, _, let span, _, _, _): firstSpan = span
    }
    let nested = try nestProof(items, 0, 0, firstSpan)
    if nested.next < items.count {
      let extra = items[nested.next]
      let extraSpan: Span
      switch extra {
      case .leaf(_, let span, _, _): extraSpan = span
      case .step(_, _, _, _, _, let span, _, _, _): extraSpan = span
      }
      throw createProofError(
        peekRaw(), "extra step(s) after finished proof", extraSpan, noNewlines,
        "Proof.Parser.toplevel")
    }
    return nested.proof
  }

  private func parseSuppression() throws -> Token? {
    if !accept("(*{") { return nil }
    let open = tokens[cursor - 1]
    if (accept("_") || accept("suppress")) && accept("}*)") { return open }
    if incompletePragma == nil { incompletePragma = open }
    return nil
  }

  private func getStepSpan(_ head: SourceRange, _ body: StepBody) -> Span {
    if body.kind != .useOrHide { return getSpan(head) }
    let lastDef = body.useOrHide?.defs.last.flatMap { fact -> SourceLocation? in
      if case .expression(let expression) = fact { return expression.location }
      if case .moduleFact(_, let location) = fact { return location }
      return nil
    }
    let lastRange = lastDef?.range ?? body.useOrHide?.keyword
    return mergeSpans(
      getSpan(withRangeEnd(head, head.start)), getSpan(lastRange ?? head))
  }

  private func parsePreproof() throws -> Preproof? {
    let first = cursor
    let isProof = accept("PROOF")
    let suppression = try parseSuppression()
    let keywordStart = cursor
    if let leaf = try parseLeafProof(getLocation(tokens[first])) {
      if leaf.kind != .omitted {
        try readProofMethod(leaf, suppression)
        if leaf.kind == .obvious && cursor > keywordStart + 1 {
          leaf.keyword = getRange(keywordStart).sourceRange
        }
      }
      let proof = try withRange(leaf, leaf.location, first)
      return .leaf(proof: proof, span: getSpan(proof.keyword!), first: first, end: cursor - 1)
    }
    let token = peek()
    if token.kind != .step {
      // Deviation from tlapm: It silently drops PROOF if no proof follows.
      if isProof {
        throw createUnexpected("Expected a step number but found \(describeToken(token))")
      }
      return nil
    }
    let start = cursor
    _ = try advance()
    let statementStart = cursor
    let body = accept("QED") ? StepBody(kind: .qed) : try parseStepBody()
    let head = getRange(start)
    _ = suppression
    return .step(
      token: token, isProof: isProof, body: body, head: head,
      statement: getRange(statementStart), span: getStepSpan(head.sourceRange, body), first: first,
      start: start, end: cursor - 1)
  }

  private func createProofError(
    _ next: Token, _ message: String, _ span: Span, _ ends: ProofErrorEnds,
    _ exception: String = "Proof.Parser"
  ) -> TlaSyntaxError {
    TlaSyntaxError(
      message,
      failure: SyntaxFailure(
        reason: "\(message)\(ends.set)", line: span.start.line, column: span.start.column,
        isEnd: next.kind == .end,
        proof: SyntaxFailure.Proof(
          stop: span.stop, exception: exception, printed: "\(message)\(ends.printed)")))
  }

  private func nestProof(
    _ items: [Preproof], _ index: Int, _ level: Int, _ levelSpan: Span
  ) throws -> NestedProof {
    guard index < items.count else {
      return NestedProof(proof: nil, span: levelSpan, next: index, end: nil)
    }
    let item = items[index]
    switch item {
    case .leaf(let proof, let span, _, let end):
      return NestedProof(proof: proof, span: span, next: index + 1, end: end)
    case .step:
      guard let nested = try nestSteps(items, index, level, levelSpan) else {
        return NestedProof(proof: nil, span: levelSpan, next: index, end: nil)
      }
      let itemFirst: Int
      if case .step(_, _, _, _, _, _, let first, _, _) = item {
        itemFirst = first
      } else {
        itemFirst = 0
      }
      let location = getLocation(tokens[itemFirst])
      location.setRange(itemFirst, nested.end)
      let proof = Proof(kind: .steps, location: location)
      proof.level = nested.level
      proof.steps = nested.steps
      return NestedProof(proof: proof, span: nested.span, next: nested.next, end: nested.end)
    }
  }

  private func nestStep(
    _ items: [Preproof], _ index: Int, _ level: Int, _ levelSpan: Span,
    _ isFirst: Bool
  ) throws -> NestedStep? {
    guard index < items.count else {
      throw createProofError(
        peekRaw(), "Unexpected end of (sub)proof at level \(level) before QED step",
        levelSpan, newlines)
    }
    let item = items[index]
    if case .leaf(let proof, let span, _, _) = item {
      throw createProofError(
        peekRaw(), "Expecting a proof step but found a\(leafNames[proof.kind] ?? "") leaf proof",
        span, newlines)
    }
    guard
      case .step(
        let token, let isProof, let body, let head, let statement, let span, _, let start,
        let itemEnd) = item
    else { throw createProofError(peekRaw(), "Unexpected proof item", levelSpan, noNewlines) }
    if !isFirst && isProof {
      throw createProofError(
        peekRaw(), "PROOF keyword found in step that does not begin subproof", span,
        printedNewline)
    }
    let chars = Array(token.text)
    let implicit = chars.count > 1 ? chars[1] : "\0"
    if implicit == "+" && !isFirst {
      throw createProofError(
        peekRaw(), "<+> used but no subproof expected", span, printedNewline)
    }
    let stepLevel =
      implicit == "*"
      ? level - (isFirst && !isProof ? 1 : 0)
      : implicit == "+" ? level : getStepLevel(token)
    if stepLevel < level || (!isFirst && stepLevel > level) { return nil }
    let proof: NestedProof
    if provableSteps.contains(body.kind) {
      proof = try nestProof(items, index + 1, stepLevel + 1, span)
    } else {
      proof = NestedProof(proof: nil, span: span, next: index + 1, end: nil)
    }
    let end = proof.end ?? itemEnd
    let location = getLocation(token)
    location.setRange(start, end)
    let proofStep = ProofStep(
      name: getStepName(token), token: token.text, body: body, head: head.sourceRange,
      statement: statement.sourceRange, proof: proof.proof, location: location)
    return NestedStep(
      level: stepLevel, step: proofStep, isLast: body.kind == .qed,
      span: mergeSpans(span, proof.span), next: proof.next, end: end)
  }

  private func nestSteps(
    _ items: [Preproof], _ index: Int, _ level: Int, _ levelSpan: Span
  ) throws -> NestedSteps? {
    guard let first = try nestStep(items, index, level, levelSpan, true) else { return nil }
    var steps = [first.step]
    var last = first
    var span = first.span
    while !last.isLast {
      guard
        let following = try nestStep(
          items, last.next, last.level, Span(start: last.span.stop, stop: last.span.stop),
          false)
      else { return nil }
      steps.append(following.step)
      span = mergeSpans(span, following.span)
      last = following
    }
    return NestedSteps(
      level: first.level, steps: steps, span: span, next: last.next, end: last.end)
  }

  private func addFactDefinition(
    _ module: Module, _ name: String, _ body: Expression,
    _ location: SourceLocation
  ) {
    if module.definitions.contains(where: { $0.name == name }) { return }
    let definition = Definition(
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

  // A theorem whose statement fails to start backtracks in tlapm, whose module ends there.
  private func parseTheoremExpression() throws -> Expression {
    if !isTlapm { return try parseExpression() }
    let token = peekRaw()
    if let statement = try attempt({ try parseExpression() }) { return statement }
    throw createUnexpected("Expected \"====\" but found \(describeToken(token))", token)
  }

  private func parseTheorem(_ module: Module) throws {
    let start = cursor
    let keyword = try advance()
    let name = try parseFactName()
    let statement: TheoremStatement =
      isAssumeAt()
      ? .assumeProve(try parseAssumeProve()) : .expression(try parseTheoremExpression())
    switch statement {
    case .expression(let expression): try readOldMethod(expression)
    case .assumeProve(let assumeProve): try readOldMethod(assumeProve)
    }
    let proof =
      isTlapm ? try parseTlapmProof() : isProofStart(peek()) ? try parseProof() : nil
    let theorem = Theorem(
      name: name, statement: statement, proof: proof, location: getLocation(keyword))
    try withRange(theorem, theorem.location, start)
    module.theorems.append(theorem)
    module.units.append(ModuleUnit(kind: .theorem, location: theorem.location))
    module.units[module.units.count - 1].theorem = theorem
    if name == nil { return }
    if case .assumeProve = statement { return }
    if case .expression(let expression) = statement {
      addFactDefinition(module, name!, expression, theorem.location)
    }
  }

  private func parseAssumption() throws -> Assumption {
    let start = cursor
    let keyword = try advance()
    let name = try parseFactName()
    let expression = try parseExpression()
    try readOldMethod(expression)
    let location = getLocation(keyword)
    location.setRange(start, cursor - 1)
    return Assumption(
      name: name, expression: expression, isAxiom: keyword.text == "AXIOM",
      location: location)
  }

  private func parseModuleBody() throws -> Module {
    let moduleStart = cursor
    let location = getLocation(try expect("----"))
    try expect("MODULE")
    let name = isTlapm && isFieldName(peek()) ? try advance().text : try expectModuleName()
    try expect("----")
    let module = Module(name: name, location: location)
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
        let unit = ModuleUnit(kind: .constants, location: unitLocation)
        unit.declarations = declarations
        module.units.append(unit)
        continue
      case "VARIABLE", "VARIABLES":
        let unitLocation = getLocation(try advance())
        let declarations = try parseSeparated { () -> Declaration in
          let start = self.cursor
          let innerLocation = self.getLocation(self.peek())
          let name = try self.expectIdentifier()
          innerLocation.setRange(start, self.cursor - 1)
          return Declaration(name: name, arity: 0, location: innerLocation)
        }
        module.variables.append(contentsOf: declarations)
        unitLocation.setRange(tokenIndex, cursor - 1)
        let unit = ModuleUnit(kind: .variables, location: unitLocation)
        unit.declarations = declarations
        module.units.append(unit)
        continue
      case "RECURSIVE":
        let unitLocation = getLocation(try advance())
        let declarations = try declareRecursive()
        unitLocation.setRange(tokenIndex, cursor - 1)
        let unit = ModuleUnit(kind: .recursive, location: unitLocation)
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
      let suppression = isTlapm ? try parseSuppression() : nil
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
          let unit = ModuleUnit(kind: .module, location: submodule.location)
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
        let unit = ModuleUnit(kind: .assumption, location: assumption.location)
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
        if isTlapm, let suppression { pragmas.suppressions.set(use, suppression) }
        module.uses.append(use)
        let unit = ModuleUnit(kind: .use, location: use.location)
        unit.use = use
        module.units.append(unit)
        continue
      default:
        break
      }
      if token.kind == .keyword && theoremKeywords.contains(token.text) {
        try parseTheorem(module)
        continue
      }
      if tokenIndex != cursor { throw createUnexpected("Expected a module unit") }
      let unit = try parseDefinition(false)
      addDefinitionUnit(module, unit)
    }
  }

  private func addDefinitionUnit(_ module: Module, _ unit: DefOrInstance) {
    switch unit {
    case .instance(let instance):
      module.instances.append(instance)
      let moduleUnit = ModuleUnit(kind: .instance, location: instance.location)
      moduleUnit.instance = instance
      module.units.append(moduleUnit)
    case .definition(let definition):
      module.definitions.append(definition)
      let moduleUnit = ModuleUnit(kind: .definition, location: definition.location)
      moduleUnit.definition = definition
      module.units.append(moduleUnit)
    }
  }

  func parseModuleBodyEntry() throws -> Module {
    let module = try parseModuleBody()
    try checkAfterModule()
    return module
  }

  private func checkAfterModule() throws {
    // Deviation from tlapm: It can discard an incomplete pragma and silently omit a proof.
    if let pragma = incompletePragma {
      throw createError("Unterminated pragma", pragma)
    }
    if isKeywordModuleName, let sanyError = getSanyParseError(source) {
      throw TlaSyntaxError(sanyError)
    }
  }

  private var isTlapm: Bool { mode == .tlapm }
}

func parse(
  _ source: String, _ mode: ParseMode = .tlc, sourceTokens: [Token]? = nil,
  pragmas: Pragmas? = nil
) throws -> Module {
  let parser = try Parser(
    source: source, mode: mode, sourceTokens: sourceTokens, pragmas: pragmas)
  return try parser.parseModuleBodyEntry()
}

func parseModule(_ source: String, pragmas: Pragmas? = nil) throws -> Module {
  try parse(source, pragmas == nil ? .tlc : .tlapm, pragmas: pragmas)
}
