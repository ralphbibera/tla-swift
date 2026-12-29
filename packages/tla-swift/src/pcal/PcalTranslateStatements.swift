/// tla-ts src/pcal/translate.ts

private func createStringToken(_ string: String) -> PcalToken {
  createPcalToken(string, 0, PcalTokenType.string)
}

private func createAddedToken(_ string: String) -> PcalToken {
  createPcalToken(string, 0, PcalTokenType.added)
}

private func createBuiltInToken(_ string: String) -> PcalToken {
  createPcalToken(string, 0, PcalTokenType.builtin)
}

internal func createIdentToken(_ string: String) -> PcalToken {
  createPcalToken(string, 0, PcalTokenType.ident)
}

private func tokensToExpr(_ tokens: [PcalToken], _ spaces: Int) -> PcalExpr {
  var line: [PcalToken] = []
  for token in tokens {
    let previous = line.last
    let column = previous.map { $0.column + getPcalTokenWidth($0) + spaces } ?? 0
    line.append(createPcalToken(token.string, column, token.type))
  }
  return createNormalizedPcalExpr([line])
}

private func prettifyStackTopExpr(_ expression: PcalExpr) {
  for (lineIndex, line) in expression.tokens.enumerated() {
    var column = lineIndex == 0 || lineIndex == expression.tokens.count - 1 ? 1 : 6
    for token in line {
      token.column = column
      column += getPcalTokenWidth(token)
      if token.type != PcalTokenType.builtin { continue }
      switch token.string {
      case "|->", "↦":
        token.column = max(16, token.column + 1)
        column = token.column + 5
      case "[", "<<":
        column += 1
      case "]", ">>":
        token.column += 1
        column += 1
      case "\\o":
        token.column += 1
        column += 2
      default:
        break
      }
    }
  }
}

private func createSingleAssign(
  _ variable: String, _ sub: PcalExpr, _ rhs: PcalExpr, _ line: Int = 0, _ col: Int = 0
) -> PcalSingleAssign {
  var base = createPcalBase()
  base.line = line
  base.col = col
  let lhs = PcalLhs(createPcalBase(), var: variable, sub: sub)
  return PcalSingleAssign(base, lhs: lhs, rhs: rhs)
}

private func createAssign(
  _ assigns: [PcalSingleAssign], _ line: Int = 0, _ col: Int = 0
) -> PcalAssign {
  var base = createPcalBase()
  base.line = line
  base.col = col
  return PcalAssign(base, ass: assigns)
}

private func makeAssign(
  _ variable: String, _ expression: PcalExpr, _ line: Int = 0, _ col: Int = 0
) -> PcalAssign {
  createAssign(
    [createSingleAssign(variable, createNormalizedPcalExpr([]), expression, line, col)], line, col)
}

private func isTrue(_ expression: PcalExpr) throws -> Bool {
  if expression.tokens.count > 1 { return false }
  let line = try getElement(expression.tokens, 0)
  if line.count == 1 { return line[0].string == "TRUE" }
  if line.count == 3 {
    return line[0].string == "(" && line[1].string == "TRUE" && line[2].string == ")"
  }
  return false
}

private func createPCCheck(_ label: String) -> PcalWhen {
  PcalWhen(
    createPcalBase(),
    exp: tokensToExpr(
      [createAddedToken("pc"), createBuiltInToken("="), createStringToken(label)], 1))
}

// HACK: ProcedureEntry leaves iPC null for an empty procedure, which prints as "null".
private func createPCUpdate(_ next: String?) -> PcalAssign {
  makeAssign("pc", createNormalizedPcalExpr([[createStringToken(next ?? "null")]]))
}

private func getStackHeadTokens(_ field: String) -> [PcalToken] {
  [
    createIdentToken("Head"),
    createBuiltInToken("("),
    createAddedToken("stack"),
    createBuiltInToken(")"),
    createBuiltInToken("."),
    createIdentToken(field),
  ]
}

private func getStackTailTokens() -> [PcalToken] {
  [
    createIdentToken("Tail"),
    createBuiltInToken("("),
    createAddedToken("stack"),
    createBuiltInToken(")"),
  ]
}

private func createStackHeadExpr(_ field: String) -> PcalExpr {
  createNormalizedPcalExpr([getStackHeadTokens(field)])
}

private func createStackPushExpr(
  _ procedure: String, _ pcTokens: [PcalToken], _ variables: [PcalPVarDecl],
  _ tailTokens: [PcalToken]
) -> PcalExpr {
  var tokens = [
    [
      createBuiltInToken("<<"),
      createBuiltInToken("["),
      createIdentToken("procedure"),
      createBuiltInToken("|->"),
      createStringToken(procedure),
      createBuiltInToken(","),
    ],
    [createIdentToken("pc"), createBuiltInToken("|->")] + pcTokens,
  ]
  for variable in variables {
    tokens[tokens.count - 1].append(createBuiltInToken(","))
    tokens.append([
      createIdentToken(variable.var),
      createBuiltInToken("|->"),
      createIdentToken(variable.var),
    ])
  }
  tokens[tokens.count - 1].append(contentsOf: [createBuiltInToken("]"), createBuiltInToken(">>")])
  tokens.append(tailTokens)
  let expression = createPcalExpr(tokens)
  prettifyStackTopExpr(expression)
  normalizePcalExpr(expression)
  return expression
}

private protocol PcalTranslateCall: PcalStmt {
  var to: String { get }
  var args: [PcalExpr] { get }
}

extension PcalCall: PcalTranslateCall {}
extension PcalCallReturn: PcalTranslateCall {}

private func createCallStmts(
  _ assign: PcalAssign, _ entry: PcalProcedureEntry, _ call: any PcalTranslateCall
) throws -> [PcalStmt] {
  if entry.params.count != call.args.count {
    throw PcalError("Procedure \(call.to) called with wrong number of arguments", call)
  }
  for (index, param) in entry.params.enumerated() {
    assign.ass.append(
      createSingleAssign(
        param.var, createNormalizedPcalExpr([]), call.args[index], call.base.line, call.base.col))
  }
  return [assign]
    + entry.decls.map {
      makeAssign($0.var, $0.val, call.base.line, call.base.col)
    } + [createPCUpdate(entry.initialPC)]
}

private struct PcalExplodedStmts {
  var stmts: [PcalStmt]
  var labeledStmts: [PcalLabeledStmt]
  var needsGoto: Bool
}

private final class PcalExploder {
  let table: PcalSymbolTable
  let shouldOmitPC: Bool
  var currentProcedure: String?

  init(_ table: PcalSymbolTable, _ shouldOmitPC: Bool) {
    self.table = table
    self.shouldOmitPC = shouldOmitPC
  }

  func explodeCall(_ call: PcalCall, _ next: String) throws -> [PcalStmt] {
    let procedureIndex = findProcedureIndex(table, call.to)
    if procedureIndex == table.procedures.count {
      throw PcalError("Call of non-existent procedure \(call.to)", call)
    }
    let entry = table.procedures[procedureIndex]
    let stackPush = createStackPushExpr(
      call.to, [createStringToken(next)], entry.decls + entry.params,
      [createBuiltInToken("\\o"), createAddedToken("stack")])
    return try createCallStmts(
      makeAssign("stack", stackPush, call.base.line, call.base.col), entry, call)
  }

  func explodeReturn(_ innerStatement: PcalReturn) throws -> [PcalStmt] {
    if innerStatement.from == nil { innerStatement.from = currentProcedure }
    guard let from = innerStatement.from else {
      throw PcalError("`return' statement not in procedure", innerStatement)
    }
    let procedureIndex = findProcedureIndex(table, from)
    if procedureIndex >= table.procedures.count {
      throw PcalError("Error in procedure (perhaps name used elsewhere)", innerStatement)
    }
    let entry = table.procedures[procedureIndex]
    func restore(_ variable: String, _ rhs: PcalExpr) -> PcalAssign {
      createAssign(
        [
          createSingleAssign(
            variable, createPcalExpr(), rhs, innerStatement.base.line, innerStatement.base.col)
        ], innerStatement.base.line, innerStatement.base.col)
    }
    var stmts: [PcalStmt] = [restore("pc", createStackHeadExpr("pc"))]
    stmts.append(contentsOf: entry.decls.map { restore($0.var, createStackHeadExpr($0.var)) })
    stmts.append(contentsOf: entry.params.map { restore($0.var, createStackHeadExpr($0.var)) })
    stmts.append(restore("stack", createNormalizedPcalExpr([getStackTailTokens()])))
    return stmts
  }

  func explodeCallReturn(_ innerStatement: PcalCallReturn) throws -> [PcalStmt] {
    guard let from = innerStatement.from else {
      throw PcalError(
        "`return' statement following `call' at \(getPcalLocation(innerStatement.base)) not in a procedure"
      )
    }
    let fromEntry = try getElement(table.procedures, findProcedureIndex(table, from))
    let toIndex = findProcedureIndex(table, innerStatement.to)
    if toIndex == table.procedures.count {
      throw PcalError("Call of non-existent procedure \(innerStatement.to)", innerStatement)
    }
    let toEntry = table.procedures[toIndex]
    let assign = createAssign([], innerStatement.base.line, innerStatement.base.col)
    if !from.utf16.elementsEqual(innerStatement.to.utf16) {
      for declaration in fromEntry.decls {
        assign.ass.append(
          createSingleAssign(
            declaration.var, createPcalExpr(), createStackHeadExpr(declaration.var),
            innerStatement.base.line, innerStatement.base.col))
      }
      let stackPush = createStackPushExpr(
        innerStatement.to, getStackHeadTokens("pc"), toEntry.decls + toEntry.params,
        [createBuiltInToken("\\o")] + getStackTailTokens())
      assign.ass.append(
        createSingleAssign(
          "stack", createNormalizedPcalExpr([]), stackPush,
          innerStatement.base.line, innerStatement.base.col))
    }
    return try createCallStmts(assign, toEntry, innerStatement)
  }

  func copyAndExplodeLastStmt(_ stmts: inout [PcalStmt], _ next: String) throws -> PcalExplodedStmts
  {
    guard let last = stmts.last else {
      return PcalExplodedStmts(stmts: [], labeledStmts: [], needsGoto: !shouldOmitPC)
    }
    var result = PcalExplodedStmts(stmts: [], labeledStmts: [], needsGoto: false)
    switch last {
    case let last as PcalLabelIf:
      let exploded = try explodeLabelIf(last, next)
      stmts.removeLast()
      stmts.append(exploded.stmt)
      result.labeledStmts = exploded.labeledStmts
    case let last as PcalLabelEither:
      let exploded = try explodeLabelEither(last, next)
      stmts.removeLast()
      stmts.append(exploded.stmt)
      result.labeledStmts = exploded.labeledStmts
    case let last as PcalGoto:
      stmts.removeLast()
      stmts.append(createPCUpdate(last.to))
    case let last as PcalCall:
      stmts.removeLast()
      stmts.append(contentsOf: try explodeCall(last, next))
    case let last as PcalReturn:
      stmts.removeLast()
      stmts.append(contentsOf: try explodeReturn(last))
    case let last as PcalCallReturn:
      stmts.removeLast()
      stmts.append(contentsOf: try explodeCallReturn(last))
    case let last as PcalCallGoto:
      stmts.removeLast()
      var base = createPcalBase()
      base.line = last.base.line
      base.col = last.base.col
      let call = PcalCall(base, returnTo: "", to: last.to, args: last.args)
      stmts.append(contentsOf: try explodeCall(call, last.after))
    case let last as PcalIf:
      try copyAndExplodeIf(last, next, &result)
    case let last as PcalEither:
      try copyAndExplodeEither(last, next, &result)
    case let last as PcalWith:
      try copyAndExplodeWith(last, next, &result)
    default:
      result.needsGoto = true
    }
    if shouldOmitPC { result.needsGoto = false }
    result.stmts = stmts
    return result
  }

  func copyAndExplodeIf(_ last: PcalIf, _ next: String, _ result: inout PcalExplodedStmts) throws {
    let explodedThen = try copyAndExplodeLastStmt(&last.Then, next)
    let explodedElse = try copyAndExplodeLastStmt(&last.Else, next)
    result.labeledStmts.append(contentsOf: explodedThen.labeledStmts + explodedElse.labeledStmts)
    last.Then = explodedThen.stmts
    last.Else = explodedElse.stmts
    if !shouldOmitPC {
      result.needsGoto = explodedThen.needsGoto && explodedElse.needsGoto
      if !result.needsGoto {
        if explodedThen.needsGoto { last.Then.append(createPCUpdate(next)) }
        if explodedElse.needsGoto { last.Else.append(createPCUpdate(next)) }
      }
    }
  }

  func copyAndExplodeEither(
    _ last: PcalEither, _ next: String, _ result: inout PcalExplodedStmts
  ) throws {
    var explodedOrs: [PcalExplodedStmts] = []
    for index in last.ors.indices {
      let exploded = try copyAndExplodeLastStmt(&last.ors[index], next)
      last.ors[index] = exploded.stmts
      result.labeledStmts.append(contentsOf: exploded.labeledStmts)
      explodedOrs.append(exploded)
    }
    result.needsGoto = explodedOrs.allSatisfy { $0.needsGoto }
    if !shouldOmitPC && !result.needsGoto {
      for index in explodedOrs.indices {
        let exploded = explodedOrs[index]
        if exploded.needsGoto { last.ors[index].append(createPCUpdate(next)) }
      }
    }
  }

  func copyAndExplodeWith(_ last: PcalWith, _ next: String, _ result: inout PcalExplodedStmts)
    throws
  {
    let exploded = try copyAndExplodeLastStmt(&last.Do, next)
    last.Do = exploded.stmts
    result.labeledStmts.append(contentsOf: exploded.labeledStmts)
    result.needsGoto = exploded.needsGoto
  }

  func copyAndExplodeLastStmtWithGoto(
    _ stmts: inout [PcalStmt], _ next: String
  ) throws -> PcalExplodedStmts {
    let wasEmpty = stmts.isEmpty
    var exploded = try copyAndExplodeLastStmt(&stmts, next)
    if exploded.needsGoto {
      exploded.stmts.append(createPCUpdate(next))
      if !wasEmpty { stmts = exploded.stmts }
    }
    return exploded
  }

  func explodeLabeledStmt(_ labeledStmt: PcalLabeledStmt, _ next: String) throws
    -> [PcalLabeledStmt]
  {
    if let first = labeledStmt.stmts.first as? PcalWhile {
      return try explodeWhile(labeledStmt, first, next)
    }
    var stmts = labeledStmt.stmts
    var exploded = try copyAndExplodeLastStmtWithGoto(&stmts, next)
    var result: [PcalLabeledStmt] = []
    if !shouldOmitPC {
      exploded.stmts.insert(createPCCheck(labeledStmt.label), at: 0)
      var base = createPcalBase()
      base.col = labeledStmt.base.col
      base.line = labeledStmt.base.line
      result.append(PcalLabeledStmt(base, label: labeledStmt.label, stmts: exploded.stmts))
    }
    result.append(contentsOf: exploded.labeledStmts)
    return result
  }

  func explodeLabeledStmtSeq(_ seq: [PcalLabeledStmt], _ next: String) throws -> [PcalLabeledStmt] {
    try seq.enumerated().flatMap { index, labeledStmt in
      try explodeLabeledStmt(labeledStmt, index < seq.count - 1 ? seq[index + 1].label : next)
    }
  }

  func explodeWhile(
    _ labeledStmt: PcalLabeledStmt, _ loop: PcalWhile, _ next: String
  ) throws -> [PcalLabeledStmt] {
    let unlabDoNext = loop.labDo.first?.label ?? labeledStmt.label
    var unlabDo = loop.unlabDo
    let explodedBody = try copyAndExplodeLastStmtWithGoto(&unlabDo, unlabDoNext)
    var rest = Array(labeledStmt.stmts.dropFirst())
    let explodedRest = try copyAndExplodeLastStmtWithGoto(&rest, next)
    let isForever = try isTrue(loop.test)
    let loopStmts: [PcalStmt] =
      isForever
      ? explodedBody.stmts
      : [
        PcalIf(
          createPcalBase(), test: loop.test, Then: explodedBody.stmts, Else: explodedRest.stmts)
      ]
    var base = createPcalBase()
    base.col = labeledStmt.base.col
    base.line = labeledStmt.base.line
    let newLabeledStmt = PcalLabeledStmt(
      base, label: labeledStmt.label,
      stmts: (shouldOmitPC ? [] : [createPCCheck(labeledStmt.label)]) + loopStmts)
    let labDo = try explodeLabeledStmtSeq(loop.labDo, labeledStmt.label)
    return [newLabeledStmt] + labDo + explodedBody.labeledStmts
      + (isForever ? [] : explodedRest.labeledStmts)
  }

  func explodeLabelIf(
    _ statement: PcalLabelIf, _ next: String
  ) throws -> (stmt: PcalStmt, labeledStmts: [PcalLabeledStmt]) {
    let thenNext = statement.labThen.first?.label ?? next
    let explodedThen = try copyAndExplodeLastStmtWithGoto(&statement.unlabThen, thenNext)
    let elseNext = statement.labElse.first?.label ?? next
    let explodedElse = try copyAndExplodeLastStmtWithGoto(&statement.unlabElse, elseNext)
    var labeledStmts = try explodeLabeledStmtSeq(statement.labThen, next)
    labeledStmts.append(contentsOf: try explodeLabeledStmtSeq(statement.labElse, next))
    labeledStmts.append(contentsOf: explodedThen.labeledStmts + explodedElse.labeledStmts)
    var base = createPcalBase()
    base.col = statement.base.col
    base.line = statement.base.line
    let newIf = PcalIf(
      base, test: statement.test, Then: explodedThen.stmts, Else: explodedElse.stmts)
    return (stmt: newIf, labeledStmts: labeledStmts)
  }

  func explodeLabelEither(
    _ statement: PcalLabelEither, _ next: String
  ) throws -> (stmt: PcalStmt, labeledStmts: [PcalLabeledStmt]) {
    var ors: [[PcalStmt]] = []
    var labeledStmts: [PcalLabeledStmt] = []
    for clause in statement.clauses {
      let orNext = clause.labOr.first?.label ?? next
      let exploded = try copyAndExplodeLastStmtWithGoto(&clause.unlabOr, orNext)
      ors.append(exploded.stmts)
      labeledStmts.append(contentsOf: exploded.labeledStmts)
      labeledStmts.append(contentsOf: try explodeLabeledStmtSeq(clause.labOr, next))
    }
    var base = createPcalBase()
    base.col = statement.base.col
    base.line = statement.base.line
    let newEither = PcalEither(base, ors: ors)
    return (stmt: newEither, labeledStmts: labeledStmts)
  }

  func explodeBody(_ body: [PcalStmt], _ next: String) throws -> [PcalLabeledStmt] {
    try explodeLabeledStmtSeq(body.map(toLabeledStmt), next)
  }

  func explodeProcedure(_ procedure: PcalProcedure) throws -> PcalProcedure {
    currentProcedure = procedure.name
    let body = try explodeBody(procedure.body, useThis(table, PcalSymbolType.label, "Error", ""))
    currentProcedure = nil
    var base = createPcalBase()
    base.col = procedure.base.col
    base.line = procedure.base.line
    return PcalProcedure(
      base, name: procedure.name, minusLabels: [], plusLabels: [], proceduresCalled: [],
      params: procedure.params, decls: procedure.decls, body: body)
  }

  func explodeProcess(_ process: PcalProcess) throws -> PcalProcess {
    var base = createPcalBase()
    base.col = process.base.col
    base.line = process.base.line
    return try PcalProcess(
      base, name: process.name, fairness: 0, minusLabels: [], plusLabels: [], proceduresCalled: [],
      isEq: process.isEq, id: process.id, decls: process.decls,
      body: explodeBody(process.body, "Done"))
  }
}

private func explodePcalAlgorithm(
  _ ast: PcalAlgorithm, _ table: PcalSymbolTable, _ shouldOmitPC: Bool
) throws -> PcalAlgorithm {
  let exploder = PcalExploder(table, shouldOmitPC)
  let uniprocess = ast as? PcalUniprocess
  let multiprocess = ast as? PcalMultiprocess
  let prcds = try (uniprocess?.prcds ?? multiprocess?.prcds ?? []).map(exploder.explodeProcedure)
  if let uniprocess {
    var base = createPcalBase()
    base.col = ast.base.col
    base.line = ast.base.line
    return try PcalUniprocess(
      base, name: uniprocess.name, decls: uniprocess.decls, defs: uniprocess.defs, prcds: prcds,
      body: exploder.explodeBody(uniprocess.body, "Done"))
  }
  guard let multiprocess else { throw PcalBugError("Unexpected AST type \(ast.kind)") }
  var base = createPcalBase()
  base.col = ast.base.col
  base.line = ast.base.line
  return try PcalMultiprocess(
    base, name: multiprocess.name, decls: multiprocess.decls, defs: multiprocess.defs, prcds: prcds,
    procs: multiprocess.procs.map(exploder.explodeProcess))
}

private final class PcalTlaGenChecker {
  let vars: [String]

  init(_ vars: [String]) {
    self.vars = vars
  }

  func setChanged(_ changed: inout [Int], _ variable: String) -> Int {
    guard let index = vars.firstIndex(where: { $0.utf16.elementsEqual(variable.utf16) }) else {
      return 0
    }
    changed[index] += 1
    return changed[index]
  }

  func mergeChanged(_ changed: inout [Int], _ other: [Int]) {
    for index in other.indices { changed[index] = max(changed[index], other[index]) }
  }

  func sortSingleAssigns(_ assigns: [PcalSingleAssign]) throws -> [PcalSingleAssign] {
    try ArraySort.sort(assigns) { left, right in
      let left = left.lhs.var.utf16
      let right = right.lhs.var.utf16
      if left.lexicographicallyPrecedes(right) { return -1 }
      if right.lexicographicallyPrecedes(left) { return 1 }
      return 0
    }
  }

  func checkAssign(_ assign: PcalAssign, _ changed: inout [Int]) throws {
    var thisChanged = changed
    assign.ass = try sortSingleAssigns(assign.ass)
    for units in OrderedSet(assign.ass.map({ Array($0.lhs.var.utf16) })) {
      let variable = String(decoding: units, as: UTF16.self)
      let group = assign.ass.filter { $0.lhs.var.utf16.elementsEqual(units) }
      if !vars.contains(where: { $0.utf16.elementsEqual(units) }) {
        throw PcalError("Assignment to undeclared variable \(variable)", group.first)
      }
      let hasAssignmentWithNoSubscript = group.contains { $0.lhs.sub.tokens.isEmpty }
      if setChanged(&thisChanged, variable) > 1
        || (group.count > 1 && hasAssignmentWithNoSubscript)
      {
        throw PcalError("Multiple assignment to \(variable)", assign)
      }
    }
    mergeChanged(&changed, thisChanged)
  }

  func checkStmt(_ statement: PcalStmt, _ changed: inout [Int]) throws {
    switch statement {
    case let statement as PcalAssign:
      try checkAssign(statement, &changed)
    case let statement as PcalIf:
      try checkIf(statement, &changed)
    case let statement as PcalEither:
      try checkEither(statement, &changed)
    case let statement as PcalWith:
      for innerStmt in statement.Do { try checkStmt(innerStmt, &changed) }
    case is PcalWhen, is PcalPrintS, is PcalAssert, is PcalSkip:
      return
    default:
      throw PcalBugError("Unexpected AST type \(statement.kind)")
    }
  }

  func checkIf(_ statement: PcalIf, _ changed: inout [Int]) throws {
    var thenChanged = changed
    var elseChanged = changed
    for innerStmt in statement.Then { try checkStmt(innerStmt, &thenChanged) }
    for innerStmt in statement.Else { try checkStmt(innerStmt, &elseChanged) }
    mergeChanged(&changed, thenChanged)
    mergeChanged(&changed, elseChanged)
  }

  func checkEither(_ statement: PcalEither, _ changed: inout [Int]) throws {
    var allChanged = changed
    for orStmts in statement.ors {
      var orChanged = changed
      for innerStmt in orStmts { try checkStmt(innerStmt, &orChanged) }
      mergeChanged(&allChanged, orChanged)
    }
    mergeChanged(&changed, allChanged)
  }

  func checkBody(_ body: [PcalStmt]) throws {
    for statement in body {
      var changed = vars.map { _ in 0 }
      for innerStmt in try toLabeledStmt(statement).stmts { try checkStmt(innerStmt, &changed) }
    }
  }
}

private func checkPcalTlaGen(_ explodedAst: PcalAlgorithm, _ shouldOmitPC: Bool) throws {
  let uniprocess = explodedAst as? PcalUniprocess
  let multiprocess = explodedAst as? PcalMultiprocess
  let procedures = uniprocess?.prcds ?? multiprocess?.prcds ?? []
  var vars = shouldOmitPC ? [] : ["pc"]
  vars.append(contentsOf: (uniprocess?.decls ?? multiprocess?.decls ?? []).map { $0.var })
  if !procedures.isEmpty { vars.append("stack") }
  for procedure in procedures {
    vars.append(contentsOf: procedure.params.map { $0.var })
    vars.append(contentsOf: procedure.decls.map { $0.var })
  }
  if let multiprocess {
    for process in multiprocess.procs { vars.append(contentsOf: process.decls.map { $0.var }) }
  }
  if vars.isEmpty { throw PcalError("The algorithm has no variables.") }

  let checker = PcalTlaGenChecker(vars)
  for procedure in procedures { try checker.checkBody(procedure.body) }
  for item in uniprocess.map({ [$0.body] }) ?? multiprocess?.procs.map({ $0.body }) ?? [] {
    try checker.checkBody(item)
  }
}

func translatePcalAlgorithm(_ parsed: PcalParseResult, _ log: (String) throws -> Void) throws {
  let ast = parsed.ast
  let table = try createPcalSymbolTable(ast)
  if disambiguatePcalSymbols(table) { try log("Warning: symbols were renamed.") }
  try fixPcalIds(ast, table, log)
  try checkPcalTlaGen(explodePcalAlgorithm(ast, table, parsed.shouldOmitPC), parsed.shouldOmitPC)
  if parsed.hasDefaultInitialization { try checkForDefaultInitValue(table) }
}
