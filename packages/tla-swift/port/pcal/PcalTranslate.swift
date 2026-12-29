/// tla-ts src/pcal/translate.ts

internal enum PcalSymbolType {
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
  "Global variable",
  "Label",
  "Procedure",
  "Process",
  "Process variable",
  "Procedure variable",
  "Parameter",
]

private let pcalVariableSymbols: Set<Int> = [
  PcalSymbolType.global,
  PcalSymbolType.processVar,
  PcalSymbolType.procedureVar,
  PcalSymbolType.parameter,
]

private final class PcalSymbol {
  let type: Int
  let id: String
  let context: String
  var useThis: String

  init(_ type: Int, _ id: String, _ context: String, _ useThis: String) {
    self.type = type
    self.id = id
    self.context = context
    self.useThis = useThis
  }
}

internal final class PcalProcedureEntry {
  var name: String
  let params: [PcalPVarDecl]
  let decls: [PcalPVarDecl]
  var initialPC: String?

  init(_ name: String, _ params: [PcalPVarDecl], _ decls: [PcalPVarDecl], _ initialPC: String?) {
    self.name = name
    self.params = params
    self.decls = decls
    self.initialPC = initialPC
  }
}

internal final class PcalSymbolTable {
  fileprivate var symbols: [PcalSymbol] = []
  var procedures: [PcalProcedureEntry] = []
  var processNames: [String] = []
  var errorReport = ""
}

private func pcalTranslateFindSymbol(
  _ table: PcalSymbolTable, _ type: Int, _ id: String?, _ context: String
) -> PcalSymbol? {
  guard let id else { return nil }
  return table.symbols.first {
    $0.id.utf16.elementsEqual(id.utf16) && $0.context.utf16.elementsEqual(context.utf16)
      && $0.type == type
  }
}

private func findSymbolInContext(
  _ table: PcalSymbolTable, _ id: String, _ context: String
) -> PcalSymbol? {
  table.symbols.first {
    $0.id.utf16.elementsEqual(id.utf16) && $0.context.utf16.elementsEqual(context.utf16)
  }
}

internal func findProcedureIndex(_ table: PcalSymbolTable, _ name: String) -> Int {
  table.procedures.firstIndex { $0.name.utf16.elementsEqual(name.utf16) } ?? table.procedures.count
}

private func insertSymbol(
  _ table: PcalSymbolTable, _ type: Int, _ id: String, _ context: String
) -> Bool {
  let isVariable =
    type == PcalSymbolType.procedureVar || type == PcalSymbolType.processVar
    || type == PcalSymbolType.parameter
  let isDefined =
    isVariable
    ? pcalTranslateFindSymbol(table, PcalSymbolType.global, id, "") != nil
      || findSymbolInContext(table, id, context) != nil
    : pcalTranslateFindSymbol(table, type, id, context) != nil
  if isDefined { return false }
  table.symbols.append(PcalSymbol(type, id, context, id))
  return true
}

internal func useThis(
  _ table: PcalSymbolTable, _ type: Int, _ id: String, _ context: String
) -> String {
  pcalTranslateFindSymbol(table, type, id, context)?.useThis ?? id
}

private func useThisVar(_ table: PcalSymbolTable, _ id: String, _ context: String) -> String {
  guard let symbol = findSymbolInContext(table, id, context) else { return id }
  return pcalVariableSymbols.contains(symbol.type) ? symbol.useThis : id
}

private protocol PcalTranslateVarDecl: AnyObject {
  var `var`: String { get set }
  var val: PcalExpr { get }
  var base: PcalBase { get }
}

extension PcalVarDecl: PcalTranslateVarDecl {}
extension PcalPVarDecl: PcalTranslateVarDecl {}

private final class PcalSymbolTableBuilder {
  let table = PcalSymbolTable()

  func extractLabeledStmt(_ labeledStmt: PcalLabeledStmt, _ context: String) throws {
    if !insertSymbol(table, PcalSymbolType.label, labeledStmt.label, context) {
      table.errorReport +=
        "\nLabel \(labeledStmt.label) redefined at line \(labeledStmt.base.line), column \(labeledStmt.base.col)"
    }
    for statement in labeledStmt.stmts { try extractStmt(statement, context) }
  }

  func extractStmt(_ statement: PcalStmt, _ context: String) throws {
    func extractStmts(_ stmts: [PcalStmt]) throws {
      for innerStmt in stmts { try extractStmt(innerStmt, context) }
    }
    func extractLabeledStmts(_ stmts: [PcalLabeledStmt]) throws {
      for innerStmt in stmts { try extractLabeledStmt(innerStmt, context) }
    }
    switch statement {
    case let statement as PcalWhile:
      try extractStmts(statement.unlabDo)
      try extractLabeledStmts(statement.labDo)
    case let statement as PcalIf:
      try extractStmts(statement.Then)
      try extractStmts(statement.Else)
    case let statement as PcalWith:
      try extractStmts(statement.Do)
    case let statement as PcalLabelIf:
      try extractStmts(statement.unlabThen)
      try extractLabeledStmts(statement.labThen)
      try extractStmts(statement.unlabElse)
      try extractLabeledStmts(statement.labElse)
    case let statement as PcalEither:
      for stmts in statement.ors { try extractStmts(stmts) }
    case let statement as PcalLabelEither:
      for clause in statement.clauses {
        try extractStmts(clause.unlabOr)
        try extractLabeledStmts(clause.labOr)
      }
    case is PcalAssign, is PcalWhen, is PcalPrintS, is PcalAssert, is PcalSkip,
      is PcalCall, is PcalReturn, is PcalCallReturn, is PcalCallGoto, is PcalGoto:
      return
    default:
      throw PcalBugError("Unexpected AST type \(statement.kind)")
    }
  }

  func extractVarDecl(
    _ declaration: any PcalTranslateVarDecl, _ context: String, _ type: Int? = nil
  ) {
    let type = type ?? (context.isEmpty ? PcalSymbolType.global : PcalSymbolType.processVar)
    if !insertSymbol(table, type, declaration.var, context) {
      table.errorReport +=
        "\n\(pcalSymbolTypeNames[type]) \(declaration.var) redefined at line \(declaration.base.line), column \(declaration.base.col)"
    }
  }

  func extractProcedure(_ procedure: PcalProcedure) throws {
    let isRedefined = findProcedureIndex(table, procedure.name) < table.procedures.count
    if isRedefined {
      table.errorReport +=
        "\nProcedure \(procedure.name) redefined at line \(procedure.base.line), column \(procedure.base.col)"
    }
    if !isRedefined {
      let initialPC = try procedure.body.first.map { try toLabeledStmt($0).label }
      table.procedures.append(
        PcalProcedureEntry(procedure.name, procedure.params, procedure.decls, initialPC))
    }
    _ = insertSymbol(table, PcalSymbolType.procedure, procedure.name, "")
    for declaration in procedure.decls {
      extractVarDecl(declaration, procedure.name, PcalSymbolType.procedureVar)
    }
    for param in procedure.params {
      extractVarDecl(param, procedure.name, PcalSymbolType.parameter)
    }
    for statement in procedure.body {
      try extractLabeledStmt(toLabeledStmt(statement), procedure.name)
    }
  }

  func extractProcess(_ process: PcalProcess) throws {
    let isRedefined = table.processNames.contains { $0.utf16.elementsEqual(process.name.utf16) }
    if isRedefined {
      table.errorReport +=
        "\nProcess \(process.name) redefined at line \(process.base.line), column \(process.base.col)"
    }
    if !isRedefined { table.processNames.append(process.name) }
    _ = insertSymbol(table, PcalSymbolType.process, process.name, "")
    for declaration in process.decls { extractVarDecl(declaration, process.name) }
    for statement in process.body { try extractLabeledStmt(toLabeledStmt(statement), process.name) }
  }
}

internal func createPcalSymbolTable(_ ast: PcalAlgorithm) throws -> PcalSymbolTable {
  let builder = PcalSymbolTableBuilder()
  let table = builder.table
  _ = insertSymbol(table, PcalSymbolType.global, "pc", "")
  let uniprocess = ast as? PcalUniprocess
  let multiprocess = ast as? PcalMultiprocess
  let procedures = uniprocess?.prcds ?? multiprocess?.prcds ?? []
  if !procedures.isEmpty { _ = insertSymbol(table, PcalSymbolType.global, "stack", "") }
  for declaration in uniprocess?.decls ?? multiprocess?.decls ?? [] {
    builder.extractVarDecl(declaration, "")
  }
  for item in procedures { try builder.extractProcedure(item) }
  if let multiprocess {
    for item in multiprocess.procs { try builder.extractProcess(item) }
  }
  if let uniprocess {
    for statement in uniprocess.body {
      try builder.extractLabeledStmt(toLabeledStmt(statement), "")
    }
  }
  if !table.errorReport.isEmpty { throw PcalError(table.errorReport) }
  return table
}

internal func disambiguatePcalSymbols(_ table: PcalSymbolTable) -> Bool {
  func isAmbiguous(_ id: String) -> Bool {
    table.symbols.filter { $0.useThis.utf16.elementsEqual(id.utf16) }.count > 1
  }
  var isRenamed = false
  for type in 0...pcalSymbolTypeCount {
    for symbol in table.symbols {
      if symbol.type != type { continue }
      symbol.useThis = symbol.id
      let context = Array(symbol.context.utf16)
      var suffixLength = 1
      while type > 0 && isAmbiguous(symbol.useThis) {
        if suffixLength == 1 {
          symbol.useThis += "_"
        } else if context.indices.contains(suffixLength - 2) {
          symbol.useThis += String(decoding: [context[suffixLength - 2]], as: UTF16.self)
        } else {
          symbol.useThis += String(type)
        }
        suffixLength += 1
      }
      if !symbol.id.utf16.elementsEqual(symbol.useThis.utf16) { isRenamed = true }
    }
  }
  return isRenamed
}

internal func checkForDefaultInitValue(_ table: PcalSymbolTable) throws {
  let uses = table.symbols.filter { $0.id == "defaultInitValue" }.map {
    "\(pcalSymbolTypeNames[$0.type]) name"
  }
  if !uses.isEmpty {
    throw PcalError("Cannot use `defaultInitValue' as \(uses.joined(separator: " or "))")
  }
}

private final class PcalIdFixer {
  let table: PcalSymbolTable
  let log: (String) throws -> Void

  init(_ table: PcalSymbolTable, _ log: @escaping (String) throws -> Void) {
    self.table = table
    self.log = log
  }

  func fixExpr(_ expression: PcalExpr, _ context: String) throws {
    var names: [String] = []
    var replacements: [PcalExpr] = []
    for line in expression.tokens {
      for token in line {
        if token.type != PcalTokenType.ident { continue }
        let useMe = useThisVar(table, token.string, context)
        if names.contains(where: { $0.utf16.elementsEqual(token.string.utf16) })
          || useMe.utf16.elementsEqual(token.string.utf16)
        {
          continue
        }
        names.append(token.string)
        replacements.append(createNormalizedPcalExpr([[createIdentToken(useMe)]]))
      }
    }
    if !replacements.isEmpty { try substitutePcalExpr(expression, replacements, names, false) }
  }

  func fixVarDecl(_ declaration: any PcalTranslateVarDecl, _ context: String) throws {
    declaration.var = useThisVar(table, declaration.var, context)
    try fixExpr(declaration.val, context)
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
    switch statement {
    case let statement as PcalLabeledStmt:
      try fixLabeledStmt(statement, context)
    case let statement as PcalWhile:
      try fixWhile(statement, context)
    case let statement as PcalAssign:
      try fixAssign(statement, context)
    case let statement as PcalIf:
      try fixIf(statement, context)
    case let statement as PcalWith:
      try fixWith(statement, context)
    case let statement as PcalWhen:
      try fixExpr(statement.exp, context)
    case let statement as PcalPrintS:
      try fixExpr(statement.exp, context)
    case let statement as PcalAssert:
      try fixExpr(statement.exp, context)
    case is PcalSkip:
      return
    case let statement as PcalLabelIf:
      try fixLabelIf(statement, context)
    case let statement as PcalCall:
      try fixCall(statement, context)
    case let statement as PcalReturn:
      statement.from = fixProcedureName(statement.from, context)
    case let statement as PcalCallReturn:
      try fixCallReturn(statement, context)
    case let statement as PcalCallGoto:
      try fixCallGoto(statement, context)
    case let statement as PcalGoto:
      try fixGoto(statement, context)
    case let statement as PcalEither:
      for stmts in statement.ors { try fixStmts(stmts, context) }
    case let statement as PcalLabelEither:
      try fixLabelEither(statement, context)
    default:
      throw PcalBugError("Unexpected AST type\(statement.kind)")
    }
  }

  func fixStmts(_ stmts: [PcalStmt], _ context: String) throws {
    for innerStmt in stmts { try fixStmt(innerStmt, context) }
  }

  func fixLabeledStmts(_ stmts: [PcalLabeledStmt], _ context: String) throws {
    for innerStmt in stmts { try fixLabeledStmt(innerStmt, context) }
  }

  func fixExprs(_ exprs: [PcalExpr], _ context: String) throws {
    for expression in exprs { try fixExpr(expression, context) }
  }

  func fixWhile(_ statement: PcalWhile, _ context: String) throws {
    try fixStmts(statement.unlabDo, context)
    try fixLabeledStmts(statement.labDo, context)
    try fixExpr(statement.test, context)
  }

  func fixAssign(_ statement: PcalAssign, _ context: String) throws {
    for assign in statement.ass {
      assign.lhs.var = useThisVar(table, assign.lhs.var, context)
      try fixExpr(assign.lhs.sub, context)
      try fixExpr(assign.rhs, context)
    }
  }

  func fixIf(_ statement: PcalIf, _ context: String) throws {
    try fixStmts(statement.Then, context)
    try fixStmts(statement.Else, context)
    try fixExpr(statement.test, context)
  }

  func fixWith(_ statement: PcalWith, _ context: String) throws {
    try fixExpr(statement.exp, context)
    try fixStmts(statement.Do, context)
  }

  func fixLabelIf(_ statement: PcalLabelIf, _ context: String) throws {
    try fixExpr(statement.test, context)
    try fixStmts(statement.unlabThen, context)
    try fixLabeledStmts(statement.labThen, context)
    try fixStmts(statement.unlabElse, context)
    try fixLabeledStmts(statement.labElse, context)
  }

  func fixCall(_ statement: PcalCall, _ context: String) throws {
    statement.returnTo = useThis(table, PcalSymbolType.procedure, statement.returnTo, context)
    statement.to = useThis(table, PcalSymbolType.procedure, statement.to, context)
    try fixExprs(statement.args, context)
  }

  func fixCallReturn(_ statement: PcalCallReturn, _ context: String) throws {
    statement.from = fixProcedureName(statement.from, context)
    statement.to = useThis(table, PcalSymbolType.procedure, statement.to, context)
    try fixExprs(statement.args, context)
  }

  func fixCallGoto(_ statement: PcalCallGoto, _ context: String) throws {
    // Deviation from TLC 1.7.4: its translator resumes a call-goto at a name it never checks or renames.
    if pcalTranslateFindSymbol(table, PcalSymbolType.label, statement.after, context) == nil
      && statement.after != "Done"
    {
      throw PcalError(
        "goto to non-existent label `\(statement.after)' at line \(statement.base.line), column \(statement.base.col)"
      )
    }
    statement.after = useThis(table, PcalSymbolType.label, statement.after, context)
    statement.to = useThis(table, PcalSymbolType.procedure, statement.to, context)
    try fixExprs(statement.args, context)
  }

  func fixGoto(_ statement: PcalGoto, _ context: String) throws {
    if pcalTranslateFindSymbol(table, PcalSymbolType.label, statement.to, context) == nil
      && statement.to != "Done"
    {
      throw PcalError(
        "goto to non-existent label `\(statement.to)' at line \(statement.base.line), column \(statement.base.col)"
      )
    }
    statement.to = useThis(table, PcalSymbolType.label, statement.to, context)
  }

  func fixLabelEither(_ statement: PcalLabelEither, _ context: String) throws {
    for clause in statement.clauses {
      try fixStmts(clause.unlabOr, context)
      try fixLabeledStmts(clause.labOr, context)
    }
  }

  func fixProcedure(_ procedure: PcalProcedure) throws {
    for declaration in procedure.decls { try fixVarDecl(declaration, procedure.name) }
    for param in procedure.params { try fixVarDecl(param, procedure.name) }
    for statement in procedure.body { try fixLabeledStmt(toLabeledStmt(statement), procedure.name) }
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
    for statement in process.body { try fixLabeledStmt(toLabeledStmt(statement), process.name) }
    fixLabels(&process.plusLabels, process.name)
    fixLabels(&process.minusLabels, process.name)
    process.name = useThis(table, PcalSymbolType.process, process.name, "")
  }

  func fixMultiprocess(_ procedures: [PcalProcedure], _ processes: [PcalProcess]) throws {
    for item in procedures { try fixProcedure(item) }
    let procedureNames = procedures.map { $0.name }
    var isCalled = procedures.map { procedure in
      procedureNames.map { name in
        procedure.proceduresCalled.contains { $0.utf16.elementsEqual(name.utf16) }
      }
    }
    for middle in procedureNames.indices {
      for row in isCalled.indices {
        for end in isCalled[row].indices {
          isCalled[row][end] =
            isCalled[row][end] || (isCalled[row][middle] && isCalled[middle][end])
        }
      }
    }
    for index in procedures.indices {
      let procedure = procedures[index]
      procedure.proceduresCalled = procedureNames.enumerated().compactMap { indexAndName in
        isCalled[index][indexAndName.offset] ? indexAndName.element : nil
      }
    }
    for process in processes {
      try fixProcess(process)
      var calledIndex = 0
      while calledIndex < process.proceduresCalled.count {
        let called = process.proceduresCalled[calledIndex]
        guard
          let procedureIndex = procedureNames.firstIndex(where: {
            $0.utf16.elementsEqual(called.utf16)
          })
        else {
          try log("\nUnrecoverable error:\n -- Could not find procedure name `\(called)'.\n")
          return
        }
        for calleeIndex in procedureNames.indices {
          let callee = procedureNames[calleeIndex]
          if isCalled[procedureIndex][calleeIndex]
            && !process.proceduresCalled.contains(where: { $0.utf16.elementsEqual(callee.utf16) })
          {
            process.proceduresCalled.append(callee)
          }
        }
        calledIndex += 1
      }
    }
  }
}

internal func fixPcalIds(
  _ ast: PcalAlgorithm, _ table: PcalSymbolTable, _ log: (String) throws -> Void
) throws {
  try withoutActuallyEscaping(log) { log in
    let fixer = PcalIdFixer(table, log)
    let uniprocess = ast as? PcalUniprocess
    let multiprocess = ast as? PcalMultiprocess
    for declaration in uniprocess?.decls ?? multiprocess?.decls ?? [] {
      try fixer.fixVarDecl(declaration, "")
    }
    if let multiprocess { try fixer.fixMultiprocess(multiprocess.prcds, multiprocess.procs) }
    if let uniprocess {
      for item in uniprocess.prcds { try fixer.fixProcedure(item) }
      for statement in uniprocess.body { try fixer.fixLabeledStmt(toLabeledStmt(statement), "") }
    }
  }
}
