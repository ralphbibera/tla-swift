/// tla-ts src/pcal/ast.ts, the types

enum PcalTokenType {
  static let builtin = 1
  static let number = 2
  static let string = 3
  static let ident = 4
  static let added = 5
}

final class PcalToken {
  var string: String
  var column: Int
  var type: Int

  init(string: String, column: Int, type: Int) {
    self.string = string
    self.column = column
    self.type = type
  }
}

final class PcalExpr {
  var tokens: [[PcalToken]]
  var anchorTokens: [PcalToken?]?
  var anchorTokCol: [Int]?

  init(tokens: [[PcalToken]], anchorTokens: [PcalToken?]?, anchorTokCol: [Int]?) {
    self.tokens = tokens
    self.anchorTokens = anchorTokens
    self.anchorTokCol = anchorTokCol
  }
}

struct PcalCoord {
  var line: Int
  var item: Int
}

struct PcalParams {
  var labelFlag: Bool
  var labelRoot: String
  var fairnessOption: String
  var checkTermination: Bool
  var specOption: Bool
  var myspecOption: Bool
  var inputVersionNumber: Int
}

let pcalVersionWeight = 1903

let pcalFairness = ["unfair", "wf", "sf"]

struct PcalBase {
  var col: Int
  var line: Int
  var macroCol: Int
  var macroLine: Int
  var lbl: String
}

/// Two names can hold one node, so nodes are classes.
class PcalNode {
  final var base: PcalBase

  init(_ base: PcalBase) { self.base = base }

  /// The name of the TypeScript kind.
  var kind: String { "" }
}

class PcalStmt: PcalNode {}

class PcalAlgorithm: PcalNode {}

final class PcalUniprocess: PcalAlgorithm {
  var name: String
  var decls: [PcalVarDecl]
  var defs: PcalExpr
  var prcds: [PcalProcedure]
  var body: [PcalStmt]

  override var kind: String { "Uniprocess" }

  init(
    _ base: PcalBase, name: String, decls: [PcalVarDecl], defs: PcalExpr, prcds: [PcalProcedure],
    body: [PcalStmt]
  ) {
    self.name = name
    self.decls = decls
    self.defs = defs
    self.prcds = prcds
    self.body = body
    super.init(base)
  }
}

final class PcalMultiprocess: PcalAlgorithm {
  var name: String
  var decls: [PcalVarDecl]
  var defs: PcalExpr
  var prcds: [PcalProcedure]
  var procs: [PcalProcess]

  override var kind: String { "Multiprocess" }

  init(
    _ base: PcalBase, name: String, decls: [PcalVarDecl], defs: PcalExpr, prcds: [PcalProcedure],
    procs: [PcalProcess]
  ) {
    self.name = name
    self.decls = decls
    self.defs = defs
    self.prcds = prcds
    self.procs = procs
    super.init(base)
  }
}

final class PcalProcedure: PcalNode {
  var name: String
  var minusLabels: [String]
  var plusLabels: [String]
  var proceduresCalled: [String]
  var params: [PcalPVarDecl]
  var decls: [PcalPVarDecl]
  var body: [PcalStmt]

  override var kind: String { "Procedure" }

  init(
    _ base: PcalBase, name: String, minusLabels: [String], plusLabels: [String],
    proceduresCalled: [String], params: [PcalPVarDecl], decls: [PcalPVarDecl], body: [PcalStmt]
  ) {
    self.name = name
    self.minusLabels = minusLabels
    self.plusLabels = plusLabels
    self.proceduresCalled = proceduresCalled
    self.params = params
    self.decls = decls
    self.body = body
    super.init(base)
  }
}

final class PcalProcess: PcalNode {
  var name: String
  var fairness: Int
  var minusLabels: [String]
  var plusLabels: [String]
  var proceduresCalled: [String]
  var isEq: Bool
  var id: PcalExpr
  var decls: [PcalVarDecl]
  var body: [PcalStmt]

  override var kind: String { "Process" }

  init(
    _ base: PcalBase, name: String, fairness: Int, minusLabels: [String], plusLabels: [String],
    proceduresCalled: [String], isEq: Bool, id: PcalExpr, decls: [PcalVarDecl], body: [PcalStmt]
  ) {
    self.name = name
    self.fairness = fairness
    self.minusLabels = minusLabels
    self.plusLabels = plusLabels
    self.proceduresCalled = proceduresCalled
    self.isEq = isEq
    self.id = id
    self.decls = decls
    self.body = body
    super.init(base)
  }
}

final class PcalVarDecl: PcalNode {
  var `var`: String
  var isEq: Bool
  var val: PcalExpr

  override var kind: String { "VarDecl" }

  init(_ base: PcalBase, `var`: String, isEq: Bool, val: PcalExpr) {
    self.`var` = `var`
    self.isEq = isEq
    self.val = val
    super.init(base)
  }
}

final class PcalPVarDecl: PcalNode {
  var `var`: String
  var val: PcalExpr

  override var kind: String { "PVarDecl" }

  init(_ base: PcalBase, `var`: String, val: PcalExpr) {
    self.`var` = `var`
    self.val = val
    super.init(base)
  }
}

final class PcalLabeledStmt: PcalStmt {
  var label: String
  var stmts: [PcalStmt]

  override var kind: String { "LabeledStmt" }

  init(_ base: PcalBase, label: String, stmts: [PcalStmt]) {
    self.label = label
    self.stmts = stmts
    super.init(base)
  }
}

final class PcalWhile: PcalStmt {
  var test: PcalExpr
  var unlabDo: [PcalStmt]
  var labDo: [PcalLabeledStmt]

  override var kind: String { "While" }

  init(_ base: PcalBase, test: PcalExpr, unlabDo: [PcalStmt], labDo: [PcalLabeledStmt]) {
    self.test = test
    self.unlabDo = unlabDo
    self.labDo = labDo
    super.init(base)
  }
}

final class PcalAssign: PcalStmt {
  var ass: [PcalSingleAssign]

  override var kind: String { "Assign" }

  init(_ base: PcalBase, ass: [PcalSingleAssign]) {
    self.ass = ass
    super.init(base)
  }
}

final class PcalSingleAssign: PcalNode {
  var lhs: PcalLhs
  var rhs: PcalExpr

  override var kind: String { "SingleAssign" }

  init(_ base: PcalBase, lhs: PcalLhs, rhs: PcalExpr) {
    self.lhs = lhs
    self.rhs = rhs
    super.init(base)
  }
}

final class PcalLhs: PcalNode {
  var `var`: String
  var sub: PcalExpr

  override var kind: String { "Lhs" }

  init(_ base: PcalBase, `var`: String, sub: PcalExpr) {
    self.`var` = `var`
    self.sub = sub
    super.init(base)
  }
}

final class PcalIf: PcalStmt {
  var test: PcalExpr
  var Then: [PcalStmt]
  var Else: [PcalStmt]

  override var kind: String { "If" }

  init(_ base: PcalBase, test: PcalExpr, Then: [PcalStmt], Else: [PcalStmt]) {
    self.test = test
    self.Then = Then
    self.Else = Else
    super.init(base)
  }
}

final class PcalEither: PcalStmt {
  var ors: [[PcalStmt]]

  override var kind: String { "Either" }

  init(_ base: PcalBase, ors: [[PcalStmt]]) {
    self.ors = ors
    super.init(base)
  }
}

final class PcalWith: PcalStmt {
  var `var`: String
  var isEq: Bool
  var exp: PcalExpr
  var Do: [PcalStmt]

  override var kind: String { "With" }

  init(_ base: PcalBase, `var`: String, isEq: Bool, exp: PcalExpr, Do: [PcalStmt]) {
    self.`var` = `var`
    self.isEq = isEq
    self.exp = exp
    self.Do = Do
    super.init(base)
  }
}

final class PcalWhen: PcalStmt {
  var exp: PcalExpr

  override var kind: String { "When" }

  init(_ base: PcalBase, exp: PcalExpr) {
    self.exp = exp
    super.init(base)
  }
}

final class PcalPrintS: PcalStmt {
  var exp: PcalExpr

  override var kind: String { "PrintS" }

  init(_ base: PcalBase, exp: PcalExpr) {
    self.exp = exp
    super.init(base)
  }
}

final class PcalAssert: PcalStmt {
  var exp: PcalExpr

  override var kind: String { "Assert" }

  init(_ base: PcalBase, exp: PcalExpr) {
    self.exp = exp
    super.init(base)
  }
}

final class PcalSkip: PcalStmt {

  override var kind: String { "Skip" }
}

final class PcalLabelIf: PcalStmt {
  var test: PcalExpr
  var unlabThen: [PcalStmt]
  var labThen: [PcalLabeledStmt]
  var unlabElse: [PcalStmt]
  var labElse: [PcalLabeledStmt]

  override var kind: String { "LabelIf" }

  init(
    _ base: PcalBase, test: PcalExpr, unlabThen: [PcalStmt], labThen: [PcalLabeledStmt],
    unlabElse: [PcalStmt], labElse: [PcalLabeledStmt]
  ) {
    self.test = test
    self.unlabThen = unlabThen
    self.labThen = labThen
    self.unlabElse = unlabElse
    self.labElse = labElse
    super.init(base)
  }
}

final class PcalLabelEither: PcalStmt {
  var clauses: [PcalClause]

  override var kind: String { "LabelEither" }

  init(_ base: PcalBase, clauses: [PcalClause]) {
    self.clauses = clauses
    super.init(base)
  }
}

final class PcalClause: PcalNode {
  var unlabOr: [PcalStmt]
  var labOr: [PcalLabeledStmt]

  override var kind: String { "Clause" }

  init(_ base: PcalBase, unlabOr: [PcalStmt], labOr: [PcalLabeledStmt]) {
    self.unlabOr = unlabOr
    self.labOr = labOr
    super.init(base)
  }
}

final class PcalCall: PcalStmt {
  var returnTo: String
  var to: String
  var args: [PcalExpr]

  override var kind: String { "Call" }

  init(_ base: PcalBase, returnTo: String, to: String, args: [PcalExpr]) {
    self.returnTo = returnTo
    self.to = to
    self.args = args
    super.init(base)
  }
}

final class PcalReturn: PcalStmt {
  var from: String?

  override var kind: String { "Return" }

  init(_ base: PcalBase, from: String?) {
    self.from = from
    super.init(base)
  }
}

final class PcalCallReturn: PcalStmt {
  var from: String?
  var to: String
  var args: [PcalExpr]

  override var kind: String { "CallReturn" }

  init(_ base: PcalBase, from: String?, to: String, args: [PcalExpr]) {
    self.from = from
    self.to = to
    self.args = args
    super.init(base)
  }
}

final class PcalCallGoto: PcalStmt {
  var after: String
  var to: String
  var args: [PcalExpr]

  override var kind: String { "CallGoto" }

  init(_ base: PcalBase, after: String, to: String, args: [PcalExpr]) {
    self.after = after
    self.to = to
    self.args = args
    super.init(base)
  }
}

final class PcalGoto: PcalStmt {
  var to: String

  override var kind: String { "Goto" }

  init(_ base: PcalBase, to: String) {
    self.to = to
    super.init(base)
  }
}

final class PcalMacro: PcalNode {
  var name: String
  var params: [String]
  var body: [PcalStmt]

  override var kind: String { "Macro" }

  init(_ base: PcalBase, name: String, params: [String], body: [PcalStmt]) {
    self.name = name
    self.params = params
    self.body = body
    super.init(base)
  }
}

final class PcalMacroCall: PcalStmt {
  var name: String
  var args: [PcalExpr]

  override var kind: String { "MacroCall" }

  init(_ base: PcalBase, name: String, args: [PcalExpr]) {
    self.name = name
    self.args = args
    super.init(base)
  }
}
