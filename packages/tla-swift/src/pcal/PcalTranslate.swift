import Foundation

private enum PcalSymbolType {
  static let global = 0
  static let label = 1
  static let procedure = 2
  static let process = 3
  static let processVar = 4
  static let procedureVar = 5
  static let parameter = 6
}

private let pcalSymbolTypeCount = 7

private let pcalSymbolTypeNames = [
  "Global variable", "Label", "Procedure", "Process", "Process variable", "Procedure variable",
  "Parameter",
]

private let pcalVariableSymbols: Set<Int> = [
  PcalSymbolType.global, PcalSymbolType.processVar, PcalSymbolType.procedureVar,
  PcalSymbolType.parameter,
]

private final class PcalSymbol {
  let type: Int
  let id: String
  let context: String
  var useThis: String

  init(type: Int, id: String, context: String, useThis: String) {
    self.type = type
    self.id = id
    self.context = context
    self.useThis = useThis
  }
}

private final class PcalProcedureEntry {
  var name: String
  let params: [PcalPVarDecl]
  let decls: [PcalPVarDecl]
  var initialPC: String?

  init(name: String, params: [PcalPVarDecl], decls: [PcalPVarDecl], initialPC: String?) {
    self.name = name
    self.params = params
    self.decls = decls
    self.initialPC = initialPC
  }
}

private final class PcalSymbolTable {
  var symbols: [PcalSymbol] = []
  var procedures: [PcalProcedureEntry] = []
  var processNames: [String] = []
  var errorReport = ""
}

private func findSymbol(
  _ table: PcalSymbolTable, _ type: Int, _ id: String?, _ context: String
) -> PcalSymbol? {
  table.symbols.first { $0.id == id && $0.context == context && $0.type == type }
}

private func findSymbolInContext(
  _ table: PcalSymbolTable, _ id: String, _ context: String
) -> PcalSymbol? {
  table.symbols.first { $0.id == id && $0.context == context }
}

private func findProcedureIndex(_ table: PcalSymbolTable, _ name: String) -> Int {
  table.procedures.firstIndex { $0.name == name } ?? table.procedures.count
}

private func insertSymbol(
  _ table: PcalSymbolTable, _ type: Int, _ id: String, _ context: String
) -> Bool {
  let isVariable =
    type == PcalSymbolType.procedureVar || type == PcalSymbolType.processVar
    || type == PcalSymbolType.parameter
  let isDefined =
    isVariable
    ? findSymbol(table, PcalSymbolType.global, id, "") != nil
      || findSymbolInContext(table, id, context) != nil
    : findSymbol(table, type, id, context) != nil
  if isDefined { return false }
  table.symbols.append(PcalSymbol(type: type, id: id, context: context, useThis: id))
  return true
}

private func useThis(
  _ table: PcalSymbolTable, _ type: Int, _ id: String, _ context: String
) -> String {
  findSymbol(table, type, id, context)?.useThis ?? id
}

private func useThisVar(_ table: PcalSymbolTable, _ id: String, _ context: String) -> String {
  guard let symbol = findSymbolInContext(table, id, context) else { return id }
  return pcalVariableSymbols.contains(symbol.type) ? symbol.useThis : id
}

private final class PcalSymbolTableBuilder {
  let table = PcalSymbolTable()

  func extractLabeledStmt(_ labeledStmt: PcalLabeledStmt, _ context: String) throws {
    if !insertSymbol(table, PcalSymbolType.label, labeledStmt.label, context) {
      table.errorReport +=
        "\nLabel \(labeledStmt.label) redefined at line \(labeledStmt.line), column \(labeledStmt.col)"
    }
    for statement in labeledStmt.stmts { try extractStmt(statement, context) }
  }

  func extractLabeledStmts(_ stmts: [PcalLabeledStmt], _ context: String) throws {
    for inner in stmts { try extractLabeledStmt(inner, context) }
  }

  func extractStmts(_ stmts: [PcalStmt], _ context: String) throws {
    for inner in stmts { try extractStmt(inner, context) }
  }

  func extractStmt(_ statement: PcalStmt, _ context: String) throws {
    if let node = statement as? PcalWhile {
      try extractStmts(node.unlabDo, context)
      try extractLabeledStmts(node.labDo, context)
    } else if let node = statement as? PcalIf {
      try extractStmts(node.thenStmts, context)
      try extractStmts(node.elseStmts, context)
    } else if let node = statement as? PcalWith {
      try extractStmts(node.doStmts, context)
    } else if let node = statement as? PcalLabelIf {
      try extractStmts(node.unlabThen, context)
      try extractLabeledStmts(node.labThen, context)
      try extractStmts(node.unlabElse, context)
      try extractLabeledStmts(node.labElse, context)
    } else if let node = statement as? PcalEither {
      for stmts in node.ors { try extractStmts(stmts, context) }
    } else if let node = statement as? PcalLabelEither {
      for clause in node.clauses {
        try extractStmts(clause.unlabOr, context)
        try extractLabeledStmts(clause.labOr, context)
      }
    } else if statement is PcalAssign || statement is PcalWhen || statement is PcalPrintS
      || statement is PcalAssert || statement is PcalSkip || statement is PcalCall
      || statement is PcalReturn || statement is PcalCallReturn || statement is PcalCallGoto
      || statement is PcalGoto
    {
      return
    } else {
      throw PcalBugError("Unexpected AST type \(statement.kind)")
    }
  }

  func extractVarDecl(
    _ declaration: PcalVarDecl, _ context: String, _ type: Int? = nil
  ) {
    let actualType = type ?? (context == "" ? PcalSymbolType.global : PcalSymbolType.processVar)
    if !insertSymbol(table, actualType, declaration.name, context) {
      table.errorReport +=
        "\n\(pcalSymbolTypeNames[actualType]) \(declaration.name) redefined at line \(declaration.line), column \(declaration.col)"
    }
  }

  func extractVarDecl(
    _ declaration: PcalPVarDecl, _ context: String, _ type: Int
  ) {
    if !insertSymbol(table, type, declaration.name, context) {
      table.errorReport +=
        "\n\(pcalSymbolTypeNames[type]) \(declaration.name) redefined at line \(declaration.line), column \(declaration.col)"
    }
  }

  func extractProcedure(_ procedure: PcalProcedure) throws {
    let isRedefined = findProcedureIndex(table, procedure.name) < table.procedures.count
    if isRedefined {
      table.errorReport +=
        "\nProcedure \(procedure.name) redefined at line \(procedure.line), column \(procedure.col)"
    }
    if !isRedefined {
      let initialPC: String? =
        procedure.body.isEmpty ? nil : (procedure.body[0] as? PcalLabeledStmt)?.label
      table.procedures.append(
        PcalProcedureEntry(
          name: procedure.name, params: procedure.params, decls: procedure.decls,
          initialPC: initialPC))
    }
    _ = insertSymbol(table, PcalSymbolType.procedure, procedure.name, "")
    for declaration in procedure.decls {
      extractVarDecl(declaration, procedure.name, PcalSymbolType.procedureVar)
    }
    for param in procedure.params {
      extractVarDecl(param, procedure.name, PcalSymbolType.parameter)
    }
    for statement in procedure.body {
      if let labeled = statement as? PcalLabeledStmt {
        try extractLabeledStmt(labeled, procedure.name)
      }
    }
  }

  func extractProcess(_ process: PcalProcess) throws {
    let isRedefined = table.processNames.contains(process.name)
    if isRedefined {
      table.errorReport +=
        "\nProcess \(process.name) redefined at line \(process.line), column \(process.col)"
    }
    if !isRedefined { table.processNames.append(process.name) }
    _ = insertSymbol(table, PcalSymbolType.process, process.name, "")
    for declaration in process.decls { extractVarDecl(declaration, process.name) }
    for statement in process.body {
      if let labeled = statement as? PcalLabeledStmt {
        try extractLabeledStmt(labeled, process.name)
      }
    }
  }
}

private func createPcalSymbolTable(_ ast: PcalAlgorithm) throws -> PcalSymbolTable {
  let builder = PcalSymbolTableBuilder()
  let table = builder.table
  _ = insertSymbol(table, PcalSymbolType.global, "pc", "")
  if !ast.prcds.isEmpty { _ = insertSymbol(table, PcalSymbolType.global, "stack", "") }
  for declaration in ast.decls { builder.extractVarDecl(declaration, "") }
  for item in ast.prcds { try builder.extractProcedure(item) }
  if let multiprocess = ast as? PcalMultiprocess {
    for item in multiprocess.procs { try builder.extractProcess(item) }
  }
  if let uniprocess = ast as? PcalUniprocess {
    for statement in uniprocess.body {
      if let labeled = statement as? PcalLabeledStmt {
        try builder.extractLabeledStmt(labeled, "")
      }
    }
  }
  if !table.errorReport.isEmpty { throw PcalError(table.errorReport) }
  return table
}

private func disambiguatePcalSymbols(_ table: PcalSymbolTable) -> Bool {
  func isAmbiguous(_ id: String) -> Bool {
    table.symbols.filter { $0.useThis == id }.count > 1
  }
  var isRenamed = false
  for type in 0...pcalSymbolTypeCount {
    for symbol in table.symbols where symbol.type == type {
      symbol.useThis = symbol.id
      var suffixLength = 1
      while type > 0 && isAmbiguous(symbol.useThis) {
        let contextChars = Array(symbol.context)
        let contextChar: String
        if suffixLength - 2 < contextChars.count && suffixLength - 2 >= 0 {
          contextChar = String(contextChars[suffixLength - 2])
        } else {
          contextChar = String(type)
        }
        symbol.useThis += suffixLength == 1 ? "_" : contextChar
        suffixLength += 1
      }
      if symbol.id != symbol.useThis { isRenamed = true }
    }
  }
  return isRenamed
}

private func checkForDefaultInitValue(_ table: PcalSymbolTable) throws {
  let uses = table.symbols.filter { $0.id == "defaultInitValue" }.map {
    "\(pcalSymbolTypeNames[$0.type]) name"
  }
  if !uses.isEmpty {
    throw PcalError("Cannot use `defaultInitValue' as \(uses.joined(separator: " or "))")
  }
}

private final class PcalIdFixer {
  let table: PcalSymbolTable
  let log: PcalLog

  init(table: PcalSymbolTable, log: @escaping PcalLog) {
    self.table = table
    self.log = log
  }

  func fixExpr(_ expression: PcalExpr, _ context: String) throws {
    var names: [String] = []
    var replacements: [PcalExpr] = []
    for line in expression.tokens {
      for token in line {
        if token.type != PcalTokenKind.ident { continue }
        let useMe = useThisVar(table, token.string, context)
        if names.contains(token.string) || useMe == token.string { continue }
        names.append(token.string)
        replacements.append(
          createNormalizedPcalExpr([
            [PcalToken(useMe, 0, PcalTokenKind.ident)]
          ]))
      }
    }
    if !replacements.isEmpty {
      try substitutePcalExpr(expression, replacements, names, false)
    }
  }

  func fixVarDecl(_ declaration: PcalVarDecl, _ context: String) throws {
    declaration.name = useThisVar(table, declaration.name, context)
    try fixExpr(declaration.valExpr, context)
  }

  func fixVarDecl(_ declaration: PcalPVarDecl, _ context: String) throws {
    declaration.name = useThisVar(table, declaration.name, context)
    try fixExpr(declaration.valExpr, context)
  }

  func fixLabels(_ labels: inout [String], _ context: String) {
    for index in labels.indices {
      labels[index] = useThis(table, PcalSymbolType.label, labels[index], context)
    }
  }

  func fixProcedureName(_ name: String?, _ context: String) -> String? {
    name.map { useThis(table, PcalSymbolType.procedure, $0, context) }
  }

  func fixLabeledStmt(_ labeledStmt: PcalLabeledStmt, _ context: String) throws {
    labeledStmt.label = useThis(table, PcalSymbolType.label, labeledStmt.label, context)
    for statement in labeledStmt.stmts { try fixStmt(statement, context) }
  }

  func fixStmt(_ statement: PcalStmt, _ context: String) throws {
    if let node = statement as? PcalLabeledStmt {
      try fixLabeledStmt(node, context)
      return
    }
    if let node = statement as? PcalWhile {
      for inner in node.unlabDo { try fixStmt(inner, context) }
      for inner in node.labDo { try fixLabeledStmt(inner, context) }
      try fixExpr(node.test, context)
      return
    }
    if let node = statement as? PcalAssign {
      for assign in node.ass {
        assign.lhs.variable = useThisVar(table, assign.lhs.variable, context)
        try fixExpr(assign.lhs.sub, context)
        try fixExpr(assign.rhs, context)
      }
      return
    }
    if let node = statement as? PcalIf {
      for inner in node.thenStmts { try fixStmt(inner, context) }
      for inner in node.elseStmts { try fixStmt(inner, context) }
      try fixExpr(node.test, context)
      return
    }
    if let node = statement as? PcalWith {
      try fixExpr(node.exp, context)
      for inner in node.doStmts { try fixStmt(inner, context) }
      return
    }
    if let node = statement as? PcalWhen {
      try fixExpr(node.exp, context)
      return
    }
    if let node = statement as? PcalPrintS {
      try fixExpr(node.exp, context)
      return
    }
    if let node = statement as? PcalAssert {
      try fixExpr(node.exp, context)
      return
    }
    if statement is PcalSkip { return }
    if let node = statement as? PcalLabelIf {
      try fixExpr(node.test, context)
      for inner in node.unlabThen { try fixStmt(inner, context) }
      for inner in node.labThen { try fixLabeledStmt(inner, context) }
      for inner in node.unlabElse { try fixStmt(inner, context) }
      for inner in node.labElse { try fixLabeledStmt(inner, context) }
      return
    }
    if let node = statement as? PcalCall {
      node.returnTo = useThis(table, PcalSymbolType.procedure, node.returnTo, context)
      node.to = useThis(table, PcalSymbolType.procedure, node.to, context)
      for arg in node.args { try fixExpr(arg, context) }
      return
    }
    if let node = statement as? PcalReturn {
      node.from = fixProcedureName(node.from, context)
      return
    }
    if let node = statement as? PcalCallReturn {
      node.from = fixProcedureName(node.from, context)
      node.to = useThis(table, PcalSymbolType.procedure, node.to, context)
      for arg in node.args { try fixExpr(arg, context) }
      return
    }
    if let node = statement as? PcalCallGoto {
      if findSymbol(table, PcalSymbolType.label, node.after, context) == nil
        && node.after != "Done"
      {
        throw PcalError(
          "goto to non-existent label `\(node.after)' at line \(node.line), column \(node.col)")
      }
      node.after = useThis(table, PcalSymbolType.label, node.after, context)
      node.to = useThis(table, PcalSymbolType.procedure, node.to, context)
      for arg in node.args { try fixExpr(arg, context) }
      return
    }
    if let node = statement as? PcalGoto {
      if findSymbol(table, PcalSymbolType.label, node.to, context) == nil && node.to != "Done" {
        throw PcalError(
          "goto to non-existent label `\(node.to)' at line \(node.line), column \(node.col)")
      }
      node.to = useThis(table, PcalSymbolType.label, node.to, context)
      return
    }
    if let node = statement as? PcalEither {
      for ors in node.ors {
        for inner in ors { try fixStmt(inner, context) }
      }
      return
    }
    if let node = statement as? PcalLabelEither {
      for clause in node.clauses {
        for inner in clause.unlabOr { try fixStmt(inner, context) }
        for inner in clause.labOr { try fixLabeledStmt(inner, context) }
      }
      return
    }
    throw PcalBugError("Unexpected AST type\(statement.kind)")
  }

  func fixProcedure(_ procedure: PcalProcedure) throws {
    for declaration in procedure.decls { try fixVarDecl(declaration, procedure.name) }
    for param in procedure.params { try fixVarDecl(param, procedure.name) }
    for statement in procedure.body {
      if let labeled = statement as? PcalLabeledStmt {
        try fixLabeledStmt(labeled, procedure.name)
      } else {
        throw PcalRuntimeError("ClassCastException: \(statement.kind)")
      }
    }
    let entry = try getElement(table.procedures, findProcedureIndex(table, procedure.name))
    fixLabels(&procedure.plusLabels, procedure.name)
    fixLabels(&procedure.minusLabels, procedure.name)
    if let initialPC = entry.initialPC {
      entry.initialPC = useThis(table, PcalSymbolType.label, initialPC, procedure.name)
    }
    procedure.name = useThis(table, PcalSymbolType.procedure, procedure.name, "")
    entry.name = procedure.name
  }

  func fixProcess(_ process: PcalProcess) throws {
    for declaration in process.decls { try fixVarDecl(declaration, process.name) }
    for statement in process.body {
      if let labeled = statement as? PcalLabeledStmt {
        try fixLabeledStmt(labeled, process.name)
      } else {
        throw PcalRuntimeError("ClassCastException: \(statement.kind)")
      }
    }
    fixLabels(&process.plusLabels, process.name)
    fixLabels(&process.minusLabels, process.name)
    process.name = useThis(table, PcalSymbolType.process, process.name, "")
  }

  func fixMultiprocess(_ procedures: [PcalProcedure], _ processes: [PcalProcess]) throws {
    for item in procedures { try fixProcedure(item) }
    let procedureNames = procedures.map { $0.name }
    var isCalled: [[Bool]] = procedures.map { procedure in
      procedureNames.map { procedure.proceduresCalled.contains($0) }
    }
    for middle in 0..<procedureNames.count {
      for row in 0..<isCalled.count {
        for end in 0..<isCalled[row].count {
          isCalled[row][end] = isCalled[row][end] || (isCalled[row][middle] && isCalled[middle][end])
        }
      }
    }
    for (index, procedure) in procedures.enumerated() {
      procedure.proceduresCalled = procedureNames.enumerated().filter {
        isCalled[index][$0.offset]
      }.map { $0.element }
    }
    for process in processes {
      try fixProcess(process)
      var called = process.proceduresCalled
      var calledIndex = 0
      while calledIndex < called.count {
        guard let procedureIndex = procedureNames.firstIndex(of: called[calledIndex]) else {
          log("\nUnrecoverable error:\n -- Could not find procedure name `\(called[calledIndex])'.\n")
          return
        }
        for calleeIndex in 0..<procedureNames.count {
          let callee = procedureNames[calleeIndex]
          if isCalled[procedureIndex][calleeIndex] && !called.contains(callee) {
            called.append(callee)
          }
        }
        calledIndex += 1
      }
      process.proceduresCalled = called
    }
  }

  func fixAll(_ ast: PcalAlgorithm) throws {
    for declaration in ast.decls { try fixVarDecl(declaration, "") }
    if let multiprocess = ast as? PcalMultiprocess {
      try fixMultiprocess(multiprocess.prcds, multiprocess.procs)
    }
    if let uniprocess = ast as? PcalUniprocess {
      for item in uniprocess.prcds { try fixProcedure(item) }
      for statement in uniprocess.body {
        if let labeled = statement as? PcalLabeledStmt {
          try fixLabeledStmt(labeled, "")
        } else {
          throw PcalRuntimeError("ClassCastException: \(statement.kind)")
        }
      }
    }
  }
}

private func createStringToken(_ string: String) -> PcalToken {
  PcalToken(string, 0, PcalTokenKind.string)
}
private func createAddedToken(_ string: String) -> PcalToken {
  PcalToken(string, 0, PcalTokenKind.added)
}
private func createBuiltInToken(_ string: String) -> PcalToken {
  PcalToken(string, 0, PcalTokenKind.builtin)
}
private func createIdentToken(_ string: String) -> PcalToken {
  PcalToken(string, 0, PcalTokenKind.ident)
}

private func tokensToExpr(_ tokens: [PcalToken], _ spaces: Int) -> PcalExpr {
  var line: [PcalToken] = []
  for token in tokens {
    let previous = line.last
    let column =
      previous == nil ? 0 : previous!.column + getPcalTokenWidth(previous!) + spaces
    line.append(PcalToken(token.string, column, token.type))
  }
  return createNormalizedPcalExpr([line])
}

private func prettifyStackTopExpr(_ expression: PcalExpr) {
  for (lineIndex, line) in expression.tokens.enumerated() {
    var column = lineIndex == 0 || lineIndex == expression.tokens.count - 1 ? 1 : 6
    for token in line {
      token.column = column
      column += getPcalTokenWidth(token)
      if token.type != PcalTokenKind.builtin { continue }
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
  let result = PcalSingleAssign()
  result.line = line
  result.col = col
  let lhs = PcalLhs()
  lhs.variable = variable
  lhs.sub = sub
  result.lhs = lhs
  result.rhs = rhs
  return result
}

private func createAssign(
  _ assigns: [PcalSingleAssign], _ line: Int = 0, _ col: Int = 0
) -> PcalAssign {
  let result = PcalAssign()
  result.line = line
  result.col = col
  result.ass = assigns
  return result
}

private func makeAssign(
  _ variable: String, _ expression: PcalExpr, _ line: Int = 0, _ col: Int = 0
) -> PcalAssign {
  createAssign(
    [createSingleAssign(variable, createNormalizedPcalExpr([]), expression, line, col)],
    line, col)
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
  let result = PcalWhen()
  result.exp = tokensToExpr(
    [createAddedToken("pc"), createBuiltInToken("="), createStringToken(label)], 1)
  return result
}

private func createPCUpdate(_ next: String?) -> PcalAssign {
  makeAssign("pc", createNormalizedPcalExpr([[createStringToken(next ?? "null")]]))
}

private func getStackHeadTokens(_ field: String) -> [PcalToken] {
  [
    createIdentToken("Head"), createBuiltInToken("("), createAddedToken("stack"),
    createBuiltInToken(")"), createBuiltInToken("."), createIdentToken(field),
  ]
}

private func getStackTailTokens() -> [PcalToken] {
  [
    createIdentToken("Tail"), createBuiltInToken("("), createAddedToken("stack"),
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
  var tokens: [[PcalToken]] = [
    [
      createBuiltInToken("<<"), createBuiltInToken("["), createIdentToken("procedure"),
      createBuiltInToken("|->"), createStringToken(procedure), createBuiltInToken(","),
    ],
    [createIdentToken("pc"), createBuiltInToken("|->")] + pcTokens,
  ]
  for variable in variables {
    tokens[tokens.count - 1].append(createBuiltInToken(","))
    tokens.append([
      createIdentToken(variable.name), createBuiltInToken("|->"), createIdentToken(variable.name),
    ])
  }
  tokens[tokens.count - 1].append(createBuiltInToken("]"))
  tokens[tokens.count - 1].append(createBuiltInToken(">>"))
  tokens.append(tailTokens)
  let expression = createPcalExpr(tokens)
  prettifyStackTopExpr(expression)
  normalizePcalExpr(expression)
  return expression
}

private func createCallStmts(
  _ assign: PcalAssign, _ entry: PcalProcedureEntry, _ call: PcalCall
) throws -> [PcalStmt] {
  if entry.params.count != call.args.count {
    throw PcalError("Procedure \(call.to) called with wrong number of arguments", call)
  }
  for (index, param) in entry.params.enumerated() {
    assign.ass.append(
      createSingleAssign(
        param.name, createNormalizedPcalExpr([]), call.args[index], call.line, call.col))
  }
  return [assign]
    + entry.decls.map { makeAssign($0.name, $0.valExpr, call.line, call.col) }
    + [createPCUpdate(entry.initialPC)]
}

private func createCallStmts(
  _ assign: PcalAssign, _ entry: PcalProcedureEntry, _ call: PcalCallReturn
) throws -> [PcalStmt] {
  if entry.params.count != call.args.count {
    throw PcalError("Procedure \(call.to) called with wrong number of arguments", call)
  }
  for (index, param) in entry.params.enumerated() {
    assign.ass.append(
      createSingleAssign(
        param.name, createNormalizedPcalExpr([]), call.args[index], call.line, call.col))
  }
  return [assign]
    + entry.decls.map { makeAssign($0.name, $0.valExpr, call.line, call.col) }
    + [createPCUpdate(entry.initialPC)]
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

  init(table: PcalSymbolTable, shouldOmitPC: Bool) {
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
    return try createCallStmts(makeAssign("stack", stackPush, call.line, call.col), entry, call)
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
            variable, createPcalExpr(), rhs, innerStatement.line, innerStatement.col)
        ], innerStatement.line, innerStatement.col)
    }
    return [restore("pc", createStackHeadExpr("pc"))]
      + entry.decls.map { restore($0.name, createStackHeadExpr($0.name)) }
      + entry.params.map { restore($0.name, createStackHeadExpr($0.name)) }
      + [restore("stack", createNormalizedPcalExpr([getStackTailTokens()]))]
  }

  func explodeCallReturn(_ innerStatement: PcalCallReturn) throws -> [PcalStmt] {
    guard let from = innerStatement.from else {
      throw PcalError(
        "`return' statement following `call' at \(getPcalLocation(innerStatement)) not in a procedure"
      )
    }
    let fromEntry = try getElement(table.procedures, findProcedureIndex(table, from))
    let toIndex = findProcedureIndex(table, innerStatement.to)
    if toIndex == table.procedures.count {
      throw PcalError("Call of non-existent procedure \(innerStatement.to)", innerStatement)
    }
    let toEntry = table.procedures[toIndex]
    let assign = createAssign([], innerStatement.line, innerStatement.col)
    if from != innerStatement.to {
      for declaration in fromEntry.decls {
        assign.ass.append(
          createSingleAssign(
            declaration.name, createPcalExpr(), createStackHeadExpr(declaration.name),
            innerStatement.line, innerStatement.col))
      }
      let stackPush = createStackPushExpr(
        innerStatement.to, getStackHeadTokens("pc"), toEntry.decls + toEntry.params,
        [createBuiltInToken("\\o")] + getStackTailTokens())
      assign.ass.append(
        createSingleAssign(
          "stack", createNormalizedPcalExpr([]), stackPush, innerStatement.line,
          innerStatement.col))
    }
    return try createCallStmts(assign, toEntry, innerStatement)
  }

  func copyAndExplodeLastStmt(
    _ stmts: inout [PcalStmt], _ next: String
  ) throws -> PcalExplodedStmts {
    if stmts.isEmpty {
      return PcalExplodedStmts(stmts: [], labeledStmts: [], needsGoto: !shouldOmitPC)
    }
    var result = PcalExplodedStmts(stmts: stmts, labeledStmts: [], needsGoto: false)
    let last = stmts[stmts.count - 1]
    if let node = last as? PcalLabelIf {
      let exploded = try explodeLabelIf(node, next)
      stmts.removeLast()
      stmts.append(exploded.stmt)
      result.labeledStmts = exploded.labeledStmts
    } else if let node = last as? PcalLabelEither {
      let exploded = try explodeLabelEither(node, next)
      stmts.removeLast()
      stmts.append(exploded.stmt)
      result.labeledStmts = exploded.labeledStmts
    } else if let node = last as? PcalGoto {
      stmts.removeLast()
      stmts.append(createPCUpdate(node.to))
    } else if let node = last as? PcalCall {
      stmts.removeLast()
      stmts.append(contentsOf: try explodeCall(node, next))
    } else if let node = last as? PcalReturn {
      stmts.removeLast()
      stmts.append(contentsOf: try explodeReturn(node))
    } else if let node = last as? PcalCallReturn {
      stmts.removeLast()
      stmts.append(contentsOf: try explodeCallReturn(node))
    } else if let node = last as? PcalCallGoto {
      stmts.removeLast()
      let call = PcalCall()
      call.to = node.to
      call.returnTo = ""
      call.args = node.args
      call.line = node.line
      call.col = node.col
      stmts.append(contentsOf: try explodeCall(call, node.after))
    } else if let node = last as? PcalIf {
      var thenStmts = node.thenStmts
      let explodedThen = try copyAndExplodeLastStmt(&thenStmts, next)
      node.thenStmts = thenStmts
      var elseStmts = node.elseStmts
      let explodedElse = try copyAndExplodeLastStmt(&elseStmts, next)
      node.elseStmts = elseStmts
      result.labeledStmts.append(contentsOf: explodedThen.labeledStmts)
      result.labeledStmts.append(contentsOf: explodedElse.labeledStmts)
      if !shouldOmitPC {
        result.needsGoto = explodedThen.needsGoto && explodedElse.needsGoto
        if !result.needsGoto {
          if explodedThen.needsGoto { node.thenStmts.append(createPCUpdate(next)) }
          if explodedElse.needsGoto { node.elseStmts.append(createPCUpdate(next)) }
        }
      }
    } else if let node = last as? PcalEither {
      var explodedOrs: [PcalExplodedStmts] = []
      for index in node.ors.indices {
        var ors = node.ors[index]
        let exploded = try copyAndExplodeLastStmt(&ors, next)
        node.ors[index] = ors
        result.labeledStmts.append(contentsOf: exploded.labeledStmts)
        explodedOrs.append(exploded)
      }
      result.needsGoto = explodedOrs.allSatisfy { $0.needsGoto }
      if !shouldOmitPC && !result.needsGoto {
        for index in explodedOrs.indices {
          if explodedOrs[index].needsGoto {
            node.ors[index].append(createPCUpdate(next))
          }
        }
      }
    } else if let node = last as? PcalWith {
      var doStmts = node.doStmts
      let exploded = try copyAndExplodeLastStmt(&doStmts, next)
      node.doStmts = doStmts
      result.labeledStmts.append(contentsOf: exploded.labeledStmts)
      result.needsGoto = exploded.needsGoto
    } else {
      result.needsGoto = true
    }
    if shouldOmitPC { result.needsGoto = false }
    result.stmts = stmts
    return result
  }

  func copyAndExplodeLastStmtWithGoto(
    _ stmts: inout [PcalStmt], _ next: String
  ) throws -> PcalExplodedStmts {
    var exploded = try copyAndExplodeLastStmt(&stmts, next)
    if exploded.needsGoto { exploded.stmts.append(createPCUpdate(next)) }
    return exploded
  }

  func explodeLabeledStmt(
    _ labeledStmt: PcalLabeledStmt, _ next: String
  ) throws -> [PcalLabeledStmt] {
    if let first = labeledStmt.stmts.first as? PcalWhile {
      return try explodeWhile(labeledStmt, first, next)
    }
    var copy = labeledStmt.stmts
    let exploded = try copyAndExplodeLastStmtWithGoto(&copy, next)
    var result: [PcalLabeledStmt] = []
    if !shouldOmitPC {
      let newLabeled = PcalLabeledStmt()
      newLabeled.col = labeledStmt.col
      newLabeled.line = labeledStmt.line
      newLabeled.label = labeledStmt.label
      var stmts = exploded.stmts
      stmts.insert(createPCCheck(labeledStmt.label), at: 0)
      newLabeled.stmts = stmts
      result.append(newLabeled)
    }
    result.append(contentsOf: exploded.labeledStmts)
    return result
  }

  func explodeLabeledStmtSeq(
    _ seq: [PcalLabeledStmt], _ next: String
  ) throws -> [PcalLabeledStmt] {
    var result: [PcalLabeledStmt] = []
    for (index, labeledStmt) in seq.enumerated() {
      let nextLabel = index < seq.count - 1 ? seq[index + 1].label : next
      result.append(contentsOf: try explodeLabeledStmt(labeledStmt, nextLabel))
    }
    return result
  }

  func explodeWhile(
    _ labeledStmt: PcalLabeledStmt, _ loop: PcalWhile, _ next: String
  ) throws -> [PcalLabeledStmt] {
    let unlabDoNext = loop.labDo.isEmpty ? labeledStmt.label : loop.labDo[0].label
    var body = loop.unlabDo
    let explodedBody = try copyAndExplodeLastStmtWithGoto(&body, unlabDoNext)
    var rest = Array(labeledStmt.stmts.dropFirst())
    let explodedRest = try copyAndExplodeLastStmtWithGoto(&rest, next)
    let isForever = try isTrue(loop.test)
    let loopStmts: [PcalStmt]
    if isForever {
      loopStmts = explodedBody.stmts
    } else {
      let ifNode = PcalIf()
      ifNode.test = loop.test
      ifNode.thenStmts = explodedBody.stmts
      ifNode.elseStmts = explodedRest.stmts
      loopStmts = [ifNode]
    }
    let newLabeled = PcalLabeledStmt()
    newLabeled.col = labeledStmt.col
    newLabeled.line = labeledStmt.line
    newLabeled.label = labeledStmt.label
    newLabeled.stmts =
      (shouldOmitPC ? [] : [createPCCheck(labeledStmt.label)]) + loopStmts
    var result: [PcalLabeledStmt] = [newLabeled]
    result.append(contentsOf: try explodeLabeledStmtSeq(loop.labDo, labeledStmt.label))
    result.append(contentsOf: explodedBody.labeledStmts)
    if !isForever { result.append(contentsOf: explodedRest.labeledStmts) }
    return result
  }

  func explodeLabelIf(
    _ statement: PcalLabelIf, _ next: String
  ) throws -> (stmt: PcalStmt, labeledStmts: [PcalLabeledStmt]) {
    var unlabThen = statement.unlabThen
    let explodedThen = try copyAndExplodeLastStmtWithGoto(
      &unlabThen, statement.labThen.isEmpty ? next : statement.labThen[0].label)
    var unlabElse = statement.unlabElse
    let explodedElse = try copyAndExplodeLastStmtWithGoto(
      &unlabElse, statement.labElse.isEmpty ? next : statement.labElse[0].label)
    var labeledStmts = try explodeLabeledStmtSeq(statement.labThen, next)
    labeledStmts.append(contentsOf: try explodeLabeledStmtSeq(statement.labElse, next))
    labeledStmts.append(contentsOf: explodedThen.labeledStmts)
    labeledStmts.append(contentsOf: explodedElse.labeledStmts)
    let newIf = PcalIf()
    newIf.col = statement.col
    newIf.line = statement.line
    newIf.test = statement.test
    newIf.thenStmts = explodedThen.stmts
    newIf.elseStmts = explodedElse.stmts
    return (newIf, labeledStmts)
  }

  func explodeLabelEither(
    _ statement: PcalLabelEither, _ next: String
  ) throws -> (stmt: PcalStmt, labeledStmts: [PcalLabeledStmt]) {
    var ors: [[PcalStmt]] = []
    var labeledStmts: [PcalLabeledStmt] = []
    for clause in statement.clauses {
      var unlabOr = clause.unlabOr
      let exploded = try copyAndExplodeLastStmtWithGoto(
        &unlabOr, clause.labOr.isEmpty ? next : clause.labOr[0].label)
      ors.append(exploded.stmts)
      labeledStmts.append(contentsOf: exploded.labeledStmts)
      labeledStmts.append(contentsOf: try explodeLabeledStmtSeq(clause.labOr, next))
    }
    let newEither = PcalEither()
    newEither.col = statement.col
    newEither.line = statement.line
    newEither.ors = ors
    return (newEither, labeledStmts)
  }

  func explodeBody(_ body: [PcalStmt], _ next: String) throws -> [PcalLabeledStmt] {
    var labeled: [PcalLabeledStmt] = []
    for statement in body {
      if let stmt = statement as? PcalLabeledStmt {
        labeled.append(stmt)
      } else {
        throw PcalRuntimeError("ClassCastException: \(statement.kind)")
      }
    }
    return try explodeLabeledStmtSeq(labeled, next)
  }

  func explodeProcedure(_ procedure: PcalProcedure) throws -> PcalProcedure {
    currentProcedure = procedure.name
    let body = try explodeBody(
      procedure.body, useThis(table, PcalSymbolType.label, "Error", ""))
    currentProcedure = nil
    let result = PcalProcedure()
    result.col = procedure.col
    result.line = procedure.line
    result.name = procedure.name
    result.minusLabels = []
    result.plusLabels = []
    result.proceduresCalled = []
    result.params = procedure.params
    result.decls = procedure.decls
    result.body = body
    return result
  }

  func explodeProcess(_ process: PcalProcess) throws -> PcalProcess {
    let result = PcalProcess()
    result.col = process.col
    result.line = process.line
    result.name = process.name
    result.fairness = 0
    result.minusLabels = []
    result.plusLabels = []
    result.proceduresCalled = []
    result.isEq = process.isEq
    result.id = process.id
    result.decls = process.decls
    result.body = try explodeBody(process.body, "Done")
    return result
  }

  func explodeAlgorithm(_ ast: PcalAlgorithm) throws -> PcalAlgorithm {
    var prcds: [PcalProcedure] = []
    for procedure in ast.prcds { prcds.append(try explodeProcedure(procedure)) }
    if let uniprocess = ast as? PcalUniprocess {
      let result = PcalUniprocess()
      result.col = uniprocess.col
      result.line = uniprocess.line
      result.name = uniprocess.name
      result.decls = uniprocess.decls
      result.defs = uniprocess.defs
      result.prcds = prcds
      result.body = try explodeBody(uniprocess.body, "Done")
      return result
    }
    guard let multiprocess = ast as? PcalMultiprocess else {
      throw PcalError("Expected a multiprocess algorithm")
    }
    let result = PcalMultiprocess()
    result.col = multiprocess.col
    result.line = multiprocess.line
    result.name = multiprocess.name
    result.decls = multiprocess.decls
    result.defs = multiprocess.defs
    result.prcds = prcds
    result.procs = try multiprocess.procs.map { try explodeProcess($0) }
    return result
  }
}

private func checkPcalTlaGen(_ explodedAst: PcalAlgorithm, _ shouldOmitPC: Bool) throws {
  var vars = shouldOmitPC ? [] : ["pc"]
  vars.append(contentsOf: explodedAst.decls.map { $0.name })
  if !explodedAst.prcds.isEmpty { vars.append("stack") }
  for procedure in explodedAst.prcds {
    vars.append(contentsOf: procedure.params.map { $0.name })
    vars.append(contentsOf: procedure.decls.map { $0.name })
  }
  if let multiprocess = explodedAst as? PcalMultiprocess {
    for process in multiprocess.procs {
      vars.append(contentsOf: process.decls.map { $0.name })
    }
  }
  if vars.isEmpty { throw PcalError("The algorithm has no variables.") }

  func setChanged(_ changed: inout [Int], _ variable: String) -> Int {
    guard let index = vars.firstIndex(of: variable) else { return 0 }
    changed[index] += 1
    return changed[index]
  }

  func mergeChanged(_ changed: inout [Int], _ other: [Int]) {
    for index in 0..<other.count {
      changed[index] = max(changed[index], other[index])
    }
  }

  func sortSingleAssigns(_ assigns: [PcalSingleAssign]) -> [PcalSingleAssign] {
    assigns.enumerated().sorted { left, right in
      if left.element.lhs.variable == right.element.lhs.variable {
        return left.offset < right.offset
      }
      return left.element.lhs.variable < right.element.lhs.variable
    }.map { $0.element }
  }

  func checkAssign(_ assign: PcalAssign, _ changed: inout [Int]) throws {
    var thisChanged = changed
    assign.ass = sortSingleAssigns(assign.ass)
    var seen = Set<String>()
    var ordered: [String] = []
    for single in assign.ass where !seen.contains(single.lhs.variable) {
      seen.insert(single.lhs.variable)
      ordered.append(single.lhs.variable)
    }
    for variable in ordered {
      let group = assign.ass.filter { $0.lhs.variable == variable }
      if !vars.contains(variable) {
        throw PcalError("Assignment to undeclared variable \(variable)", group[0])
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
    if let assign = statement as? PcalAssign {
      try checkAssign(assign, &changed)
      return
    }
    if let node = statement as? PcalIf {
      var thenChanged = changed
      var elseChanged = changed
      for inner in node.thenStmts { try checkStmt(inner, &thenChanged) }
      for inner in node.elseStmts { try checkStmt(inner, &elseChanged) }
      mergeChanged(&changed, thenChanged)
      mergeChanged(&changed, elseChanged)
      return
    }
    if let node = statement as? PcalEither {
      var allChanged = changed
      for orStmts in node.ors {
        var orChanged = changed
        for inner in orStmts { try checkStmt(inner, &orChanged) }
        mergeChanged(&allChanged, orChanged)
      }
      mergeChanged(&changed, allChanged)
      return
    }
    if let node = statement as? PcalWith {
      for inner in node.doStmts { try checkStmt(inner, &changed) }
      return
    }
    if statement is PcalWhen || statement is PcalPrintS || statement is PcalAssert
      || statement is PcalSkip
    {
      return
    }
    throw PcalBugError("Unexpected AST type \(statement.kind)")
  }

  func checkBody(_ body: [PcalStmt]) throws {
    for statement in body {
      var changed = vars.map { _ in 0 }
      if let labeled = statement as? PcalLabeledStmt {
        for inner in labeled.stmts { try checkStmt(inner, &changed) }
      } else {
        throw PcalRuntimeError("ClassCastException: \(statement.kind)")
      }
    }
  }

  for procedure in explodedAst.prcds { try checkBody(procedure.body) }
  if let uniprocess = explodedAst as? PcalUniprocess {
    try checkBody(uniprocess.body)
  } else if let multiprocess = explodedAst as? PcalMultiprocess {
    for process in multiprocess.procs { try checkBody(process.body) }
  }
}

func translatePcalAlgorithm(_ parsed: PcalParseResult, _ log: @escaping PcalLog) throws {
  let ast = parsed.ast
  let table = try createPcalSymbolTable(ast)
  if disambiguatePcalSymbols(table) { log("Warning: symbols were renamed.") }
  let fixer = PcalIdFixer(table: table, log: log)
  try fixer.fixAll(ast)
  let exploder = PcalExploder(table: table, shouldOmitPC: parsed.shouldOmitPC)
  let exploded = try exploder.explodeAlgorithm(ast)
  try checkPcalTlaGen(exploded, parsed.shouldOmitPC)
  if parsed.hasDefaultInitialization { try checkForDefaultInitValue(table) }
}
