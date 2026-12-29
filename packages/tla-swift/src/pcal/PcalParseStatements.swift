/// tla-ts src/pcal/parse.ts

extension PcalParser {
  func getStmtSeq() throws -> [PcalStmt] {
    var result: [PcalStmt] = []
    func isEnd(_ token: String) -> Bool {
      (!isCSyntax && ["end", "else", "elsif", "or"].contains(token)) || (isCSyntax && token == "}")
    }
    while try !isEnd(peekAtAlgToken(1)) { result += try getCStmt() }
    if isCSyntax && result.isEmpty { throw createParsingError("Empty statement list") }
    return result
  }

  func getCStmtSeq(_ label: String) throws -> [PcalStmt] {
    try mustGobbleThis("{")
    let result = try getStmtSeq()
    try gobbleThis("}")
    try gobbleThis(";")
    if label != "" {
      let first = try getElement(result, 0)
      if first.base.lbl != "" { throw PcalError("Duplicate labeling of statement", first) }
      first.base.lbl = label
    }
    return result
  }

  func getCStmt() throws -> [PcalStmt] {
    let label = try getLabel()
    if try isCSyntax && peekAtAlgToken(1) == "{" { return try getCStmtSeq(label) }
    let statement = try getStmt()
    statement.base.lbl = label
    return [statement]
  }

  func getStmt() throws -> PcalStmt {
    let next = try peekAtAlgToken(1)
    if next == "if" { return try getIf(0) }
    if next == "either" { return try getEither() }
    if next == "with" { return try getWith(0) }
    if next == "when" || next == "await" {
      try mustGobbleThis(next)
      let col = lastToken.column
      let line = lastToken.line
      let exp = try getExpr()
      if exp.tokens.isEmpty { throw PcalRuntimeError("NullPointerException") }
      try gobbleThis(";")
      var base = createPcalBase()
      base.col = col
      base.line = line
      return PcalWhen(base, exp: exp)
    }
    if next == "print" || next == "assert" {
      try mustGobbleThis(next)
      let col = lastToken.column
      let line = lastToken.line
      let exp = try getExpr()
      if exp.tokens.isEmpty {
        throw createParsingError("Empty expression in \(next) statement at ")
      }
      try gobbleThis(";")
      var base = createPcalBase()
      base.col = col
      base.line = line
      return next == "print" ? PcalPrintS(base, exp: exp) : PcalAssert(base, exp: exp)
    }
    if next == "skip" {
      try mustGobbleThis("skip")
      var base = createPcalBase()
      base.col = lastToken.column
      base.line = lastToken.line
      let skip = PcalSkip(base)
      try gobbleThis(";")
      return skip
    }
    if next == "call" { return try getCallOrCallReturnOrCallGoto() }
    if next == "return" {
      try mustGobbleThis("return")
      var base = createPcalBase()
      base.col = lastToken.column
      base.line = lastToken.line
      let result = PcalReturn(base, from: currentProcedure)
      try gobbleThis(";")
      return result
    }
    if next == "goto" {
      try mustGobbleThis("goto")
      let col = lastToken.column
      let line = lastToken.line
      let target = try getAlgToken()
      isGotoUsed = true
      if target == "Done" || target == "\"Done\"" { isGotoDoneUsed = true }
      try gobbleThis(";")
      var base = createPcalBase()
      base.col = col
      base.line = line
      return PcalGoto(base, to: target)
    }
    if next == "while" { return try getWhile() }
    if try peekPastAlgToken(1).utf16.first == 40 { return try getMacroCall() }
    return try getAssign()
  }

  func getWhile() throws -> PcalStmt {
    try mustGobbleThis("while")
    let col = lastToken.column
    let line = lastToken.line
    if isCSyntax { try gobbleThis("(") }
    let test = try getExpr()
    if isCSyntax { try gobbleThis(")") }
    if test.tokens.isEmpty { throw createParsingError("Empty while test at ") }
    if !isCSyntax { try gobbleThis("do") }
    let unlabDo = try isCSyntax ? getCStmt() : getStmtSeq()
    if !isCSyntax {
      try gobbleThis("end")
      try gobbleThis("while")
      try gobbleThis(";")
    }
    if unlabDo.isEmpty { throw createParsingError("Missing body of while statement at") }
    var base = createPcalBase()
    base.col = col
    base.line = line
    return PcalWhile(base, test: test, unlabDo: unlabDo, labDo: [])
  }

  func getIf(_ depth: Int) throws -> PcalLabelIf {
    try mustGobbleThis(depth == 0 ? "if" : "elsif")
    var base = createPcalBase()
    base.col = lastToken.column
    base.line = lastToken.line
    let result = PcalLabelIf(
      base, test: createPcalExpr(), unlabThen: [], labThen: [], unlabElse: [], labElse: [])
    if isCSyntax { try gobbleThis("(") }
    result.test = try getExpr()
    if isCSyntax { try gobbleThis(")") }
    if result.test.tokens.isEmpty { throw createParsingError("Empty if test at ") }
    if !isCSyntax { try gobbleThis("then") }
    result.unlabThen = try isCSyntax ? getCStmt() : getStmtSeq()
    let next = try peekAtAlgToken(1)
    if next == "else" {
      try mustGobbleThis("else")
      result.unlabElse = try isCSyntax ? getCStmt() : getStmtSeq()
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
    var base = createPcalBase()
    base.col = lastToken.column
    base.line = lastToken.line
    let result = PcalLabelEither(base, clauses: [])
    while true {
      let clause = PcalClause(
        createPcalBase(), unlabOr: try isCSyntax ? getCStmt() : getStmtSeq(), labOr: [])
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
    var base = createPcalBase()
    base.col = lastToken.column
    base.line = lastToken.line
    let result = PcalWith(base, var: try getAlgToken(), isEq: true, exp: createPcalExpr(), Do: [])
    result.isEq = try gobbleEqualOrIf()
    result.exp = try getExpr()
    if try !isCSyntax || peekAtAlgToken(1) != ")" { try gobbleCommaOrSemicolon() }
    if result.exp.tokens.isEmpty { throw createParsingError("Empty with expression at ") }
    let isBlockBody = try !isCSyntax && peekAtAlgToken(1) == "do"
    let isBraceBody = try isCSyntax && peekAtAlgToken(1) == ")"
    if isBlockBody { try gobbleThis("do") }
    if isBraceBody { try mustGobbleThis(")") }
    result.Do = try isBlockBody ? getStmtSeq() : isBraceBody ? getCStmt() : [getWith(depth + 1)]
    if isBlockBody {
      try gobbleThis("end")
      try gobbleThis("with")
      try gobbleThis(";")
    }
    if result.Do.isEmpty { throw PcalError("Missing body of with statement", result) }
    return result
  }

  func getSingleAssign() throws -> PcalSingleAssign {
    let col = lookahead.columns[0] + 1
    let line = lookahead.lines[0] + 1
    var lhsBase = createPcalBase()
    lhsBase.col = col
    lhsBase.line = line
    let lhs = PcalLhs(lhsBase, var: try getAlgToken(), sub: try getExpr())
    try gobbleThis(":=", "≔")
    let rhs = try getExpr()
    if rhs.tokens.isEmpty { throw createParsingError("Empty right-hand side of assignment at ") }
    var base = createPcalBase()
    base.col = col
    base.line = line
    return PcalSingleAssign(base, lhs: lhs, rhs: rhs)
  }

  func getAssign() throws -> PcalAssign {
    var base = createPcalBase()
    base.col = lookahead.columns[0] + 1
    base.line = lookahead.lines[0] + 1
    let result = PcalAssign(base, ass: [try getSingleAssign()])
    while try peekAtAlgToken(1) == "||" || peekAtAlgToken(1) == "‖" {
      _ = try getAlgToken()
      // HACK: ParseAlgorithm.GetAssign replaces a later assignment's error with its own.
      do {
        result.ass.append(try getSingleAssign())
      } catch is PcalError {
        throw createParsingError("Bad assignment statement at ")
      }
    }
    try gobbleThis(";")
    return result
  }

  func getCallArgs() throws -> [PcalExpr] {
    var args: [PcalExpr] = []
    if try peekPastAlgToken(0).utf16.first != 41 {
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
    var base = createPcalBase()
    base.col = lastToken.column
    base.line = lastToken.line
    let result = PcalCall(base, returnTo: "", to: try getAlgToken(), args: [])
    try gobbleThis("(")
    result.args = try getCallArgs()
    if !proceduresCalled.contains(result.to) {
      proceduresCalled.append(result.to)
      lastProcedure?.proceduresCalled = proceduresCalled
    }
    return result
  }

  func getCallOrCallReturnOrCallGoto() throws -> PcalStmt {
    let call = try getCall()
    if try peekAtAlgToken(1) == "return" {
      try mustGobbleThis("return")
      try gobbleThis(";")
      var base = createPcalBase()
      base.col = call.base.col
      base.line = call.base.line
      return PcalCallReturn(base, from: currentProcedure, to: call.to, args: call.args)
    }
    if try peekAtAlgToken(1) != "goto" { return call }
    try mustGobbleThis("goto")
    var base = createPcalBase()
    base.col = call.base.col
    base.line = call.base.line
    let result = PcalCallGoto(base, after: try getAlgToken(), to: call.to, args: call.args)
    isGotoUsed = true
    if result.to == "Done" || result.to == "\"Done\"" { isGotoDoneUsed = true }
    try gobbleThis(";")
    return result
  }

  func getMacroCall() throws -> PcalMacroCall {
    var base = createPcalBase()
    let name = try getAlgToken()
    base.col = lastToken.column
    base.line = lastToken.line
    let result = PcalMacroCall(base, name: name, args: [])
    try mustGobbleThis("(")
    result.args = try getCallArgs()
    return result
  }

  func addLabels(
    _ stmts: [PcalStmt], _ isFirstLabeled: Bool, _ isInWith: Bool,
    _ inAssigned: [String], _ outAssigned: inout [String]
  ) throws -> Bool {
    copyInto(inAssigned, &outAssigned)
    var isNextLabeled = isFirstLabeled
    var hasStepLabel = false
    func startStep(_ statement: PcalStmt) {
      ensureLabel(statement)
      hasStepLabel = true
      outAssigned.removeAll()
    }
    for innerStatement in stmts {
      if innerStatement.base.lbl != "" {
        hasStepLabel = true
        outAssigned.removeAll()
        if isInWith { throw PcalError("Label in `with' statement", innerStatement) }
      }
      if isNextLabeled {
        if isInWith {
          throw PcalError(
            "Statement follows `call' or `return' inside a `with' statement.", innerStatement)
        }
        startStep(innerStatement)
        isNextLabeled = false
      }
      switch innerStatement {
      case let node as PcalLabelIf:
        isNextLabeled = try addLabelsIf(node, isInWith, &outAssigned)
        continue
      case let node as PcalLabelEither:
        isNextLabeled = try addLabelsEither(node, isInWith, isNextLabeled, &outAssigned)
        continue
      case let node as PcalWhile:
        if isInWith { throw PcalError("`while' inside a `with' statement", innerStatement) }
        startStep(innerStatement)
        var whileAssigned: [String] = []
        _ = try addLabels(node.unlabDo, false, false, outAssigned, &whileAssigned)
        isNextLabeled = false
        continue
      case let node as PcalWith:
        var withAssigned: [String] = []
        isNextLabeled = try addLabels(
          node.Do, false, true, isInWith ? inAssigned : [], &withAssigned)
        copyInto(withAssigned, &outAssigned)
        if !isInWith && !isDisjoint(inAssigned, outAssigned) { startStep(innerStatement) }
        continue
      default:
        break
      }
      let isCall = innerStatement.kind == "Call" || innerStatement.kind == "CallGoto"
      let isReturn = innerStatement.kind == "Return" || innerStatement.kind == "CallReturn"
      let assigned: [String]
      if let node = innerStatement as? PcalAssign {
        assigned = getUnion([], node.ass.map { $0.lhs.var })
      } else if isCall || isReturn {
        let to = (innerStatement as? PcalCall)?.to ?? (innerStatement as? PcalCallGoto)?.to
        assigned =
          ["stack"]
          + (isReturn || to == currentProcedure
            ? procedures.flatMap { ($0.params + $0.decls).map { $0.var } }
            : [])
      } else {
        assigned = []
      }
      isNextLabeled = isCall || isReturn || innerStatement.kind == "Goto"
      if isDisjoint(outAssigned, assigned) {
        copyInto(getUnion(outAssigned, assigned), &outAssigned)
        continue
      }
      if isInWith {
        throw PcalError(
          innerStatement.kind == "Assign"
            ? "Second assignment to same variable inside a `with' statement"
            : "Call or return makes second assignment to a variable inside a `with' statement",
          innerStatement)
      }
      startStep(innerStatement)
      copyInto(assigned, &outAssigned)
    }
    return hasStepLabel || isNextLabeled
  }

  func addLabelsIf(_ node: PcalLabelIf, _ isInWith: Bool, _ outAssigned: inout [String]) throws
    -> Bool
  {
    var thenAssigned: [String] = []
    var elseAssigned: [String] = []
    let isThenLabeled = try addLabels(node.unlabThen, false, isInWith, outAssigned, &thenAssigned)
    let isNextLabeled =
      try addLabels(node.unlabElse, false, isInWith, outAssigned, &elseAssigned)
      || isThenLabeled
    copyInto(getUnion(thenAssigned, elseAssigned), &outAssigned)
    return isNextLabeled
  }

  func addLabelsEither(
    _ node: PcalLabelEither, _ isInWith: Bool, _ isNextLabeled: Bool, _ outAssigned: inout [String]
  ) throws -> Bool {
    var isNextLabeled = isNextLabeled
    var eitherAssigned: [String] = []
    for clause in node.clauses {
      var orAssigned: [String] = []
      isNextLabeled =
        try addLabels(clause.unlabOr, false, isInWith, outAssigned, &orAssigned)
        || isNextLabeled
      copyInto(getUnion(orAssigned, eitherAssigned), &eitherAssigned)
    }
    copyInto(eitherAssigned, &outAssigned)
    return isNextLabeled
  }

  func fixStmtSeq(_ stmts: [PcalStmt]) throws {
    func split(_ sequence: [PcalStmt]) throws -> (unlabeled: [PcalStmt], labeled: [PcalLabeledStmt])
    {
      let index = sequence.firstIndex { $0.base.lbl != "" }
      let unlabeled = index.map { Array(sequence.prefix($0)) } ?? sequence
      try fixStmtSeq(unlabeled)
      return (unlabeled, try makeLabeledStmts(index.map { Array(sequence.suffix(from: $0)) } ?? []))
    }
    for statement in stmts {
      switch statement {
      case let node as PcalLabelIf:
        let thenParts = try split(node.unlabThen)
        node.unlabThen = thenParts.unlabeled
        node.labThen = thenParts.labeled
        let elseParts = try split(node.unlabElse)
        node.unlabElse = elseParts.unlabeled
        node.labElse = elseParts.labeled
      case let node as PcalLabelEither:
        for clause in node.clauses {
          let parts = try split(clause.unlabOr)
          clause.unlabOr = parts.unlabeled
          clause.labOr = parts.labeled
        }
      case let node as PcalWhile:
        let parts = try split(node.unlabDo)
        node.unlabDo = parts.unlabeled
        node.labDo = parts.labeled
      default:
        break
      }
    }
  }

  func makeLabeledStmts(_ stmts: [PcalStmt]) throws -> [PcalLabeledStmt] {
    var result: [PcalLabeledStmt] = []
    for statement in stmts {
      if statement.base.lbl == "", let last = result.last {
        last.stmts.append(statement)
        continue
      }
      if statement.base.lbl == "" {
        throw PcalBugError("Failure of assertion: Missing Label in MakeLabeledStmtSeq")
      }
      var base = createPcalBase()
      base.col = statement.base.col
      base.line = statement.base.line
      base.macroCol = statement.base.macroCol
      base.macroLine = statement.base.macroLine
      result.append(PcalLabeledStmt(base, label: statement.base.lbl, stmts: [statement]))
    }
    for labeled in result { try fixStmtSeq(labeled.stmts) }
    return result
  }

  func classifyStmt(_ stmts: inout [PcalStmt], _ index: Int) throws -> Int {
    let node = stmts[index]
    switch node {
    case let node as PcalLabelIf:
      return try classifyIf(node, &stmts, index)
    case let node as PcalLabelEither:
      return try classifyEither(node, &stmts, index)
    case let node as PcalWith:
      let withClass = try classifyStmtSeq(&node.Do)
      if withClass == 2 {
        throw PcalError(
          "with statement at \(getPcalLocation(node.base)) contains a labeled statement")
      }
      return withClass
    case let node as PcalWhile:
      return try classifyWhile(node, index)
    case is PcalCall:
      return index + 1 < stmts.count && stmts[index + 1].kind == "Return" ? 0 : 1
    case is PcalReturn, is PcalCallReturn:
      if currentProcedure == nil {
        throw PcalError("return statement not in a procedure at \(getPcalLocation(node.base))")
      }
      return 1
    case is PcalGoto, is PcalCallGoto:
      return 1
    case is PcalAssign, is PcalWhen, is PcalPrintS, is PcalAssert, is PcalSkip, is PcalMacroCall:
      return 0
    default:
      throw PcalBugError(
        "ParseAlgorithm.ClassifyStmtSeq encountered the unexpected statement type \(node.kind)")
    }
  }

  func classifyIf(_ node: PcalLabelIf, _ stmts: inout [PcalStmt], _ index: Int) throws -> Int {
    let thenClass = try classifyStmtSeq(&node.unlabThen)
    for statement in node.labThen { _ = try classifyStmtSeq(&statement.stmts) }
    let elseClass = try classifyStmtSeq(&node.unlabElse)
    for statement in node.labElse { _ = try classifyStmtSeq(&statement.stmts) }
    let isLabeled = !node.labThen.isEmpty || !node.labElse.isEmpty
    if isLabeled || thenClass == 2 || elseClass == 2 { return 2 }
    stmts[index] = PcalIf(
      createPcalBase(), test: node.test, Then: node.unlabThen, Else: node.unlabElse)
    return thenClass + elseClass > 0 ? 1 : 0
  }

  func classifyEither(_ node: PcalLabelEither, _ stmts: inout [PcalStmt], _ index: Int) throws
    -> Int
  {
    let eitherClass = try node.clauses.reduce(0) { result, clause in
      let unlabeledClass = try max(result, classifyStmtSeq(&clause.unlabOr))
      for statement in clause.labOr { _ = try classifyStmtSeq(&statement.stmts) }
      return !clause.labOr.isEmpty ? 2 : unlabeledClass
    }
    if eitherClass == 2 { return 2 }
    stmts[index] = PcalEither(createPcalBase(), ors: node.clauses.map { $0.unlabOr })
    return eitherClass
  }

  func classifyWhile(_ node: PcalWhile, _ index: Int) throws -> Int {
    if index != 0 {
      throw PcalBugError(
        "ParseAlgorithm.ClassifyStmtSeq encountered `while' not at beginning of StmtSeq.")
    }
    _ = try classifyStmtSeq(&node.unlabDo)
    for statement in node.labDo { _ = try classifyStmtSeq(&statement.stmts) }
    return 0
  }

  func classifyStmtSeq(_ stmts: inout [PcalStmt]) throws -> Int {
    for index in stmts.indices {
      let stmtClass = try classifyStmt(&stmts, index)
      if stmtClass == 0 { continue }
      if index == stmts.count - 1 { return stmtClass }
      throw PcalBugError(
        "Translator discovered later than it should have  that\n  Statement at \(getPcalLocation(stmts[index + 1].base)) must have a label"
      )
    }
    return 0
  }

  func makeLabeledStmtSeq(_ stmts: [PcalStmt]) throws -> [PcalLabeledStmt] {
    var assigned: [String] = []
    _ = try addLabels(stmts, true, false, [], &assigned)
    let result = try makeLabeledStmts(stmts)
    for statement in result { _ = try classifyStmtSeq(&statement.stmts) }
    return result
  }

  func substituteInStmt(
    _ innerStatement: PcalStmt, _ args: [PcalExpr], _ names: [String], _ macroLine: Int,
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
        PcalLabeledStmt(
          createPcalBase(), label: inner.label,
          stmts: try inner.stmts.map { try substituteInStmt($0, args, names, -1, 0) })
      }
    }
    var base = createPcalBase()
    base.col = innerStatement.base.col
    base.line = innerStatement.base.line
    base.macroCol = macroLine > 0 ? macroCol : innerStatement.base.macroCol
    base.macroLine = macroLine > 0 ? macroLine : innerStatement.base.macroLine
    switch innerStatement {
    case let node as PcalAssign:
      let ass = try node.ass.map {
        try substituteInSingleAssign($0, args, names, macroLine, macroCol)
      }
      return PcalAssign(base, ass: ass)
    case let node as PcalIf:
      return try PcalIf(
        base, test: substitute(node.test), Then: substituteAll(node.Then),
        Else: substituteAll(node.Else))
    case let node as PcalEither:
      return try PcalEither(base, ors: node.ors.map(substituteAll))
    case let node as PcalWith:
      return try PcalWith(
        base, var: node.var, isEq: node.isEq, exp: substitute(node.exp), Do: substituteAll(node.Do))
    case let node as PcalWhen:
      return try PcalWhen(base, exp: substitute(node.exp))
    case let node as PcalAssert:
      return try PcalAssert(base, exp: substitute(node.exp))
    case let node as PcalPrintS:
      return try PcalPrintS(base, exp: substitute(node.exp))
    case is PcalSkip:
      base.macroCol = macroLine > 0 ? macroCol : 0
      base.macroLine = macroLine > 0 ? macroLine : -1
      return PcalSkip(base)
    case let node as PcalWhile:
      return try PcalWhile(
        base, test: substitute(node.test), unlabDo: substituteAll(node.unlabDo),
        labDo: substituteLabeled(node.labDo))
    case let node as PcalLabelIf:
      return try PcalLabelIf(
        base, test: substitute(node.test), unlabThen: substituteAll(node.unlabThen),
        labThen: substituteLabeled(node.labThen), unlabElse: substituteAll(node.unlabElse),
        labElse: substituteLabeled(node.labElse))
    case let node as PcalLabelEither:
      let clauses = try node.clauses.map { clause in
        let base = createPcalBase()
        let labOr = try substituteLabeled(clause.labOr)
        return PcalClause(base, unlabOr: try substituteAll(clause.unlabOr), labOr: labOr)
      }
      return PcalLabelEither(base, clauses: clauses)
    case let node as PcalCall:
      let to = node.to
      let returnTo = node.returnTo
      return PcalCall(
        base, returnTo: returnTo, to: to, args: try substitutePcalExprs(node.args, args, names))
    case let node as PcalReturn:
      return PcalReturn(base, from: node.from)
    case let node as PcalCallReturn:
      let to = node.to
      let from = node.from
      return PcalCallReturn(
        base, from: from, to: to, args: try substitutePcalExprs(node.args, args, names))
    case let node as PcalCallGoto:
      let to = node.to
      let after = node.after
      return PcalCallGoto(
        base, after: after, to: to, args: try substitutePcalExprs(node.args, args, names))
    case let node as PcalGoto:
      return PcalGoto(base, to: node.to)
    default:
      throw PcalBugError(
        "Found unexpected statement type in macro at\(getPcalLocation(innerStatement.base))")
    }
  }

  func substituteInSingleAssign(
    _ assign: PcalSingleAssign, _ args: [PcalExpr], _ names: [String], _ macroLine: Int,
    _ macroCol: Int
  ) throws -> PcalSingleAssign {
    let rhs = try getSubstitutedPcalExpr(assign.rhs, args, names)
    let lhs = PcalLhs(
      createPcalBase(), var: assign.lhs.var,
      sub: try assign.lhs.sub.tokens.isEmpty
        ? assign.lhs.sub : getSubstitutedPcalExpr(assign.lhs.sub, args, names))
    var base = createPcalBase()
    base.col = assign.base.col
    base.line = assign.base.line
    base.macroCol = macroLine > 0 ? macroCol : assign.base.macroCol
    base.macroLine = macroLine > 0 ? macroLine : assign.base.macroLine
    let result = PcalSingleAssign(base, lhs: lhs, rhs: rhs)
    guard let index = names.firstIndex(of: lhs.var) else { return result }
    let argument = args[index]
    let varToken = try getPcalTokenAt(argument, PcalCoord(line: 0, item: 0))
    if varToken.type != PcalTokenType.ident {
      throw PcalError(
        "Macro expansion substitutes `\(varToken.string)' for assignment variable\n    at \(getPcalLocation(result.base))"
      )
    }
    lhs.var = varToken.string
    if try stepPcalCoord(argument, PcalCoord(line: 0, item: 0), 1) == nil { return result }
    let copy = clonePcalExpr(argument)
    copy.tokens[0].removeFirst()
    normalizePcalExpr(copy)
    if lhs.sub.tokens.isEmpty { lhs.sub = copy } else { try prependPcalExpr(lhs.sub, copy, 0) }
    return result
  }

  func expandMacrosInStmtSeq(_ stmts: inout [PcalStmt], _ macros: [PcalMacro]) throws {
    let expanded = try stmts.flatMap { node -> [PcalStmt] in
      switch node {
      case let node as PcalLabelIf:
        try expandMacrosInStmtSeq(&node.unlabThen, macros)
        try expandMacrosInStmtSeq(&node.unlabElse, macros)
        return [node]
      case let node as PcalLabelEither:
        for clause in node.clauses { try expandMacrosInStmtSeq(&clause.unlabOr, macros) }
        return [node]
      case let node as PcalWith:
        try expandMacrosInStmtSeq(&node.Do, macros)
        return [node]
      case let node as PcalWhile:
        try expandMacrosInStmtSeq(&node.unlabDo, macros)
        return [node]
      case let node as PcalMacroCall:
        return try expandMacroCall(node, macros)
      default:
        return [node]
      }
    }
    stmts = expanded
  }

  func expandMacroCall(_ call: PcalMacroCall, _ macros: [PcalMacro]) throws -> [PcalStmt] {
    guard let definition = macros.last(where: { $0.name == call.name }) else {
      throw PcalError("Macro \(call.name) undefined,\n    at \(getPcalLocation(call.base))")
    }
    if definition.params.count != call.args.count {
      throw PcalError(
        "Macro \(call.name) called with wrong number of arguments at \n    \(getPcalLocation(call.base))"
      )
    }
    let result = try definition.body.map {
      try substituteInStmt($0, call.args, definition.params, call.base.line, call.base.col)
    }
    result.first?.base.lbl = call.base.lbl
    return result
  }
}
