import Foundation

final class PcalCharReader {
  let lines: [String]
  var currentLine: [Character]?
  var line: Int
  var column: Int
  var vcolumn: Int

  init(lines: [String], firstLine: Int, firstColumn: Int) {
    self.lines = lines
    if firstLine < lines.count {
      let chars = Array(lines[firstLine])
      currentLine = chars
      vcolumn = min(firstColumn, chars.count)
      column = firstColumn
    } else {
      currentLine = nil
      column = firstColumn
      vcolumn = 0
    }
    line = firstLine
  }
}

func createPcalCharReader(
  _ lines: [String], _ firstLine: Int, _ firstColumn: Int
) -> PcalCharReader {
  PcalCharReader(lines: lines, firstLine: firstLine, firstColumn: firstColumn)
}

private func getNextPcalChar(_ reader: PcalCharReader) -> Character {
  if reader.currentLine == nil { return "\t" }
  if reader.currentLine!.count == reader.column {
    reader.line += 1
    reader.column = 0
    reader.vcolumn = 0
    reader.currentLine = reader.line >= reader.lines.count ? nil : Array(reader.lines[reader.line])
    return "\n"
  }
  let char = reader.currentLine![reader.column]
  reader.column += 1
  reader.vcolumn += 1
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
  reader.currentLine = Array(reader.lines[reader.line])
  reader.column = max(reader.currentLine!.count - 1, 0)
  reader.vcolumn = reader.column
}

func peekPcalReader(_ reader: PcalCharReader) -> String {
  while true {
    let next = getNextPcalChar(reader)
    if next == "\t" { return "\t" }
    if next != " " && next != "\n" { break }
  }
  try? backspacePcalReader(reader)
  let rest = reader.currentLine.map { String($0[reader.column...]) } ?? ""
  return rest + "\n"
}

let pcalLeftParens: Set<String> = Set(["(", "[", "{", "<<", "⟨"])
let pcalRightParens: Set<String> = Set([">>_", "⟩_", "]_", ")", "}", "]", ">>", "⟩"])
let pcalBuiltInSymbols: Set<String> = Set(["(", "[", "{", "<<", "⟨", ">>_", "⟩_", "]_", ")", "}", "]", ">>", "⟩", "_", "ASSUME", "ASSUMPTION", "AXIOM", "BOOLEAN", "CASE", "CONSTANT", "CONSTANTS", "EXCEPT", "EXTENDS", "FALSE", "IF", "INSTANCE", "LOCAL", "MODULE", "OTHER", "STRING", "THEOREM", "TRUE", "VARIABLE", "VARIABLES", "WITH", "WF_", "SF_", "\\A", "∀", "\\forall", "\\E", "∃", "\\exists", "\\AA", "\\EE", "~", "¬", "\\lnot", "\\neg", "<>", "◇", "CHOOSE", "ENABLED", "UNCHANGED", "SUBSET", "UNION", "DOMAIN", "'", "^+", "⁺", "^*", "^#", "=>", "⇒", "\\cdot", "⋅", "<=>", "⇔", "\\equiv", "≡", "~>", "↝", "-+->", "⇸", "\\subseteq", "⊆", "\\subset", "⊂", "\\supset", "⊃", "\\supseteq", "⊇", "\\ll", "≪", "\\gg", "≫", "\\", "\\cap", "\\intersect", "∩", "\\cup", "\\union", "∪", "/\\", "∧", "\\/", "∨", "\\land", "\\lor", "\\X", "×", "-", "+", "*", "/", "^", "|", "||", "‖", "&", "&&", "++", "--", "**", "//", "^^", "|-", "⊢", "|=", "⊨", "-|", "⊣", "=|", "⫤", "<:", ":>", ":=", "≔", "::=", "⩴", "(+)", "⊕", "(-)", "⊖", "\\oplus", "\\ominus", "(.)", "⊙", "\\odot", "(/)", "⊘", "\\oslash", "(\\X)", "⊗", "\\otimes", "\\uplus", "⊎", "\\sqcap", "⊓", "\\sqcup", "⊔", "\\div", "÷", "\\star", "⋆", "\\o", "∘", "\\circ", "\\bigcirc", "◯", "\\bullet", "●", "\\in", "∈", "\\notin", "∉", "=", "#", "/=", "≠", "<", ">", "=<", "<=", "≤", ">=", "≥", "\\prec", "≺", "\\succ", "≻", "\\preceq", "⪯", "\\succeq", "⪰", "\\sim", "∼", "\\simeq", "≃", "\\approx", "≈", "\\doteq", "≐", "\\asymp", "≍", "\\sqsubset", "⊏", "\\sqsupset", "⊐", "\\sqsubseteq", "⊑", "\\sqsupseteq", "⊒", "\\propto", "∝", ":", "->", "→", "|->", "↦", "<-", "←", "==", "≜", "ELSE", "THEN", "LET", "IN", "[]", "□", "..", "‥", "...", "…", "$", "$$", "?", "??", "⁇", "%", "%%", "##", "@@", "!!", "‼", "\\times", "\\leq", "\\geq", "\\mod", "\\wr", "≀", "≅", "!", ";", ",", ".", "-.", "@"])
let pcalStringChars: Set<Character> = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ ~!@#$%^&*()_-+={}[]|:;<,>.?/`'0123456789")
let pcalDelimiters: Set<String> = Set([";", "do", "then", ":=", "≔", "begin", "variable", "variables", "||", "‖", "end", "else", "elsif", "if", "either", "or", "while", "with", "call", "return", "goto", "print", "assert", "skip", "procedure", "define", "process", "fair"])

func pcalIsLetter(_ char: Character) -> Bool {
  (char >= "a" && char <= "z") || (char >= "A" && char <= "Z") || char == "_"
}

func pcalIsDigit(_ char: Character) -> Bool {
  char >= "0" && char <= "9"
}

func pcalIsSpace(_ char: Character) -> Bool {
  char == " " || char == "\u{0c}" || char == "\r"
}

private let pcalBuiltInPrefixes: Set<String> = {
  var result = Set<String>()
  for symbol in pcalBuiltInSymbols {
    let chars = Array(symbol)
    guard let first = chars.first else { continue }
    if pcalIsLetter(first) { continue }
    if first == "\\" && chars.count > 1 && pcalIsLetter(chars[1]) { continue }
    for length in 1...chars.count {
      result.insert(String(chars.prefix(length)))
    }
  }
  return result
}()

final class PcalTokenizerState {
  var delimiter = ""
  var delimiterLine = 0
  var delimiterCol = 0
  var commentDepth = 0

  init() {}
}

func createPcalTokenizerState() -> PcalTokenizerState { PcalTokenizerState() }

private func tokenizePcal(
  _ state: PcalTokenizerState,
  _ reader: PcalCharReader,
  _ isExpr: Bool,
  _ isInDefineBlock: Bool
) throws -> PcalExpr {
  typealias TokenType = PcalTokenKind
  var lines: [[PcalToken]] = []
  var line: [PcalToken] = []
  var token = ""
  var scanState = "start"
  var column = reader.vcolumn
  var nextColumn = reader.vcolumn
  var nextChar = getNextPcalChar(reader)
  var parenDepth = 0
  var isInQuantifier = false
  var isExprEnd = false
  var previousToken = " "

  func skipNextChar() {
    nextColumn = reader.vcolumn
    nextChar = getNextPcalChar(reader)
  }
  func addNextChar() {
    token += String(nextChar)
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
      && ((pcalDelimiters.contains(token)
        && !(type == TokenType.ident && [".", "[", ","].contains(previousToken)))
        || (((token == "," && !isInQuantifier && !isInDefineBlock)
          || token == ")" || token == "}") && parenDepth == 0))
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
    if type == TokenType.builtin && pcalLeftParens.contains(token) { parenDepth += 1 }
    if type == TokenType.builtin && pcalRightParens.contains(token) {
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
      line.append(PcalToken(token, column, type))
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

  func step(_ next: Character) throws {
    switch scanState {
    case "start":
      if pcalIsSpace(next) {
        skipNextChar()
        gotoStart()
        return
      }
      if pcalIsLetter(next) {
        addAndGoto("id")
        return
      }
      if next == "ℕ" || next == "ℤ" || next == "ℝ" {
        addNextChar()
        try outputToken(TokenType.ident)
        return
      }
      if pcalIsDigit(next) {
        addAndGoto("numOrId")
        return
      }
      if next == "\\" {
        addAndGoto("bs")
        return
      }
      if next == "-" {
        addAndGoto("dash1")
        return
      }
      if next == "=" {
        addAndGoto("eq1")
        return
      }
      if next == "(" {
        skipAndGoto("leftParen")
        return
      }
      if next == "\"" {
        skipAndGoto("string")
        return
      }
      if next == "\n" {
        skipNextChar()
        startNewLine()
        gotoStart()
        return
      }
      if pcalBuiltInPrefixes.contains(String(next)) {
        addAndGoto("builtIn")
        return
      }
      if next == "\t" {
        scanState = "done"
        return
      }
      addNextChar()
      throw createTokenizingError("Illegal lexeme")
    case "id":
      if token == "WF_" || token == "SF_" {
        try outputToken(TokenType.builtin)
        return
      }
      if pcalIsLetter(next) || pcalIsDigit(next) {
        addNextChar()
        return
      }
      try outputToken(pcalBuiltInSymbols.contains(token) ? TokenType.builtin : TokenType.ident)
    case "numOrId":
      if pcalIsDigit(next) {
        addNextChar()
        return
      }
      if pcalIsLetter(next) {
        addAndGoto("id")
        return
      }
      try outputToken(TokenType.number)
    case "bs":
      if ["b", "B", "o", "O", "h", "H"].contains(next) {
        addAndGoto("numOrBi")
        return
      }
      if pcalIsLetter(next) {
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
    case "numOrBi":
      scanState = pcalIsDigit(next) ? "num" : "bsBuiltIn"
    case "num":
      if pcalIsDigit(next) {
        addNextChar()
        return
      }
      if !pcalIsLetter(next) {
        try outputToken(TokenType.number)
        return
      }
      addNextChar()
      if token.hasPrefix("\\") { throw createTokenizingError("Illegal lexeme") }
      scanState = "id"
    case "bsBuiltIn":
      if pcalIsLetter(next) && next != "_" {
        addNextChar()
        return
      }
      if pcalBuiltInSymbols.contains(token) {
        try outputToken(TokenType.builtin)
        return
      }
      throw createTokenizingError("Illegal lexeme ")
    case "builtIn":
      if pcalBuiltInPrefixes.contains(token + String(next)) {
        addNextChar()
        return
      }
      if !pcalBuiltInSymbols.contains(token) {
        try backspacePcalReader(reader)
        while !pcalBuiltInSymbols.contains(token) {
          try backspacePcalReader(reader)
          if token.isEmpty { throw createTokenizingError("Illegal lexeme") }
          token = String(token.dropLast())
        }
        skipNextChar()
      }
      try outputToken(TokenType.builtin)
    case "dash1", "dash2":
      if next == "-" {
        addAndGoto(scanState == "dash1" ? "dash2" : "dash3")
        return
      }
      scanState = "builtIn"
    case "dash3":
      if next != "-" { throw createTokenizingError("Illegal lexeme") }
      addAndGoto("dashes")
    case "dashes":
      if next == "-" {
        addNextChar()
      } else {
        try outputToken(TokenType.dashes)
      }
    case "eq1", "eq2":
      if next == "=" {
        addAndGoto(scanState == "eq1" ? "eq2" : "eq3")
        return
      }
      scanState = "builtIn"
    case "eq3":
      if next != "=" { throw createTokenizingError("Illegal lexeme") }
      addAndGoto("eqs")
    case "eqs":
      if next == "=" {
        addNextChar()
      } else {
        try outputToken(TokenType.endModule)
      }
    case "leftParen":
      if next == "*" {
        state.commentDepth = 1
        skipAndGoto("comment")
        return
      }
      token = "("
      scanState = "builtIn"
    case "string":
      if next == "\\" {
        addAndGoto("escString")
        return
      }
      if next == "\"" {
        skipNextChar()
        try outputToken(TokenType.string)
        return
      }
      addNextChar()
      if !pcalStringChars.contains(next) {
        throw createTokenizingError("Illegal character in string")
      }
    case "escString":
      addNextChar()
      if !["\"", "\\", "t", "n", "f", "r"].contains(next) {
        throw createTokenizingError("Illegal character following \\ in string")
      }
      scanState = "string"
    case "lineComment":
      if next == "(" {
        skipAndGoto("lineComParen")
        return
      }
      if next == "*" && state.commentDepth > 0 {
        skipAndGoto("lineComStar")
        return
      }
      if next == "\n" || next == "\t" {
        token = ""
        state.commentDepth = 0
        gotoStart()
        return
      }
      if state.commentDepth == 0 {
        addNextChar()
      } else {
        skipNextChar()
      }
    case "lineComParen":
      if next == "*" {
        state.commentDepth += 1
        skipAndGoto("lineComment")
        return
      }
      if state.commentDepth == 0 { token += "(" }
      scanState = "lineComment"
    case "lineComStar":
      if next == ")" {
        state.commentDepth -= 1
        if state.commentDepth < 0 {
          throw PcalBugError("Failure of assertion: case LINE_COM_STAR")
        }
        skipAndGoto("lineComment")
        return
      }
      if state.commentDepth == 0 { token += "*" }
      scanState = "lineComment"
    case "comment", "orComment":
      let isFirstLine = scanState == "comment"
      if next == "*" {
        skipAndGoto(isFirstLine ? "commentStar" : "orCommentStar")
        return
      }
      if next == "(" {
        skipAndGoto(isFirstLine ? "commentParen" : "orCommentParen")
        return
      }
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
      if state.commentDepth == 1 {
        addNextChar()
      } else {
        skipNextChar()
      }
    case "commentStar", "orCommentStar":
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
      gotoStart()
    case "commentParen", "orCommentParen":
      let commentState = scanState == "commentParen" ? "comment" : "orComment"
      if next == "*" {
        state.commentDepth += 1
        skipAndGoto(commentState)
        return
      }
      if state.commentDepth == 1 { token += "(" }
      scanState = commentState
    default:
      break
    }
  }

  while scanState != "done" && !isExprEnd {
    try step(nextChar)
  }
  if nextChar != "\n" { try backspacePcalReader(reader) }
  return createNormalizedPcalExpr(lines)
}

func tokenizePcalExpr(
  _ state: PcalTokenizerState, _ reader: PcalCharReader, _ isInDefineBlock: Bool
) throws -> PcalExpr {
  try tokenizePcal(state, reader, true, isInDefineBlock)
}

func getPcalAlgorithmToken(_ state: PcalTokenizerState, _ reader: PcalCharReader) throws -> String {
  _ = try tokenizePcal(state, reader, false, false)
  return state.delimiter
}
