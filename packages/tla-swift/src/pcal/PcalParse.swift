/// tla-ts src/pcal/parse.ts

final class PcalSession {
  var params: PcalParams
  var tokenizer: PcalTokenizerState
  var lookahead: (tokens: [String], columns: [Int], lines: [Int])
  var lastToken: (column: Int, line: Int)
  var isInMacro: Bool
  var log: (String) throws -> Void

  init(_ log: @escaping (String) throws -> Void) {
    params = createPcalParams()
    tokenizer = createPcalTokenizerState()
    lookahead = (
      Array(repeating: "", count: 10),
      Array(repeating: 0, count: 10),
      Array(repeating: 0, count: 10)
    )
    lastToken = (0, 0)
    isInMacro = false
    self.log = log
  }
}

func createPcalSession(_ log: @escaping (String) throws -> Void) -> PcalSession {
  PcalSession(log)
}

struct PcalParseResult {
  var ast: PcalAlgorithm
  var shouldOmitPC: Bool
  var hasDefaultInitialization: Bool
}

private func createDefaultVarInit() -> PcalExpr {
  createNormalizedPcalExpr([[createPcalToken("defaultInitValue", 0, 0)]])
}

func getUnion(_ first: [String], _ second: [String]) -> [String] {
  first
    + second.enumerated().filter { index, name in
      !first.contains(name) && second.firstIndex(of: name) == index
    }.map(\.element)
}

func isDisjoint(_ first: [String], _ second: [String]) -> Bool {
  !second.contains { first.contains($0) }
}

func copyInto(_ source: [String], _ target: inout [String]) {
  target = source
}

func parsePcalAlgorithm(
  _ session: PcalSession, _ reader: PcalCharReader, _ isFairAlgorithm: Bool
) throws -> PcalParseResult {
  try PcalParser(session, reader, isFairAlgorithm).run()
}

final class PcalParser {
  let session: PcalSession
  let reader: PcalCharReader
  let isFairAlgorithm: Bool
  var params: PcalParams {
    get { session.params }
    set { session.params = newValue }
  }
  var lookahead: (tokens: [String], columns: [Int], lines: [Int]) {
    get { session.lookahead }
    set { session.lookahead = newValue }
  }
  var lastToken: (column: Int, line: Int) {
    get { session.lastToken }
    set { session.lastToken = newValue }
  }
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
  // JS shares these three arrays between the parser and the last procedure in a uniprocess.
  var lastProcedure: PcalProcedure?
  var isGotoUsed = false
  var isGotoDoneUsed = false
  var shouldOmitPC: Bool

  init(_ session: PcalSession, _ reader: PcalCharReader, _ isFairAlgorithm: Bool) {
    self.session = session
    self.reader = reader
    self.isFairAlgorithm = isFairAlgorithm
    shouldOmitPC = session.params.inputVersionNumber >= 1500
  }

  func createParsingError(_ message: String) -> PcalError {
    PcalError("\(message)\n    line \(lastToken.line), column \(lastToken.column)")
  }

  func getAlgToken() throws -> String {
    if lookaheadSize == 0 {
      _ = try peekPcalReader(reader)
      lastToken.column = reader.vcolumn + 1
      lastToken.line = reader.line + 1
      return try getPcalAlgorithmToken(session.tokenizer, reader)
    }
    lastToken.column = lookahead.columns[0] + 1
    lastToken.line = lookahead.lines[0] + 1
    let result = lookahead.tokens[0]
    for index in 1..<lookaheadSize {
      lookahead.tokens[index - 1] = lookahead.tokens[index]
      lookahead.columns[index - 1] = lookahead.columns[index]
      lookahead.lines[index - 1] = lookahead.lines[index]
    }
    lookaheadSize -= 1
    return result
  }

  func peekAtAlgToken(_ tokenNumber: Int) throws -> String {
    while lookaheadSize < tokenNumber {
      let size = lookaheadSize
      if try peekPcalReader(reader) == "\t" {
        throw PcalError(
          "Premature end of file, perhaps because of unclosed comment, near\n    line \(lookahead.lines[size] + 1), column \(lookahead.columns[size] + 1)"
        )
      }
      lookahead.columns[size] = reader.vcolumn
      lookahead.lines[size] = reader.line
      lookahead.tokens[size] = try getPcalAlgorithmToken(session.tokenizer, reader)
      lookaheadSize += 1
    }
    return lookahead.tokens[tokenNumber - 1]
  }

  func peekPastAlgToken(_ tokenNumber: Int) throws -> String {
    if tokenNumber < lookaheadSize {
      throw PcalBugError(
        "ParseAlgorithm.PeekPastAlgToken called to peek after a token\n    it has already peeked at"
      )
    }
    while tokenNumber > lookaheadSize {
      lookahead.tokens[lookaheadSize] = try getPcalAlgorithmToken(session.tokenizer, reader)
      lookaheadSize += 1
    }
    return try peekPcalReader(reader)
  }

  func getExpr(_ isDefineBlock: Bool = false) throws -> PcalExpr {
    if lookaheadSize != 0 {
      throw PcalBugError("ParseAlgorithm: GetExpr called after lookahead")
    }
    let result = try tokenizePcalExpr(session.tokenizer, reader, isDefineBlock)
    lookahead.tokens[0] = session.tokenizer.delimiter
    lookahead.columns[0] = session.tokenizer.delimiterCol
    lookahead.lines[0] = session.tokenizer.delimiterLine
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
      if endings.utf8.split(separator: 32).contains(where: { $0.elementsEqual(next.utf8) }) {
        return
      }
      let statements = "if either while with call return goto print assert skip"
      if statements.utf8.split(separator: 32).contains(where: { $0.elementsEqual(next.utf8) }) {
        throw PcalError(
          "Missing `;' before line \(lookahead.lines[0] + 1), column \(lookahead.columns[0] + 1)"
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
    try gobbleThis(peekAtAlgToken(1) == "," ? "," : ";")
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
    var base = createPcalBase()
    let name = try getAlgToken()
    base.col = lastToken.column
    base.line = lastToken.line
    let declaration = PcalVarDecl(base, var: name, isEq: true, val: createDefaultVarInit())
    if try !["=", "\\in", "∈"].contains(peekAtAlgToken(1)) {
      hasDefaultInitialization = true
      return declaration
    }
    declaration.isEq = try gobbleEqualOrIf()
    declaration.val = try getExpr()
    if declaration.val.tokens.isEmpty { throw PcalRuntimeError("NullPointerException") }
    return declaration
  }

  func getVarDecls() throws -> [PcalVarDecl] {
    try gobbleVariables()
    var result: [PcalVarDecl] = []
    let ends = ["begin", "{", "procedure", "process", "fair", "define", "macro"]
    while try !ends.contains(peekAtAlgToken(1)) {
      result.append(try getVarDecl())
      try gobbleCommaOrSemicolon()
    }
    return result
  }

  func getPVarDecl() throws -> PcalPVarDecl {
    var base = createPcalBase()
    let name = try getAlgToken()
    base.col = lastToken.column
    base.line = lastToken.line
    let declaration = PcalPVarDecl(base, var: name, val: createDefaultVarInit())
    if try peekAtAlgToken(1) != "=" {
      hasDefaultInitialization = true
      return declaration
    }
    try gobbleThis("=")
    declaration.val = try getExpr()
    if declaration.val.tokens.isEmpty { throw PcalRuntimeError("NullPointerException") }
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
    let token = try peekAtAlgToken(1)
    if keywords.utf8.split(separator: 32).contains(where: { $0.elementsEqual(token.utf8) }) {
      return false
    }
    let rest = Array(try peekPcalReader(reader).utf16)
    return !rest.isEmpty && rest[0] == 58 && !(rest.count > 1 && rest[1] == 61)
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
      lastProcedure?.plusLabels = plusLabels
    } else {
      minusLabels.append(label)
      lastProcedure?.minusLabels = minusLabels
    }
    shouldOmitPC = false
    return label
  }

  func getMacro(_ macros: [PcalMacro]) throws -> PcalMacro {
    session.isInMacro = true
    try mustGobbleThis("macro")
    var base = createPcalBase()
    base.col = lastToken.column
    base.line = lastToken.line
    let result = PcalMacro(base, name: try getAlgToken(), params: [], body: [])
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
    var base = createPcalBase()
    base.col = lastToken.column
    base.line = lastToken.line
    let result = PcalProcedure(
      base, name: try getAlgToken(), minusLabels: [], plusLabels: [], proceduresCalled: [],
      params: [], decls: [], body: [])
    currentProcedure = result.name
    lastProcedure = nil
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
    lastProcedure = result
    return result
  }

  func getProcess() throws -> PcalProcess {
    try gobbleThis("process")
    let col = lastToken.column
    let line = lastToken.line
    if isCSyntax { try gobbleThis("(") }
    let name = try getAlgToken()
    let isEq = try gobbleEqualOrIf()
    let id = try getExpr()
    lastProcedure = nil
    plusLabels = []
    minusLabels = []
    proceduresCalled = []
    if isCSyntax { try gobbleThis(")") }
    if id.tokens.isEmpty { throw createParsingError("Empty process id at ") }
    let decls = try peekAtAlgToken(1) == "begin" || peekAtAlgToken(1) == "{" ? [] : getVarDecls()
    try gobbleBeginOrLeftBrace()
    let body = try getStmtSeq()
    try gobbleEndOrRightBrace("process")
    if try peekAtAlgToken(1) == ";" { _ = try getAlgToken() }
    var base = createPcalBase()
    base.col = col
    base.line = line
    return PcalProcess(
      base, name: name, fairness: 0, minusLabels: minusLabels, plusLabels: plusLabels,
      proceduresCalled: proceduresCalled, isEq: isEq, id: id, decls: decls, body: body)
  }

  func getUnusedLabel() -> String {
    let label = "\(params.labelRoot)\(nextLabelNum)"
    nextLabelNum += 1
    return allLabels.contains(label) ? getUnusedLabel() : label
  }

  func ensureLabel(_ statement: PcalStmt) {
    if statement.base.lbl != "" { return }
    statement.base.lbl = getUnusedLabel()
    addedLabels.append(statement.base.lbl)
    addedLabelsLocs.append(getPcalLocation(statement.base))
  }

  func checkForDuplicateMacros(_ macros: [PcalMacro]) throws {
    for index in macros.indices {
      let name = macros[index].name
      for other in (index + 1)..<macros.count {
        if name == macros[other].name {
          throw PcalError("Multiple definitions of macro name `\(name)'")
        }
      }
    }
  }

  func checkBody(_ body: [PcalStmt]) {
    guard let first = body.first else { return }
    func keepPC() { shouldOmitPC = false }
    guard body.count == 1, let labeled = first as? PcalLabeledStmt else { return keepPC() }
    guard let firstStmt = labeled.stmts.first else { return }
    guard labeled.stmts.count == 1, let whileStmt = firstStmt as? PcalWhile else { return keepPC() }
    if !isOneTokenPcalExpr(whileStmt.test) || whileStmt.test.tokens[0][0].string != "TRUE" {
      return keepPC()
    }
    if !whileStmt.labDo.isEmpty { shouldOmitPC = false }
    let hasLabeled = whileStmt.unlabDo.contains {
      ["LabelIf", "LabelEither", "LabeledStmt"].contains($0.kind)
    }
    if hasLabeled { shouldOmitPC = false }
  }

  func throwAddedLabels() throws -> Never {
    let header =
      addedLabels.count > 1
      ? "Missing labels at the following locations:"
      : "Missing label at the following location:"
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
    if try isFairAlgorithm && getAlgToken() != "algorithm" {
      throw createParsingError("`--fair' not followed by `algorithm'")
    }
    let name = try getAlgToken()
    isCSyntax = try peekAtAlgToken(1) == "{"
    if isCSyntax { try mustGobbleThis("{") }
    let decls =
      try peekAtAlgToken(1) == "variable" || peekAtAlgToken(1) == "variables" ? getVarDecls() : []
    var defs = createPcalExpr()
    if try peekAtAlgToken(1) == "define" {
      try mustGobbleThis("define")
      if isCSyntax { try gobbleThis("{") }
      defs = try getExpr(true)
      try gobbleEndOrRightBrace("define")
      try gobbleThis(";")
    }
    var macros: [PcalMacro] = []
    while try peekAtAlgToken(1) == "macro" { macros.append(try getMacro(macros)) }
    while try peekAtAlgToken(1) == "procedure" {
      procedures.append(try getProcedure())
      shouldOmitPC = false
    }
    let isMultiprocess =
      try
      (peekAtAlgToken(1) == "fair"
      && (peekAtAlgToken(2) == "process"
        || (peekAtAlgToken(2) == "+" && peekAtAlgToken(3) == "process")))
      || peekAtAlgToken(1) == "process"
    if isMultiprocess {
      return try parseMultiprocess(name, decls, defs, macros)
    }
    if try params.inputVersionNumber == 1500 && peekAtAlgToken(1) == "fair" {
      try gobbleThis("fair")
      if try peekAtAlgToken(1) == "+" { try gobbleThis("+") }
      params.fairnessOption = "wf"
    }
    if isFairAlgorithm {
      if !["", "wf", "wfNext"].contains(params.fairnessOption) {
        try session.log(
          "Warning: Option `\(params.fairnessOption)' specified for --fair algorithm.")
      }
      params.fairnessOption = "wf"
    }
    try gobbleBeginOrLeftBrace()
    var body = try getStmtSeq()
    try checkForDuplicateMacros(macros)
    try expandMacrosInStmtSeq(&body, macros)
    try fixProcedures(macros)
    if isCSyntax { try gobbleThis("}") }
    try gobbleEndOrRightBrace("algorithm")
    let labeledBody = try makeLabeledStmtSeq(body)
    if !addedLabels.isEmpty {
      if hasLabel && !params.labelFlag { try throwAddedLabels() }
      try session.log("Labels added.")
    }
    if isGotoUsed || isGotoDoneUsed { shouldOmitPC = false }
    checkBody(labeledBody)
    return PcalUniprocess(
      createPcalBase(), name: name, decls: decls, defs: defs, prcds: procedures, body: labeledBody)
  }

  func parseMultiprocess(
    _ name: String, _ decls: [PcalVarDecl], _ defs: PcalExpr, _ macros: [PcalMacro]
  ) throws -> PcalAlgorithm {
    var procs: [PcalProcess] = []
    while try peekAtAlgToken(1) == "fair" || peekAtAlgToken(1) == "process" {
      let isFair = try peekAtAlgToken(1) == "fair"
      if isFair { try mustGobbleThis("fair") }
      let isStronglyFair = try isFair && peekAtAlgToken(1) == "+"
      if isStronglyFair { try mustGobbleThis("+") }
      let fairness =
        isStronglyFair || (!isFair && params.fairnessOption == "sf")
        ? 2 : isFair || params.fairnessOption == "wf" ? 1 : 0
      let proc = try getProcess()
      proc.fairness = fairness
      procs.append(proc)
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
      if !params.labelFlag { try throwAddedLabels() }
      try session.log("Labels added.")
    }
    if isGotoDoneUsed || isGotoUsed { shouldOmitPC = false }
    return PcalMultiprocess(
      createPcalBase(), name: name, decls: decls, defs: defs, prcds: procedures, procs: procs)
  }

  func run() throws -> PcalParseResult {
    // HACK: getAlgorithm turns any RuntimeException into a parsing error at the last token.
    do {
      let ast = try parse()
      return PcalParseResult(
        ast: ast, shouldOmitPC: shouldOmitPC, hasDefaultInitialization: hasDefaultInitialization)
    } catch is PcalRuntimeError {
      throw createParsingError("Unknown error at or before")
    }
  }
}
