import Foundation

typealias PcalLog = (String) -> Void

final class PcalSession {
  let params: PcalParams
  let tokenizer: PcalTokenizerState
  var lookaheadTokens: [String] = Array(repeating: "", count: 10)
  var lookaheadColumns: [Int] = Array(repeating: 0, count: 10)
  var lookaheadLines: [Int] = Array(repeating: 0, count: 10)
  var lastTokenColumn = 0
  var lastTokenLine = 0
  var isInMacro = false
  let log: PcalLog

  init(log: @escaping PcalLog) {
    params = createPcalParams()
    tokenizer = createPcalTokenizerState()
    self.log = log
  }
}

func createPcalSession(_ log: @escaping PcalLog) -> PcalSession {
  PcalSession(log: log)
}

struct PcalParseResult {
  let ast: PcalAlgorithm
  let shouldOmitPC: Bool
  let hasDefaultInitialization: Bool
}

private func createDefaultVarInit() -> PcalExpr {
  createNormalizedPcalExpr([[PcalToken("defaultInitValue", 0, 0)]])
}

private func getUnion(_ first: [String], _ second: [String]) -> [String] {
  var result = first
  for (index, name) in second.enumerated()
  where !first.contains(name) && second.firstIndex(of: name) == index {
    result.append(name)
  }
  return result
}

private func isDisjoint(_ first: [String], _ second: [String]) -> Bool {
  !second.contains { first.contains($0) }
}

private final class PcalParser {
  let session: PcalSession
  let reader: PcalCharReader
  let isFairAlgorithm: Bool
  var lookaheadSize = 0
  var addedLabels: [String] = []
  var addedLabelsLocs: [String] = []
  var nextLabelNum = 1
  var allLabels = Set<String>()
  var hasLabel = false
  var hasDefaultInitialization = false
  var currentProcedure: String?
  var procedures: [PcalProcedure] = []
  var isCSyntax = false
  var plusLabels: [String] = []
  var minusLabels: [String] = []
  var proceduresCalled: [String] = []
  var isGotoUsed = false
  var isGotoDoneUsed = false
  var shouldOmitPC: Bool

  init(session: PcalSession, reader: PcalCharReader, isFairAlgorithm: Bool) {
    self.session = session
    self.reader = reader
    self.isFairAlgorithm = isFairAlgorithm
    shouldOmitPC = session.params.inputVersionNumber >= 1500
  }

  func createParsingError(_ message: String) -> PcalError {
    PcalError("\(message)\n    line \(session.lastTokenLine), column \(session.lastTokenColumn)")
  }

  func getAlgToken() throws -> String {
    if lookaheadSize == 0 {
      _ = peekPcalReader(reader)
      session.lastTokenColumn = reader.vcolumn + 1
      session.lastTokenLine = reader.line + 1
      return try getPcalAlgorithmToken(session.tokenizer, reader)
    }
    session.lastTokenColumn = session.lookaheadColumns[0] + 1
    session.lastTokenLine = session.lookaheadLines[0] + 1
    let result = session.lookaheadTokens[0]
    if lookaheadSize > 1 {
      for index in 1..<lookaheadSize {
        session.lookaheadTokens[index - 1] = session.lookaheadTokens[index]
        session.lookaheadColumns[index - 1] = session.lookaheadColumns[index]
        session.lookaheadLines[index - 1] = session.lookaheadLines[index]
      }
    }
    lookaheadSize -= 1
    return result
  }

  func peekAtAlgToken(_ tokenNumber: Int) throws -> String {
    while lookaheadSize < tokenNumber {
      let size = lookaheadSize
      if peekPcalReader(reader) == "\t" {
        throw PcalError(
          "Premature end of file, perhaps because of unclosed comment, near\n    line \(session.lookaheadLines[size] + 1), column \(session.lookaheadColumns[size] + 1)"
        )
      }
      session.lookaheadColumns[size] = reader.vcolumn
      session.lookaheadLines[size] = reader.line
      session.lookaheadTokens[size] = try getPcalAlgorithmToken(session.tokenizer, reader)
      lookaheadSize += 1
    }
    return session.lookaheadTokens[tokenNumber - 1]
  }

  func peekPastAlgToken(_ tokenNumber: Int) throws -> String {
    if tokenNumber < lookaheadSize {
      throw PcalBugError(
        "ParseAlgorithm.PeekPastAlgToken called to peek after a token\n    it has already peeked at")
    }
    while tokenNumber > lookaheadSize {
      session.lookaheadTokens[lookaheadSize] = try getPcalAlgorithmToken(
        session.tokenizer, reader)
      lookaheadSize += 1
    }
    return peekPcalReader(reader)
  }

  func getExpr(isDefineBlock: Bool = false) throws -> PcalExpr {
    if lookaheadSize != 0 {
      throw PcalBugError("ParseAlgorithm: GetExpr called after lookahead")
    }
    let result = try tokenizePcalExpr(session.tokenizer, reader, isDefineBlock)
    session.lookaheadTokens[0] = session.tokenizer.delimiter
    session.lookaheadColumns[0] = session.tokenizer.delimiterCol
    session.lookaheadLines[0] = session.tokenizer.delimiterLine
    lookaheadSize = 1
    return result
  }

  func mustGobbleThis(_ expected: String, _ alternate: String? = nil) throws {
    let token = try getAlgToken()
    if token != expected && token != alternate {
      throw createParsingError("Expected \"\(expected)\" but found \"\(token)\"")
    }
  }

  func gobbleThis(_ expected: String, _ alternate: String? = nil) throws {
    if expected == ";" {
      let next = try peekAtAlgToken(1)
      let endings = "end begin else elsif or do macro procedure process fair define } {"
      if endings.split(separator: " ").map(String.init).contains(next) { return }
      let statements = "if either while with call return goto print assert skip"
      if statements.split(separator: " ").map(String.init).contains(next) {
        throw PcalError(
          "Missing `;' before line \(session.lookaheadLines[0] + 1), column \(session.lookaheadColumns[0] + 1)"
        )
      }
    }
    try mustGobbleThis(expected, alternate)
  }

  func gobbleEqualOrIf() throws -> Bool {
    let token = try getAlgToken()
    if token == "=" { return true }
    if token == "\\in" || token == "∈" { return false }
    throw createParsingError("Expected \"=\" or \"\\in\"  but found \"\(token)\"")
  }

  func gobbleCommaOrSemicolon() throws {
    try gobbleThis(try peekAtAlgToken(1) == "," ? "," : ";")
  }

  func gobbleBeginOrLeftBrace() throws {
    try gobbleThis(isCSyntax ? "{" : "begin")
  }

  func gobbleEndOrRightBrace(_ name: String) throws {
    if isCSyntax {
      try gobbleThis("}")
      return
    }
    try gobbleThis("end")
    try gobbleThis(name)
  }

  func gobbleVariables() throws {
    if try peekAtAlgToken(1) == "variables" {
      try mustGobbleThis("variables")
    } else {
      try gobbleThis("variable")
    }
  }

  func getVarDecl() throws -> PcalVarDecl {
    let declaration = PcalVarDecl()
    declaration.name = try getAlgToken()
    declaration.col = session.lastTokenColumn
    declaration.line = session.lastTokenLine
    declaration.isEq = true
    declaration.valExpr = createDefaultVarInit()
    if !["=", "\\in", "∈"].contains(try peekAtAlgToken(1)) {
      hasDefaultInitialization = true
      return declaration
    }
    declaration.isEq = try gobbleEqualOrIf()
    declaration.valExpr = try getExpr()
    if declaration.valExpr.tokens.isEmpty { throw PcalRuntimeError("NullPointerException") }
    return declaration
  }

  func getVarDecls() throws -> [PcalVarDecl] {
    try gobbleVariables()
    var result: [PcalVarDecl] = []
    let ends = ["begin", "{", "procedure", "process", "fair", "define", "macro"]
    while !ends.contains(try peekAtAlgToken(1)) {
      result.append(try getVarDecl())
      try gobbleCommaOrSemicolon()
    }
    return result
  }

  func getPVarDecl() throws -> PcalPVarDecl {
    let declaration = PcalPVarDecl()
    declaration.name = try getAlgToken()
    declaration.col = session.lastTokenColumn
    declaration.line = session.lastTokenLine
    declaration.valExpr = createDefaultVarInit()
    if try peekAtAlgToken(1) != "=" {
      hasDefaultInitialization = true
      return declaration
    }
    try gobbleThis("=")
    declaration.valExpr = try getExpr()
    if declaration.valExpr.tokens.isEmpty { throw PcalRuntimeError("NullPointerException") }
    return declaration
  }

  func getPVarDecls() throws -> [PcalPVarDecl] {
    try gobbleVariables()
    var result: [PcalPVarDecl] = []
    while try !(peekAtAlgToken(1) == "begin" || peekAtAlgToken(1) == "{") {
      result.append(try getPVarDecl())
      try gobbleCommaOrSemicolon()
    }
    return result
  }

  func isLabelNext() throws -> Bool {
    let keywords =
      "while if assert print else elsif either or end with when await skip call return goto"
    if keywords.split(separator: " ").map(String.init).contains(try peekAtAlgToken(1)) {
      return false
    }
    let rest = peekPcalReader(reader)
    return !rest.isEmpty && rest.hasPrefix(":") && !rest.hasPrefix(":=")
  }

  func getLabel() throws -> String {
    if try !isLabelNext() { return "" }
    let label = try getAlgToken()
    if session.isInMacro { throw createParsingError("A label may not appear in a macro.") }
    if label == "Done" { throw createParsingError("Cannot use `Done' as a label.") }
    if label == "Error" { throw createParsingError("Cannot use `Error' as a label.") }
    try gobbleThis(":")
    hasLabel = true
    allLabels.insert(label)
    let modifier = try peekAtAlgToken(1)
    if modifier != "+" && modifier != "-" { return label }
    try gobbleThis(modifier)
    if modifier == "+" {
      plusLabels.append(label)
    } else {
      minusLabels.append(label)
    }
    shouldOmitPC = false
    return label
  }

  func getStmtSeq() throws -> [PcalStmt] {
    var result: [PcalStmt] = []
    func isEnd(_ token: String) -> Bool {
      (!isCSyntax && ["end", "else", "elsif", "or"].contains(token))
        || (isCSyntax && token == "}")
    }
    while try !isEnd(peekAtAlgToken(1)) {
      result.append(contentsOf: try getCStmt())
    }
    if isCSyntax && result.isEmpty { throw createParsingError("Empty statement list") }
    return result
  }

  func getCStmtSeq(_ label: String) throws -> [PcalStmt] {
    try mustGobbleThis("{")
    let result = try getStmtSeq()
    try gobbleThis("}")
    try gobbleThis(";")
    if !label.isEmpty {
      if !result[0].lbl.isEmpty { throw PcalError("Duplicate labeling of statement", result[0]) }
      result[0].lbl = label
    }
    return result
  }

  func getCStmt() throws -> [PcalStmt] {
    let label = try getLabel()
    let nextToken = try peekAtAlgToken(1)
    if isCSyntax && nextToken == "{" { return try getCStmtSeq(label) }
    let statement = try getStmt()
    statement.lbl = label
    return [statement]
  }

  func getStmt() throws -> PcalStmt {
    let next = try peekAtAlgToken(1)
    if next == "if" { return try getIf(0) }
    if next == "either" { return try getEither() }
    if next == "with" { return try getWith(0) }
    if next == "when" || next == "await" {
      try mustGobbleThis(next)
      let col = session.lastTokenColumn
      let line = session.lastTokenLine
      let exp = try getExpr()
      if exp.tokens.isEmpty { throw PcalRuntimeError("NullPointerException") }
      try gobbleThis(";")
      let result = PcalWhen()
      result.col = col
      result.line = line
      result.exp = exp
      return result
    }
    if next == "print" || next == "assert" {
      try mustGobbleThis(next)
      let col = session.lastTokenColumn
      let line = session.lastTokenLine
      let exp = try getExpr()
      if exp.tokens.isEmpty {
        throw createParsingError("Empty expression in \(next) statement at ")
      }
      try gobbleThis(";")
      let result: PcalStmt = next == "print" ? PcalPrintS() : PcalAssert()
      result.col = col
      result.line = line
      if let printStmt = result as? PcalPrintS {
        printStmt.exp = exp
      } else if let assertStmt = result as? PcalAssert {
        assertStmt.exp = exp
      }
      return result
    }
    if next == "skip" {
      try mustGobbleThis("skip")
      let result = PcalSkip()
      result.col = session.lastTokenColumn
      result.line = session.lastTokenLine
      try gobbleThis(";")
      return result
    }
    if next == "call" { return try getCallOrCallReturnOrCallGoto() }
    if next == "return" {
      try mustGobbleThis("return")
      let result = PcalReturn()
      result.col = session.lastTokenColumn
      result.line = session.lastTokenLine
      result.from = currentProcedure
      try gobbleThis(";")
      return result
    }
    if next == "goto" {
      try mustGobbleThis("goto")
      let col = session.lastTokenColumn
      let line = session.lastTokenLine
      let target = try getAlgToken()
      isGotoUsed = true
      if target == "Done" || target == "\"Done\"" { isGotoDoneUsed = true }
      try gobbleThis(";")
      let result = PcalGoto()
      result.col = col
      result.line = line
      result.to = target
      return result
    }
    if next == "while" { return try getWhile() }
    if try peekPastAlgToken(1).hasPrefix("(") { return try getMacroCall() }
    return try getAssign()
  }

  func getWhile() throws -> PcalWhile {
    try mustGobbleThis("while")
    let col = session.lastTokenColumn
    let line = session.lastTokenLine
    if isCSyntax { try gobbleThis("(") }
    let test = try getExpr()
    if isCSyntax { try gobbleThis(")") }
    if test.tokens.isEmpty { throw createParsingError("Empty while test at ") }
    if !isCSyntax { try gobbleThis("do") }
    let unlabDo = isCSyntax ? try getCStmt() : try getStmtSeq()
    if !isCSyntax {
      try gobbleThis("end")
      try gobbleThis("while")
      try gobbleThis(";")
    }
    if unlabDo.isEmpty { throw createParsingError("Missing body of while statement at") }
    let result = PcalWhile()
    result.col = col
    result.line = line
    result.test = test
    result.unlabDo = unlabDo
    result.labDo = []
    return result
  }

  func getIf(_ depth: Int) throws -> PcalLabelIf {
    try mustGobbleThis(depth == 0 ? "if" : "elsif")
    let result = PcalLabelIf()
    result.col = session.lastTokenColumn
    result.line = session.lastTokenLine
    result.test = createPcalExpr()
    if isCSyntax { try gobbleThis("(") }
    result.test = try getExpr()
    if isCSyntax { try gobbleThis(")") }
    if result.test.tokens.isEmpty { throw createParsingError("Empty if test at ") }
    if !isCSyntax { try gobbleThis("then") }
    result.unlabThen = isCSyntax ? try getCStmt() : try getStmtSeq()
    let next = try peekAtAlgToken(1)
    if next == "else" {
      try mustGobbleThis("else")
      result.unlabElse = isCSyntax ? try getCStmt() : try getStmtSeq()
    }
    if !isCSyntax && next == "elsif" { result.unlabElse = [try getIf(depth + 1)] }
    if !isCSyntax && !["else", "elsif", "end"].contains(next) {
      throw createParsingError("Expecting \"else\", \"elsif\", or \"end\"")
    }
    if !isCSyntax && depth == 0 {
      try gobbleThis("end")
      try gobbleThis("if")
      try gobbleThis(";")
    }
    if result.unlabElse.isEmpty {
      _ = try getElement(result.unlabThen, result.unlabThen.count - 1)
    }
    return result
  }

  func getEither() throws -> PcalLabelEither {
    try mustGobbleThis("either")
    let result = PcalLabelEither()
    result.col = session.lastTokenColumn
    result.line = session.lastTokenLine
    result.clauses = []
    while true {
      let clause = PcalClause()
      clause.unlabOr = isCSyntax ? try getCStmt() : try getStmtSeq()
      if clause.unlabOr.isEmpty {
        throw PcalError("`either' statement with empty `or' clause", result)
      }
      result.clauses.append(clause)
      if try peekAtAlgToken(1) != "or" { break }
      try mustGobbleThis("or")
    }
    if !isCSyntax {
      try mustGobbleThis("end")
      try gobbleThis("either")
      try gobbleThis(";")
    }
    if result.clauses.count == 1 { throw PcalError("`either' statement has no `or'", result) }
    return result
  }

  func getWith(_ depth: Int) throws -> PcalWith {
    if depth == 0 {
      try gobbleThis("with")
      if isCSyntax { try gobbleThis("(") }
    }
    let result = PcalWith()
    result.col = session.lastTokenColumn
    result.line = session.lastTokenLine
    result.variable = try getAlgToken()
    result.isEq = true
    result.exp = createPcalExpr()
    result.doStmts = []
    result.isEq = try gobbleEqualOrIf()
    result.exp = try getExpr()
    let afterWithExpr = try peekAtAlgToken(1)
    if !isCSyntax || afterWithExpr != ")" { try gobbleCommaOrSemicolon() }
    if result.exp.tokens.isEmpty { throw createParsingError("Empty with expression at ") }
    let bodyToken = try peekAtAlgToken(1)
    let isBlockBody = !isCSyntax && bodyToken == "do"
    let isBraceBody = isCSyntax && bodyToken == ")"
    if isBlockBody { try gobbleThis("do") }
    if isBraceBody { try mustGobbleThis(")") }
    if isBlockBody {
      result.doStmts = try getStmtSeq()
    } else if isBraceBody {
      result.doStmts = try getCStmt()
    } else {
      result.doStmts = [try getWith(depth + 1)]
    }
    if isBlockBody {
      try gobbleThis("end")
      try gobbleThis("with")
      try gobbleThis(";")
    }
    if result.doStmts.isEmpty { throw PcalError("Missing body of with statement", result) }
    return result
  }

  func getSingleAssign() throws -> PcalSingleAssign {
    let col = session.lookaheadColumns[0] + 1
    let line = session.lookaheadLines[0] + 1
    let lhs = PcalLhs()
    lhs.col = col
    lhs.line = line
    lhs.variable = try getAlgToken()
    lhs.sub = try getExpr()
    try gobbleThis(":=", "≔")
    let rhs = try getExpr()
    if rhs.tokens.isEmpty {
      throw createParsingError("Empty right-hand side of assignment at ")
    }
    let result = PcalSingleAssign()
    result.col = col
    result.line = line
    result.lhs = lhs
    result.rhs = rhs
    return result
  }

  func getAssign() throws -> PcalAssign {
    let result = PcalAssign()
    result.col = session.lookaheadColumns[0] + 1
    result.line = session.lookaheadLines[0] + 1
    result.ass = [try getSingleAssign()]
    while try (peekAtAlgToken(1) == "||" || peekAtAlgToken(1) == "‖") {
      _ = try getAlgToken()
      do {
        result.ass.append(try getSingleAssign())
      } catch let error as PcalError {
        _ = error
        throw createParsingError("Bad assignment statement at ")
      }
    }
    try gobbleThis(";")
    return result
  }

  func getCallArgs() throws -> [PcalExpr] {
    var args: [PcalExpr] = []
    if try !peekPastAlgToken(0).hasPrefix(")") {
      while true {
        let innerArgument = try getExpr()
        args.append(innerArgument)
        if innerArgument.tokens.isEmpty {
          throw createParsingError("Empty argument in call statement at ")
        }
        if try peekAtAlgToken(1) == ")" { break }
        try gobbleThis(",")
      }
    }
    try gobbleThis(")")
    try gobbleThis(";")
    return args
  }

  func getCall() throws -> PcalCall {
    try mustGobbleThis("call")
    let result = PcalCall()
    result.col = session.lastTokenColumn
    result.line = session.lastTokenLine
    result.returnTo = ""
    result.to = try getAlgToken()
    result.args = []
    try gobbleThis("(")
    result.args = try getCallArgs()
    if !proceduresCalled.contains(result.to) { proceduresCalled.append(result.to) }
    return result
  }

  func getCallOrCallReturnOrCallGoto() throws -> PcalStmt {
    let call = try getCall()
    if try peekAtAlgToken(1) == "return" {
      try mustGobbleThis("return")
      try gobbleThis(";")
      let result = PcalCallReturn()
      result.col = call.col
      result.line = call.line
      result.to = call.to
      result.from = currentProcedure
      result.args = call.args
      return result
    }
    if try peekAtAlgToken(1) != "goto" { return call }
    try mustGobbleThis("goto")
    let result = PcalCallGoto()
    result.col = call.col
    result.line = call.line
    result.to = call.to
    result.after = try getAlgToken()
    result.args = call.args
    isGotoUsed = true
    if result.to == "Done" || result.to == "\"Done\"" { isGotoDoneUsed = true }
    try gobbleThis(";")
    return result
  }

  func getMacroCall() throws -> PcalMacroCall {
    let result = PcalMacroCall()
    result.name = try getAlgToken()
    result.col = session.lastTokenColumn
    result.line = session.lastTokenLine
    result.args = []
    try mustGobbleThis("(")
    result.args = try getCallArgs()
    return result
  }

  func getMacro(_ macros: [PcalMacro]) throws -> PcalMacro {
    session.isInMacro = true
    try mustGobbleThis("macro")
    let result = PcalMacro()
    result.col = session.lastTokenColumn
    result.line = session.lastTokenLine
    result.name = try getAlgToken()
    result.params = []
    result.body = []
    try gobbleThis("(")
    while try peekAtAlgToken(1) != ")" {
      if !result.params.isEmpty { try gobbleThis(",") }
      result.params.append(try getAlgToken())
    }
    try mustGobbleThis(")")
    try gobbleBeginOrLeftBrace()
    result.body = try getStmtSeq()
    try gobbleEndOrRightBrace("macro")
    if try peekAtAlgToken(1) == ";" { _ = try getAlgToken() }
    try expandMacrosInStmtSeq(&result.body, macros)
    session.isInMacro = false
    return result
  }

  func getProcedure() throws -> PcalProcedure {
    try gobbleThis("procedure")
    let result = PcalProcedure()
    result.col = session.lastTokenColumn
    result.line = session.lastTokenLine
    result.name = try getAlgToken()
    result.minusLabels = []
    result.plusLabels = []
    result.proceduresCalled = []
    result.params = []
    result.decls = []
    result.body = []
    currentProcedure = result.name
    plusLabels = []
    minusLabels = []
    proceduresCalled = []
    try gobbleThis("(")
    while try peekAtAlgToken(1) != ")" {
      if !result.params.isEmpty { try gobbleThis(",") }
      result.params.append(try getPVarDecl())
    }
    try mustGobbleThis(")")
    if try !(peekAtAlgToken(1) == "begin" || peekAtAlgToken(1) == "{") {
      result.decls = try getPVarDecls()
    }
    try gobbleBeginOrLeftBrace()
    result.body = try getStmtSeq()
    try gobbleEndOrRightBrace("procedure")
    if try peekAtAlgToken(1) == ";" { _ = try getAlgToken() }
    currentProcedure = nil
    result.plusLabels = plusLabels
    result.minusLabels = minusLabels
    result.proceduresCalled = proceduresCalled
    return result
  }

  func getProcess() throws -> PcalProcess {
    try gobbleThis("process")
    let col = session.lastTokenColumn
    let line = session.lastTokenLine
    if isCSyntax { try gobbleThis("(") }
    let name = try getAlgToken()
    let isEq = try gobbleEqualOrIf()
    let id = try getExpr()
    plusLabels = []
    minusLabels = []
    proceduresCalled = []
    if isCSyntax { try gobbleThis(")") }
    if id.tokens.isEmpty { throw createParsingError("Empty process id at ") }
    let decls =
      try (peekAtAlgToken(1) == "begin" || peekAtAlgToken(1) == "{") ? [] : getVarDecls()
    try gobbleBeginOrLeftBrace()
    let body = try getStmtSeq()
    try gobbleEndOrRightBrace("process")
    if try peekAtAlgToken(1) == ";" { _ = try getAlgToken() }
    let result = PcalProcess()
    result.col = col
    result.line = line
    result.name = name
    result.fairness = 0
    result.minusLabels = minusLabels
    result.plusLabels = plusLabels
    result.proceduresCalled = proceduresCalled
    result.isEq = isEq
    result.id = id
    result.decls = decls
    result.body = body
    return result
  }

  func getUnusedLabel() -> String {
    let label = "\(session.params.labelRoot)\(nextLabelNum)"
    nextLabelNum += 1
    return allLabels.contains(label) ? getUnusedLabel() : label
  }

  func ensureLabel(_ statement: PcalStmt) {
    if !statement.lbl.isEmpty { return }
    statement.lbl = getUnusedLabel()
    addedLabels.append(statement.lbl)
    addedLabelsLocs.append(getPcalLocation(statement))
  }

  @discardableResult
  func addLabels(
    _ stmts: [PcalStmt],
    _ isFirstLabeled: Bool,
    _ isInWith: Bool,
    _ inAssigned: [String],
    _ outAssigned: inout [String]
  ) throws -> Bool {
    outAssigned = inAssigned
    var isNextLabeled = isFirstLabeled
    var hasStepLabel = false
    for innerStatement in stmts {
      if !innerStatement.lbl.isEmpty {
        hasStepLabel = true
        outAssigned.removeAll()
        if isInWith { throw PcalError("Label in `with' statement", innerStatement) }
      }
      if isNextLabeled {
        if isInWith {
          throw PcalError(
            "Statement follows `call' or `return' inside a `with' statement.", innerStatement)
        }
        ensureLabel(innerStatement)
        hasStepLabel = true
        outAssigned.removeAll()
        isNextLabeled = false
      }
      if let node = innerStatement as? PcalLabelIf {
        var thenAssigned: [String] = []
        var elseAssigned: [String] = []
        let isThenLabeled = try addLabels(
          node.unlabThen, false, isInWith, outAssigned, &thenAssigned)
        let elseLabeled = try addLabels(
          node.unlabElse, false, isInWith, outAssigned, &elseAssigned)
        isNextLabeled = elseLabeled || isThenLabeled
        outAssigned = getUnion(thenAssigned, elseAssigned)
        continue
      }
      if let node = innerStatement as? PcalLabelEither {
        var eitherAssigned: [String] = []
        for clause in node.clauses {
          var orAssigned: [String] = []
          let labeled = try addLabels(
            clause.unlabOr, false, isInWith, outAssigned, &orAssigned)
          isNextLabeled = labeled || isNextLabeled
          eitherAssigned = getUnion(orAssigned, eitherAssigned)
        }
        outAssigned = eitherAssigned
        continue
      }
      if let node = innerStatement as? PcalWhile {
        if isInWith { throw PcalError("`while' inside a `with' statement", innerStatement) }
        ensureLabel(innerStatement)
        hasStepLabel = true
        outAssigned.removeAll()
        var scratch: [String] = []
        _ = try addLabels(node.unlabDo, false, false, outAssigned, &scratch)
        isNextLabeled = false
        continue
      }
      if let node = innerStatement as? PcalWith {
        var withAssigned: [String] = []
        let input = isInWith ? inAssigned : []
        isNextLabeled = try addLabels(node.doStmts, false, true, input, &withAssigned)
        outAssigned = withAssigned
        if !isInWith && !isDisjoint(inAssigned, outAssigned) {
          ensureLabel(innerStatement)
          hasStepLabel = true
          outAssigned.removeAll()
        }
        continue
      }
      let isCall = innerStatement is PcalCall || innerStatement is PcalCallGoto
      let isReturn = innerStatement is PcalReturn || innerStatement is PcalCallReturn
      var assigned: [String] = []
      if let assign = innerStatement as? PcalAssign {
        assigned = getUnion([], assign.ass.map { $0.lhs.variable })
      } else if isCall || isReturn {
        assigned = ["stack"]
        var target: String?
        if let call = innerStatement as? PcalCall {
          target = call.to
        } else if let call = innerStatement as? PcalCallGoto {
          target = call.to
        }
        if isReturn || target == currentProcedure {
          for procedure in procedures {
            assigned.append(contentsOf: procedure.params.map { $0.name })
            assigned.append(contentsOf: procedure.decls.map { $0.name })
          }
        }
      }
      isNextLabeled = isCall || isReturn || innerStatement is PcalGoto
      if isDisjoint(outAssigned, assigned) {
        outAssigned = getUnion(outAssigned, assigned)
        continue
      }
      if isInWith {
        throw PcalError(
          innerStatement is PcalAssign
            ? "Second assignment to same variable inside a `with' statement"
            : "Call or return makes second assignment to a variable inside a `with' statement",
          innerStatement)
      }
      ensureLabel(innerStatement)
      hasStepLabel = true
      outAssigned.removeAll()
      outAssigned = assigned
    }
    return hasStepLabel || isNextLabeled
  }

  func fixStmtSeq(_ stmts: [PcalStmt]) throws {
    func split(_ sequence: [PcalStmt]) throws -> (unlabeled: [PcalStmt], labeled: [PcalLabeledStmt]) {
      let index = sequence.firstIndex { !$0.lbl.isEmpty }
      let unlabeled = index == nil ? sequence : Array(sequence[0..<index!])
      try fixStmtSeq(unlabeled)
      let labeled = try makeLabeledStmts(index == nil ? [] : Array(sequence[index!...]))
      return (unlabeled, labeled)
    }
    for statement in stmts {
      if let node = statement as? PcalLabelIf {
        let thenParts = try split(node.unlabThen)
        node.unlabThen = thenParts.unlabeled
        node.labThen = thenParts.labeled
        let elseParts = try split(node.unlabElse)
        node.unlabElse = elseParts.unlabeled
        node.labElse = elseParts.labeled
        continue
      }
      if let node = statement as? PcalLabelEither {
        for clause in node.clauses {
          let parts = try split(clause.unlabOr)
          clause.unlabOr = parts.unlabeled
          clause.labOr = parts.labeled
        }
        continue
      }
      if let node = statement as? PcalWhile {
        let parts = try split(node.unlabDo)
        node.unlabDo = parts.unlabeled
        node.labDo = parts.labeled
      }
    }
  }

  func makeLabeledStmts(_ stmts: [PcalStmt]) throws -> [PcalLabeledStmt] {
    var result: [PcalLabeledStmt] = []
    for statement in stmts {
      if statement.lbl.isEmpty && !result.isEmpty {
        result[result.count - 1].stmts.append(statement)
        continue
      }
      if statement.lbl.isEmpty {
        throw PcalBugError("Failure of assertion: Missing Label in MakeLabeledStmtSeq")
      }
      let labeled = PcalLabeledStmt()
      labeled.col = statement.col
      labeled.line = statement.line
      labeled.macroCol = statement.macroCol
      labeled.macroLine = statement.macroLine
      labeled.label = statement.lbl
      labeled.stmts = [statement]
      result.append(labeled)
    }
    for labeled in result { try fixStmtSeq(labeled.stmts) }
    return result
  }

  func classifyStmt(_ stmts: inout [PcalStmt], _ index: Int) throws -> Int {
    let node = stmts[index]
    if let labelIf = node as? PcalLabelIf {
      var thenStmts = labelIf.unlabThen
      let thenClass = try classifyStmtSeq(&thenStmts)
      labelIf.unlabThen = thenStmts
      for statement in labelIf.labThen {
        var inner = statement.stmts
        _ = try classifyStmtSeq(&inner)
        statement.stmts = inner
      }
      var elseStmts = labelIf.unlabElse
      let elseClass = try classifyStmtSeq(&elseStmts)
      labelIf.unlabElse = elseStmts
      for statement in labelIf.labElse {
        var inner = statement.stmts
        _ = try classifyStmtSeq(&inner)
        statement.stmts = inner
      }
      let isLabeled = !labelIf.labThen.isEmpty || !labelIf.labElse.isEmpty
      if isLabeled || thenClass == 2 || elseClass == 2 { return 2 }
      let replacement = PcalIf()
      replacement.test = labelIf.test
      replacement.thenStmts = labelIf.unlabThen
      replacement.elseStmts = labelIf.unlabElse
      stmts[index] = replacement
      return thenClass + elseClass > 0 ? 1 : 0
    }
    if let labelEither = node as? PcalLabelEither {
      var eitherClass = 0
      for clause in labelEither.clauses {
        var unlab = clause.unlabOr
        let unlabeledClass = max(eitherClass, try classifyStmtSeq(&unlab))
        clause.unlabOr = unlab
        for statement in clause.labOr {
          var inner = statement.stmts
          _ = try classifyStmtSeq(&inner)
          statement.stmts = inner
        }
        eitherClass = clause.labOr.isEmpty ? unlabeledClass : 2
      }
      if eitherClass == 2 { return 2 }
      let replacement = PcalEither()
      replacement.ors = labelEither.clauses.map { $0.unlabOr }
      stmts[index] = replacement
      return eitherClass
    }
    if let withNode = node as? PcalWith {
      var inner = withNode.doStmts
      let withClass = try classifyStmtSeq(&inner)
      withNode.doStmts = inner
      if withClass == 2 {
        throw PcalError(
          "with statement at \(getPcalLocation(withNode)) contains a labeled statement")
      }
      return withClass
    }
    if let whileNode = node as? PcalWhile {
      if index != 0 {
        throw PcalBugError(
          "ParseAlgorithm.ClassifyStmtSeq encountered `while' not at beginning of StmtSeq.")
      }
      var unlab = whileNode.unlabDo
      _ = try classifyStmtSeq(&unlab)
      whileNode.unlabDo = unlab
      for statement in whileNode.labDo {
        var inner = statement.stmts
        _ = try classifyStmtSeq(&inner)
        statement.stmts = inner
      }
      return 0
    }
    if node is PcalCall {
      return index + 1 < stmts.count && stmts[index + 1] is PcalReturn ? 0 : 1
    }
    if node is PcalReturn || node is PcalCallReturn {
      if currentProcedure == nil {
        throw PcalError("return statement not in a procedure at \(getPcalLocation(node))")
      }
      return 1
    }
    if node is PcalGoto || node is PcalCallGoto { return 1 }
    if node is PcalAssign || node is PcalWhen || node is PcalPrintS || node is PcalAssert
      || node is PcalSkip || node is PcalMacroCall
    {
      return 0
    }
    throw PcalBugError(
      "ParseAlgorithm.ClassifyStmtSeq encountered the unexpected statement type \(node.kind)")
  }

  func classifyStmtSeq(_ stmts: inout [PcalStmt]) throws -> Int {
    for index in 0..<stmts.count {
      let stmtClass = try classifyStmt(&stmts, index)
      if stmtClass == 0 { continue }
      if index == stmts.count - 1 { return stmtClass }
      throw PcalBugError(
        "Translator discovered later than it should have  that\n  Statement at \(getPcalLocation(stmts[index + 1])) must have a label"
      )
    }
    return 0
  }

  func makeLabeledStmtSeq(_ stmts: [PcalStmt]) throws -> [PcalLabeledStmt] {
    var inAssigned: [String] = []
    _ = try addLabels(stmts, true, false, [], &inAssigned)
    let result = try makeLabeledStmts(stmts)
    for statement in result {
      var inner = statement.stmts
      _ = try classifyStmtSeq(&inner)
      statement.stmts = inner
    }
    return result
  }

  func substituteInStmt(
    _ innerStatement: PcalStmt,
    _ args: [PcalExpr],
    _ names: [String],
    _ macroLine: Int,
    _ macroCol: Int
  ) throws -> PcalStmt {
    func substitute(_ expression: PcalExpr) throws -> PcalExpr {
      try getSubstitutedPcalExpr(expression, args, names)
    }
    func substituteAll(_ stmts: [PcalStmt]) throws -> [PcalStmt] {
      try stmts.map { try substituteInStmt($0, args, names, macroLine, macroCol) }
    }
    func substituteLabeled(_ stmts: [PcalLabeledStmt]) throws -> [PcalLabeledStmt] {
      try stmts.map { inner in
        let labeled = PcalLabeledStmt()
        labeled.label = inner.label
        labeled.stmts = try inner.stmts.map {
          try substituteInStmt($0, args, names, -1, 0)
        }
        return labeled
      }
    }
    let baseCol = innerStatement.col
    let baseLine = innerStatement.line
    let baseMacroCol = macroLine > 0 ? macroCol : innerStatement.macroCol
    let baseMacroLine = macroLine > 0 ? macroLine : innerStatement.macroLine

    if let node = innerStatement as? PcalAssign {
      let result = PcalAssign()
      result.col = baseCol
      result.line = baseLine
      result.macroCol = baseMacroCol
      result.macroLine = baseMacroLine
      result.ass = try node.ass.map {
        try substituteInSingleAssign($0, args, names, macroLine, macroCol)
      }
      return result
    }
    if let node = innerStatement as? PcalIf {
      let result = PcalIf()
      result.col = baseCol
      result.line = baseLine
      result.macroCol = baseMacroCol
      result.macroLine = baseMacroLine
      result.test = try substitute(node.test)
      result.thenStmts = try substituteAll(node.thenStmts)
      result.elseStmts = try substituteAll(node.elseStmts)
      return result
    }
    if let node = innerStatement as? PcalEither {
      let result = PcalEither()
      result.col = baseCol
      result.line = baseLine
      result.macroCol = baseMacroCol
      result.macroLine = baseMacroLine
      result.ors = try node.ors.map { try substituteAll($0) }
      return result
    }
    if let node = innerStatement as? PcalWith {
      let result = PcalWith()
      result.col = baseCol
      result.line = baseLine
      result.macroCol = baseMacroCol
      result.macroLine = baseMacroLine
      result.variable = node.variable
      result.isEq = node.isEq
      result.exp = try substitute(node.exp)
      result.doStmts = try substituteAll(node.doStmts)
      return result
    }
    if let node = innerStatement as? PcalWhen {
      let result = PcalWhen()
      result.col = baseCol
      result.line = baseLine
      result.macroCol = baseMacroCol
      result.macroLine = baseMacroLine
      result.exp = try substitute(node.exp)
      return result
    }
    if let node = innerStatement as? PcalAssert {
      let result = PcalAssert()
      result.col = baseCol
      result.line = baseLine
      result.macroCol = baseMacroCol
      result.macroLine = baseMacroLine
      result.exp = try substitute(node.exp)
      return result
    }
    if let node = innerStatement as? PcalPrintS {
      let result = PcalPrintS()
      result.col = baseCol
      result.line = baseLine
      result.macroCol = baseMacroCol
      result.macroLine = baseMacroLine
      result.exp = try substitute(node.exp)
      return result
    }
    if innerStatement is PcalSkip {
      let result = PcalSkip()
      result.col = baseCol
      result.line = baseLine
      result.macroCol = macroLine > 0 ? macroCol : 0
      result.macroLine = macroLine > 0 ? macroLine : -1
      return result
    }
    if let node = innerStatement as? PcalWhile {
      let result = PcalWhile()
      result.col = baseCol
      result.line = baseLine
      result.macroCol = baseMacroCol
      result.macroLine = baseMacroLine
      result.test = try substitute(node.test)
      result.unlabDo = try substituteAll(node.unlabDo)
      result.labDo = try substituteLabeled(node.labDo)
      return result
    }
    if let node = innerStatement as? PcalLabelIf {
      let result = PcalLabelIf()
      result.col = baseCol
      result.line = baseLine
      result.macroCol = baseMacroCol
      result.macroLine = baseMacroLine
      result.test = try substitute(node.test)
      result.unlabThen = try substituteAll(node.unlabThen)
      result.labThen = try substituteLabeled(node.labThen)
      result.unlabElse = try substituteAll(node.unlabElse)
      result.labElse = try substituteLabeled(node.labElse)
      return result
    }
    if let node = innerStatement as? PcalLabelEither {
      let result = PcalLabelEither()
      result.col = baseCol
      result.line = baseLine
      result.macroCol = baseMacroCol
      result.macroLine = baseMacroLine
      result.clauses = try node.clauses.map { clause in
        let newClause = PcalClause()
        newClause.labOr = try substituteLabeled(clause.labOr)
        newClause.unlabOr = try substituteAll(clause.unlabOr)
        return newClause
      }
      return result
    }
    if let node = innerStatement as? PcalCall {
      let result = PcalCall()
      result.col = baseCol
      result.line = baseLine
      result.macroCol = baseMacroCol
      result.macroLine = baseMacroLine
      result.to = node.to
      result.returnTo = node.returnTo
      result.args = try substitutePcalExprs(node.args, args, names)
      return result
    }
    if let node = innerStatement as? PcalReturn {
      let result = PcalReturn()
      result.col = baseCol
      result.line = baseLine
      result.macroCol = baseMacroCol
      result.macroLine = baseMacroLine
      result.from = node.from
      return result
    }
    if let node = innerStatement as? PcalCallReturn {
      let result = PcalCallReturn()
      result.col = baseCol
      result.line = baseLine
      result.macroCol = baseMacroCol
      result.macroLine = baseMacroLine
      result.to = node.to
      result.from = node.from
      result.args = try substitutePcalExprs(node.args, args, names)
      return result
    }
    if let node = innerStatement as? PcalCallGoto {
      let result = PcalCallGoto()
      result.col = baseCol
      result.line = baseLine
      result.macroCol = baseMacroCol
      result.macroLine = baseMacroLine
      result.to = node.to
      result.after = node.after
      result.args = try substitutePcalExprs(node.args, args, names)
      return result
    }
    if let node = innerStatement as? PcalGoto {
      let result = PcalGoto()
      result.col = baseCol
      result.line = baseLine
      result.macroCol = baseMacroCol
      result.macroLine = baseMacroLine
      result.to = node.to
      return result
    }
    throw PcalBugError(
      "Found unexpected statement type in macro at\(getPcalLocation(innerStatement))")
  }

  func substituteInSingleAssign(
    _ assign: PcalSingleAssign,
    _ args: [PcalExpr],
    _ names: [String],
    _ macroLine: Int,
    _ macroCol: Int
  ) throws -> PcalSingleAssign {
    let rhs = try getSubstitutedPcalExpr(assign.rhs, args, names)
    let lhs = PcalLhs()
    lhs.variable = assign.lhs.variable
    lhs.sub =
      assign.lhs.sub.tokens.isEmpty
      ? assign.lhs.sub : try getSubstitutedPcalExpr(assign.lhs.sub, args, names)
    let result = PcalSingleAssign()
    result.col = assign.col
    result.line = assign.line
    result.macroCol = macroLine > 0 ? macroCol : assign.macroCol
    result.macroLine = macroLine > 0 ? macroLine : assign.macroLine
    result.lhs = lhs
    result.rhs = rhs
    guard let index = names.firstIndex(of: lhs.variable) else { return result }
    let argument = args[index]
    let varToken = try getPcalTokenAt(argument, PcalCoord(line: 0, item: 0))
    if varToken.type != PcalTokenKind.ident {
      throw PcalError(
        "Macro expansion substitutes `\(varToken.string)' for assignment variable\n    at \(getPcalLocation(result))"
      )
    }
    lhs.variable = varToken.string
    if stepPcalCoord(argument, PcalCoord(line: 0, item: 0), 1) == nil { return result }
    let copy = clonePcalExpr(argument)
    copy.tokens[0].removeFirst()
    normalizePcalExpr(copy)
    if lhs.sub.tokens.isEmpty {
      lhs.sub = copy
    } else {
      try prependPcalExpr(lhs.sub, copy, 0)
    }
    return result
  }

  func expandMacrosInStmtSeq(_ stmts: inout [PcalStmt], _ macros: [PcalMacro]) throws {
    var expanded: [PcalStmt] = []
    for node in stmts {
      if let labelIf = node as? PcalLabelIf {
        try expandMacrosInStmtSeq(&labelIf.unlabThen, macros)
        try expandMacrosInStmtSeq(&labelIf.unlabElse, macros)
        expanded.append(node)
      } else if let labelEither = node as? PcalLabelEither {
        for clause in labelEither.clauses {
          try expandMacrosInStmtSeq(&clause.unlabOr, macros)
        }
        expanded.append(node)
      } else if let withNode = node as? PcalWith {
        try expandMacrosInStmtSeq(&withNode.doStmts, macros)
        expanded.append(node)
      } else if let whileNode = node as? PcalWhile {
        try expandMacrosInStmtSeq(&whileNode.unlabDo, macros)
        expanded.append(node)
      } else if let call = node as? PcalMacroCall {
        expanded.append(contentsOf: try expandMacroCall(call, macros))
      } else {
        expanded.append(node)
      }
    }
    stmts = expanded
  }

  func expandMacroCall(_ call: PcalMacroCall, _ macros: [PcalMacro]) throws -> [PcalStmt] {
    guard let definition = macros.last(where: { $0.name == call.name }) else {
      throw PcalError("Macro \(call.name) undefined,\n    at \(getPcalLocation(call))")
    }
    if definition.params.count != call.args.count {
      throw PcalError(
        "Macro \(call.name) called with wrong number of arguments at \n    \(getPcalLocation(call))"
      )
    }
    let result = try definition.body.map {
      try substituteInStmt($0, call.args, definition.params, call.line, call.col)
    }
    if !result.isEmpty { result[0].lbl = call.lbl }
    return result
  }

  func checkForDuplicateMacros(_ macros: [PcalMacro]) throws {
    for index in 0..<macros.count {
      let name = macros[index].name
      for other in (index + 1)..<macros.count {
        if name == macros[other].name {
          throw PcalError("Multiple definitions of macro name `\(name)'")
        }
      }
    }
  }

  func checkBody(_ body: [PcalStmt]) {
    if body.isEmpty { return }
    func keepPC() { shouldOmitPC = false }
    let labeled = body[0]
    if body.count > 1 || !(labeled is PcalLabeledStmt) {
      keepPC()
      return
    }
    guard let labeledStmt = labeled as? PcalLabeledStmt else { return }
    if labeledStmt.stmts.isEmpty { return }
    let whileStmt = labeledStmt.stmts[0]
    if labeledStmt.stmts.count > 1 || !(whileStmt is PcalWhile) {
      keepPC()
      return
    }
    guard let whileNode = whileStmt as? PcalWhile else { return }
    if !isOneTokenPcalExpr(whileNode.test) || whileNode.test.tokens[0][0].string != "TRUE" {
      keepPC()
      return
    }
    if !whileNode.labDo.isEmpty { shouldOmitPC = false }
    let hasLabeled = whileNode.unlabDo.contains {
      $0 is PcalLabelIf || $0 is PcalLabelEither || $0 is PcalLabeledStmt
    }
    if hasLabeled { shouldOmitPC = false }
  }

  func throwAddedLabels() throws -> Never {
    let header =
      addedLabels.count > 1
      ? "Missing labels at the following locations:" : "Missing label at the following location:"
    throw PcalError(([header] + addedLabelsLocs).joined(separator: "\n     "))
  }

  func fixProcedures(_ macros: [PcalMacro]) throws {
    for procedure in procedures {
      currentProcedure = procedure.name
      try expandMacrosInStmtSeq(&procedure.body, macros)
      procedure.body = try makeLabeledStmtSeq(procedure.body)
    }
  }

  func parse() throws -> PcalAlgorithm {
    if isFairAlgorithm {
      let fairKeyword = try getAlgToken()
      if fairKeyword != "algorithm" {
        throw createParsingError("`--fair' not followed by `algorithm'")
      }
    }
    let name = try getAlgToken()
    isCSyntax = try peekAtAlgToken(1) == "{"
    if isCSyntax { try mustGobbleThis("{") }
    let isVariableDecl = try peekAtAlgToken(1) == "variable" || peekAtAlgToken(1) == "variables"
    let decls = isVariableDecl ? try getVarDecls() : []
    var defs = createPcalExpr()
    if try peekAtAlgToken(1) == "define" {
      try mustGobbleThis("define")
      if isCSyntax { try gobbleThis("{") }
      defs = try getExpr(isDefineBlock: true)
      try gobbleEndOrRightBrace("define")
      try gobbleThis(";")
    }
    var macros: [PcalMacro] = []
    while try peekAtAlgToken(1) == "macro" { macros.append(try getMacro(macros)) }
    while try peekAtAlgToken(1) == "procedure" {
      procedures.append(try getProcedure())
      shouldOmitPC = false
    }
    let firstLookahead = try peekAtAlgToken(1)
    var isMultiprocess = firstLookahead == "process"
    if firstLookahead == "fair" {
      let secondLookahead = try peekAtAlgToken(2)
      if secondLookahead == "process" {
        isMultiprocess = true
      } else if secondLookahead == "+" {
        isMultiprocess = try peekAtAlgToken(3) == "process"
      }
    }
    if isMultiprocess {
      var procs: [PcalProcess] = []
      while true {
        let processKeyword = try peekAtAlgToken(1)
        if processKeyword != "fair" && processKeyword != "process" { break }
        let isFair = processKeyword == "fair"
        if isFair { try mustGobbleThis("fair") }
        let afterFair = try peekAtAlgToken(1)
        let isStronglyFair = isFair && afterFair == "+"
        if isStronglyFair { try mustGobbleThis("+") }
        let fairness =
          isStronglyFair || (!isFair && session.params.fairnessOption == "sf")
          ? 2 : (isFair || session.params.fairnessOption == "wf" ? 1 : 0)
        let process = try getProcess()
        process.fairness = fairness
        procs.append(process)
      }
      try gobbleEndOrRightBrace("algorithm")
      try checkForDuplicateMacros(macros)
      for proc in procs {
        try expandMacrosInStmtSeq(&proc.body, macros)
        proc.body = try makeLabeledStmtSeq(proc.body)
        checkBody(proc.body)
      }
      try fixProcedures(macros)
      if !addedLabels.isEmpty {
        if !session.params.labelFlag { try throwAddedLabels() }
        session.log("Labels added.")
      }
      if isGotoDoneUsed || isGotoUsed { shouldOmitPC = false }
      let result = PcalMultiprocess()
      result.name = name
      result.decls = decls
      result.defs = defs
      result.prcds = procedures
      result.procs = procs
      return result
    }
    let versionFairToken = try peekAtAlgToken(1)
    if session.params.inputVersionNumber == 1500 && versionFairToken == "fair" {
      try gobbleThis("fair")
      if try peekAtAlgToken(1) == "+" { try gobbleThis("+") }
      session.params.fairnessOption = "wf"
    }
    if isFairAlgorithm {
      if !["", "wf", "wfNext"].contains(session.params.fairnessOption) {
        session.log("Warning: Option `\(session.params.fairnessOption)' specified for --fair algorithm.")
      }
      session.params.fairnessOption = "wf"
    }
    try gobbleBeginOrLeftBrace()
    var body = try getStmtSeq()
    if let last = procedures.last {
      last.plusLabels = plusLabels
      last.minusLabels = minusLabels
      last.proceduresCalled = proceduresCalled
    }
    try checkForDuplicateMacros(macros)
    try expandMacrosInStmtSeq(&body, macros)
    try fixProcedures(macros)
    if isCSyntax { try gobbleThis("}") }
    try gobbleEndOrRightBrace("algorithm")
    let labeledBody = try makeLabeledStmtSeq(body)
    if !addedLabels.isEmpty {
      if hasLabel && !session.params.labelFlag { try throwAddedLabels() }
      session.log("Labels added.")
    }
    if isGotoUsed || isGotoDoneUsed { shouldOmitPC = false }
    checkBody(labeledBody)
    let result = PcalUniprocess()
    result.name = name
    result.decls = decls
    result.defs = defs
    result.prcds = procedures
    result.body = labeledBody
    return result
  }
}

func parsePcalAlgorithm(
  _ session: PcalSession,
  _ reader: PcalCharReader,
  _ isFairAlgorithm: Bool
) throws -> PcalParseResult {
  let parser = PcalParser(session: session, reader: reader, isFairAlgorithm: isFairAlgorithm)
  do {
    let ast = try parser.parse()
    return PcalParseResult(
      ast: ast, shouldOmitPC: parser.shouldOmitPC,
      hasDefaultInitialization: parser.hasDefaultInitialization)
  } catch let error as PcalRuntimeError {
    _ = error
    throw parser.createParsingError("Unknown error at or before")
  }
}
