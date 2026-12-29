/// tla-ts src/pcal/tokenize.ts

final class PcalCharReader {
  var lines: [String]
  var currentLine: [Unicode.Scalar]?
  var line: Int
  var column: Int
  var vcolumn: Int

  init(
    _ lines: [String], _ currentLine: [Unicode.Scalar]?, _ line: Int, _ column: Int, _ vcolumn: Int
  ) {
    self.lines = lines
    self.currentLine = currentLine
    self.line = line
    self.column = column
    self.vcolumn = vcolumn
  }
}

func createPcalCharReader(_ lines: [String], _ firstLine: Int, _ firstColumn: Int) -> PcalCharReader
{
  let line = lines.indices.contains(firstLine) ? lines[firstLine] : nil
  let units = line?.utf16
  let count = units?.count ?? 0
  let end = firstColumn < 0 ? max(count + firstColumn, 0) : min(firstColumn, count)
  let vcolumn =
    units.map { String(decoding: $0.prefix(end), as: UTF16.self).unicodeScalars.count } ?? 0
  return PcalCharReader(
    lines, line.map { Array($0.unicodeScalars) }, firstLine, firstColumn, vcolumn)
}

private func getNextPcalChar(_ reader: PcalCharReader) -> Unicode.Scalar? {
  guard let currentLine = reader.currentLine else { return "\t" }
  if currentLine.count == reader.column {
    reader.line += 1
    reader.column = 0
    reader.vcolumn = 0
    reader.currentLine =
      reader.line >= reader.lines.count ? nil : Array(reader.lines[reader.line].unicodeScalars)
    return "\n"
  }
  let char = currentLine.indices.contains(reader.column) ? currentLine[reader.column] : nil
  reader.column &+= 1
  reader.vcolumn &+= 1
  return char
}

private func backspacePcalReader(_ reader: PcalCharReader) throws {
  if reader.column > 0 {
    reader.column -= 1
    reader.vcolumn -= 1
    return
  }
  if reader.line == 0 {
    throw PcalBugError("PcalCharReader.backspace trying to move past beginning of reader")
  }
  reader.line -= 1
  let currentLine =
    reader.lines.indices.contains(reader.line)
    ? Array(reader.lines[reader.line].unicodeScalars) : nil
  reader.currentLine = currentLine
  reader.column = max((currentLine?.count ?? 0) - 1, 0)
  reader.vcolumn = reader.column
}

func peekPcalReader(_ reader: PcalCharReader) throws -> String {
  while true {
    let next = getNextPcalChar(reader)
    if next == "\t" { return "\t" }
    if next != " " && next != "\n" { break }
  }
  try backspacePcalReader(reader)
  let currentLine = reader.currentLine ?? []
  let column = reader.column < 0 ? max(currentLine.count + reader.column, 0) : reader.column
  return String(String.UnicodeScalarView(currentLine.dropFirst(column))) + "\n"
}

private let leftParens = ["(", "[", "{", "<<", "⟨"]
private let rightParens = [">>_", "⟩_", "]_", ")", "}", "]", ">>", "⟩"]

private let builtInSymbols = Set(
  (leftParens + rightParens
    + [
      #"_ ASSUME ASSUMPTION AXIOM BOOLEAN CASE CONSTANT CONSTANTS EXCEPT EXTENDS FALSE IF INSTANCE LOCAL MODULE OTHER STRING THEOREM TRUE VARIABLE VARIABLES WITH WF_ SF_"#,
      #"\A ∀ \forall \E ∃ \exists \AA \EE ~ ¬ \lnot \neg <> ◇ CHOOSE ENABLED UNCHANGED SUBSET UNION DOMAIN ' ^+ ⁺ ^* ^#"#,
      #"=> ⇒ \cdot ⋅ <=> ⇔ \equiv ≡ ~> ↝ -+-> ⇸ \subseteq ⊆ \subset ⊂ \supset ⊃ \supseteq ⊇ \ll ≪ \gg ≫ \ \cap \intersect ∩ \cup \union ∪ /\ ∧ \/ ∨ \land \lor \X × - + * / ^ | || ‖ & && ++ -- ** // ^^ |- ⊢ |= ⊨ -| ⊣ =| ⫤ <: :> := ≔ ::= ⩴"#,
      #"(+) ⊕ (-) ⊖ \oplus \ominus (.) ⊙ \odot (/) ⊘ \oslash (\X) ⊗ \otimes \uplus ⊎ \sqcap ⊓ \sqcup ⊔ \div ÷ \star ⋆ \o ∘ \circ \bigcirc ◯ \bullet ●"#,
      #"\in ∈ \notin ∉ = # /= ≠ < > =< <= ≤ >= ≥ \prec ≺ \succ ≻ \preceq ⪯ \succeq ⪰ \sim ∼ \simeq ≃ \approx ≈ \doteq ≐ \asymp ≍ \sqsubset ⊏ \sqsupset ⊐ \sqsubseteq ⊑ \sqsupseteq ⊒ \propto ∝"#,
      #": -> → |-> ↦ <- ← == ≜ ELSE THEN LET IN [] □ .. ‥ ... … $ $$ ? ?? ⁇ % %% ## @@ !! ‼ \times \leq \geq \mod \wr ≀ ≅ ! ; , . -. @"#,
    ].flatMap { $0.utf8.split(separator: 32).map { String(decoding: $0, as: UTF8.self) } })
    .map { Array($0.unicodeScalars) })

private func isLetter(_ char: Unicode.Scalar?) -> Bool {
  guard let value = char?.value else { return false }
  return (65...90).contains(value) || (97...122).contains(value) || value == 95
}

private func isDigit(_ char: Unicode.Scalar?) -> Bool {
  guard let value = char?.value else { return false }
  return (48...57).contains(value)
}

private func isSpace(_ char: Unicode.Scalar?) -> Bool {
  char == " " || char == "\u{c}" || char == "\r"
}

private let builtInPrefixes = Set(
  builtInSymbols
    .filter { !isLetter($0.first) && !($0.first == "\\" && isLetter($0.dropFirst().first)) }
    .flatMap { symbol in symbol.indices.map { Array(symbol.dropLast($0)) } })

private let stringChars = Set(
  "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ ~!@#$%^&*()_-+={}[]|:;<,>.?/`'0123456789"
    .unicodeScalars.map(Optional.some))

private let delimiters = Set(
  "; do then := ≔ begin variable variables || ‖ end else elsif if either or while with call return goto print assert skip procedure define process fair"
    .utf8.split(separator: 32).map { String(decoding: $0, as: UTF8.self) })

private enum TokenType {
  static let builtin = PcalTokenType.builtin
  static let number = PcalTokenType.number
  static let string = PcalTokenType.string
  static let ident = PcalTokenType.ident
  static let dashes = 6
  static let endModule = 7
}

final class PcalTokenizerState {
  var delimiter = ""
  var delimiterLine = 0
  var delimiterCol = 0
  var commentDepth = 0
}

func createPcalTokenizerState() -> PcalTokenizerState {
  PcalTokenizerState()
}

private func pcalTokenize(
  _ state: PcalTokenizerState, _ reader: PcalCharReader, _ isExpr: Bool, _ isInDefineBlock: Bool
) throws -> PcalExpr {
  try PcalTokenizer(state, reader, isExpr, isInDefineBlock).run()
}

private final class PcalTokenizer {
  let state: PcalTokenizerState
  let reader: PcalCharReader
  let isExpr: Bool
  let isInDefineBlock: Bool
  var lines: [[PcalToken]] = []
  var line: [PcalToken] = []
  var token = ""
  var scanState = "start"
  var column: Int
  var nextColumn: Int
  var nextChar: Unicode.Scalar?
  var parenDepth = 0
  var isInQuantifier = false
  var isExprEnd = false
  var previousToken = " "

  init(
    _ state: PcalTokenizerState, _ reader: PcalCharReader, _ isExpr: Bool, _ isInDefineBlock: Bool
  ) {
    self.state = state
    self.reader = reader
    self.isExpr = isExpr
    self.isInDefineBlock = isInDefineBlock
    column = reader.vcolumn
    nextColumn = reader.vcolumn
    nextChar = getNextPcalChar(reader)
  }

  func skipNextChar() {
    nextColumn = reader.vcolumn
    nextChar = getNextPcalChar(reader)
  }

  func addNextChar() {
    if let nextChar { token.unicodeScalars.append(nextChar) } else { token += "undefined" }
    skipNextChar()
  }

  func gotoStart() {
    scanState = "start"
    column = nextColumn
  }

  func startNewLine() {
    lines.append(line)
    line = []
    column = 0
  }

  func createTokenizingError(_ message: String) -> PcalError {
    PcalError("\(message) `\(token)' found at\n    line \(reader.line + 1), column \(column + 1)")
  }

  func endExpression() {
    isExprEnd = true
    state.delimiter = token
    state.delimiterCol = column
    state.delimiterLine = reader.line - (nextChar == "\n" ? 1 : 0)
  }

  func emitToken(_ type: Int) throws {
    if !isExpr {
      endExpression()
      token = ""
      return
    }
    if type > TokenType.ident { throw createTokenizingError("Illegal token in an expression") }
    let isDelimiter =
      type != TokenType.string
      && ((delimiters.contains(token)
        && !(type == TokenType.ident && [".", "[", ","].contains(previousToken)))
        || (((token == "," && !isInQuantifier && !isInDefineBlock) || token == ")" || token == "}")
          && parenDepth == 0))
    if isDelimiter {
      if parenDepth != 0 {
        throw createTokenizingError("Expression with an unmatched (, [, {, or << followed by")
      }
      if isInQuantifier {
        throw createTokenizingError("Expression with \\A or \\E but no following `:` followed by")
      }
      endExpression()
      if !line.isEmpty { startNewLine() }
      return
    }
    if type == TokenType.builtin && leftParens.contains(token) { parenDepth += 1 }
    if type == TokenType.builtin && rightParens.contains(token) {
      parenDepth -= 1
      if parenDepth < 0 { throw createTokenizingError("Extra (unmatching)") }
    }
    previousToken = type == TokenType.string ? " " : token
    if ["\\A", "∀", "\\E", "∃"].contains(token) && parenDepth == 0 {
      isInQuantifier = true
    }
    if isInQuantifier && token == ":" && parenDepth == 0 {
      isInQuantifier = false
    }
    if !token.isEmpty || type == TokenType.string {
      line.append(createPcalToken(token, column, type))
    }
    token = ""
  }

  func outputToken(_ type: Int) throws {
    try emitToken(type)
    gotoStart()
  }

  func addAndGoto(_ nextState: String) {
    addNextChar()
    scanState = nextState
  }

  func skipAndGoto(_ nextState: String) {
    skipNextChar()
    scanState = nextState
  }

  func step(_ next: Unicode.Scalar?) throws {
    switch scanState {
    case "start": try stepStart(next)
    case "id": try stepID(next)
    case "numOrId": try stepNumOrID(next)
    case "bs": stepBs(next)
    case "numOrBi": scanState = isDigit(next) ? "num" : "bsBuiltIn"
    case "num": try stepNum(next)
    case "bsBuiltIn": try stepBsBuiltIn(next)
    case "builtIn": try stepBuiltIn(next)
    case "dash1", "dash2": stepDash1Or2(next)
    case "dash3": try stepDash3(next)
    case "dashes": if next == "-" { addNextChar() } else { try outputToken(TokenType.dashes) }
    case "eq1", "eq2": stepEq1Or2(next)
    case "eq3": try stepEq3(next)
    case "eqs": if next == "=" { addNextChar() } else { try outputToken(TokenType.endModule) }
    case "leftParen": stepLeftParen(next)
    case "string": try stepString(next)
    case "escString": try stepEscString(next)
    case "lineComment": stepLineComment(next)
    case "lineComParen": stepLineComParen(next)
    case "lineComStar": try stepLineComStar(next)
    case "comment", "orComment": try stepComment(next)
    case "commentStar", "orCommentStar": try stepCommentStar(next)
    case "commentParen", "orCommentParen": stepCommentParen(next)
    default: break
    }
  }

  func stepStart(_ next: Unicode.Scalar?) throws {
    if isSpace(next) {
      skipNextChar()
      return gotoStart()
    }
    if isLetter(next) { return addAndGoto("id") }
    if next == "ℕ" || next == "ℤ" || next == "ℝ" {
      addNextChar()
      return try outputToken(TokenType.ident)
    }
    if isDigit(next) { return addAndGoto("numOrId") }
    if next == "\\" { return addAndGoto("bs") }
    if next == "-" { return addAndGoto("dash1") }
    if next == "=" { return addAndGoto("eq1") }
    if next == "(" { return skipAndGoto("leftParen") }
    if next == "\"" { return skipAndGoto("string") }
    if next == "\n" {
      skipNextChar()
      startNewLine()
      return gotoStart()
    }
    if let next, builtInPrefixes.contains([next]) { return addAndGoto("builtIn") }
    if next == "\t" {
      scanState = "done"
      return
    }
    addNextChar()
    throw createTokenizingError("Illegal lexeme")
  }

  func stepID(_ next: Unicode.Scalar?) throws {
    if token == "WF_" || token == "SF_" { return try outputToken(TokenType.builtin) }
    if isLetter(next) || isDigit(next) { return addNextChar() }
    return try outputToken(
      builtInSymbols.contains(Array(token.unicodeScalars)) ? TokenType.builtin : TokenType.ident)
  }

  func stepNumOrID(_ next: Unicode.Scalar?) throws {
    if isDigit(next) { return addNextChar() }
    if isLetter(next) { return addAndGoto("id") }
    return try outputToken(TokenType.number)
  }

  func stepBs(_ next: Unicode.Scalar?) {
    if ["b", "B", "o", "O", "h", "H"].contains(next) { return addAndGoto("numOrBi") }
    if isLetter(next) {
      scanState = "bsBuiltIn"
      return
    }
    if next == "*" {
      skipNextChar()
      token = ""
      scanState = "lineComment"
      return
    }
    scanState = "builtIn"
  }

  func stepNum(_ next: Unicode.Scalar?) throws {
    if isDigit(next) { return addNextChar() }
    if !isLetter(next) { return try outputToken(TokenType.number) }
    addNextChar()
    if token.unicodeScalars.first == "\\" { throw createTokenizingError("Illegal lexeme") }
    scanState = "id"
  }

  func stepBsBuiltIn(_ next: Unicode.Scalar?) throws {
    if isLetter(next) && next != "_" { return addNextChar() }
    if builtInSymbols.contains(Array(token.unicodeScalars)) {
      return try outputToken(TokenType.builtin)
    }
    throw createTokenizingError("Illegal lexeme ")
  }

  func stepBuiltIn(_ next: Unicode.Scalar?) throws {
    let scalars = Array(token.unicodeScalars)
    if builtInPrefixes.contains(scalars + (next.map { [$0] } ?? Array("undefined".unicodeScalars)))
    {
      return addNextChar()
    }
    if !builtInSymbols.contains(scalars) {
      try backspacePcalReader(reader)
      while !builtInSymbols.contains(Array(token.unicodeScalars)) {
        try backspacePcalReader(reader)
        if token.isEmpty { throw createTokenizingError("Illegal lexeme") }
        token.unicodeScalars.removeLast()
      }
      skipNextChar()
    }
    return try outputToken(TokenType.builtin)
  }

  func stepDash1Or2(_ next: Unicode.Scalar?) {
    if next == "-" { return addAndGoto(scanState == "dash1" ? "dash2" : "dash3") }
    scanState = "builtIn"
  }

  func stepDash3(_ next: Unicode.Scalar?) throws {
    if next != "-" { throw createTokenizingError("Illegal lexeme") }
    return addAndGoto("dashes")
  }

  func stepEq1Or2(_ next: Unicode.Scalar?) {
    if next == "=" { return addAndGoto(scanState == "eq1" ? "eq2" : "eq3") }
    scanState = "builtIn"
  }

  func stepEq3(_ next: Unicode.Scalar?) throws {
    if next != "=" { throw createTokenizingError("Illegal lexeme") }
    return addAndGoto("eqs")
  }

  func stepLeftParen(_ next: Unicode.Scalar?) {
    if next == "*" {
      state.commentDepth = 1
      return skipAndGoto("comment")
    }
    token = "("
    scanState = "builtIn"
  }

  func stepString(_ next: Unicode.Scalar?) throws {
    if next == "\\" { return addAndGoto("escString") }
    if next == "\"" {
      skipNextChar()
      return try outputToken(TokenType.string)
    }
    addNextChar()
    if !stringChars.contains(next) { throw createTokenizingError("Illegal character in string") }
  }

  func stepEscString(_ next: Unicode.Scalar?) throws {
    addNextChar()
    if !["\"", "\\", "t", "n", "f", "r"].contains(next) {
      throw createTokenizingError("Illegal character following \\ in string")
    }
    scanState = "string"
  }

  func stepLineComment(_ next: Unicode.Scalar?) {
    if next == "(" { return skipAndGoto("lineComParen") }
    if next == "*" && state.commentDepth > 0 { return skipAndGoto("lineComStar") }
    if next == "\n" || next == "\t" {
      token = ""
      state.commentDepth = 0
      return gotoStart()
    }
    if state.commentDepth == 0 { addNextChar() } else { skipNextChar() }
  }

  func stepLineComParen(_ next: Unicode.Scalar?) {
    if next == "*" {
      state.commentDepth += 1
      return skipAndGoto("lineComment")
    }
    if state.commentDepth == 0 { token += "(" }
    scanState = "lineComment"
  }

  func stepLineComStar(_ next: Unicode.Scalar?) throws {
    if next == ")" {
      state.commentDepth -= 1
      if state.commentDepth < 0 {
        throw PcalBugError("Failure of assertion: case LINE_COM_STAR")
      }
      return skipAndGoto("lineComment")
    }
    if state.commentDepth == 0 { token += "*" }
    scanState = "lineComment"
  }

  func stepComment(_ next: Unicode.Scalar?) throws {
    let isFirstLine = scanState == "comment"
    if next == "*" { return skipAndGoto(isFirstLine ? "commentStar" : "orCommentStar") }
    if next == "(" { return skipAndGoto(isFirstLine ? "commentParen" : "orCommentParen") }
    if next == "\n" {
      token = ""
      skipNextChar()
      startNewLine()
      scanState = "orComment"
      return
    }
    if next == "\t" {
      throw PcalError(
        isFirstLine
          ? "Input ended in the middle of a comment"
          : "Input ended in the middle of a multi-line comment")
    }
    if state.commentDepth == 1 { addNextChar() } else { skipNextChar() }
  }

  func stepCommentStar(_ next: Unicode.Scalar?) throws {
    let commentState = scanState == "commentStar" ? "comment" : "orComment"
    if next != ")" {
      if state.commentDepth == 1 { token += "*" }
      scanState = commentState
      return
    }
    skipNextChar()
    state.commentDepth -= 1
    if commentState == "orComment" && state.commentDepth < 0 {
      throw PcalBugError("Assertion failure")
    }
    if state.commentDepth != 0 {
      scanState = commentState
      return
    }
    token = ""
    return gotoStart()
  }

  func stepCommentParen(_ next: Unicode.Scalar?) {
    let commentState = scanState == "commentParen" ? "comment" : "orComment"
    if next == "*" {
      state.commentDepth += 1
      return skipAndGoto(commentState)
    }
    if state.commentDepth == 1 { token += "(" }
    scanState = commentState
  }

  func run() throws -> PcalExpr {
    while scanState != "done" && !isExprEnd { try step(nextChar) }
    if nextChar != "\n" { try backspacePcalReader(reader) }
    return createNormalizedPcalExpr(lines)
  }
}

func tokenizePcalExpr(
  _ state: PcalTokenizerState, _ reader: PcalCharReader, _ isInDefineBlock: Bool
) throws -> PcalExpr {
  try pcalTokenize(state, reader, true, isInDefineBlock)
}

func getPcalAlgorithmToken(_ state: PcalTokenizerState, _ reader: PcalCharReader) throws -> String {
  _ = try pcalTokenize(state, reader, false, false)
  return state.delimiter
}
