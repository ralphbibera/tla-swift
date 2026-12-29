/// tla-ts src/obligations/expression.ts, the types

struct Locus: Hashable {
  var file: String
  var startLine: Int
  var startColumn: Int
  var endLine: Int
  var endColumn: Int
}

struct ObligationWarning {
  enum Channel: String { case toolbox, toolboxOnly, stderr, stdout, error }

  var text: String
  var channel: Channel
  var locus: Locus?
}

typealias Warn = (_ warning: ObligationWarning) -> Void

enum ProofBuiltin: String, CaseIterable {
  case `true` = "TRUE"
  case `false` = "FALSE"
  case implies = "Implies"
  case equiv = "Equiv"
  case conj = "Conj"
  case disj = "Disj"
  case neg = "Neg"
  case eq = "Eq"
  case neq = "Neq"
  case string = "STRING"
  case boolean = "BOOLEAN"
  case subset = "SUBSET"
  case union = "UNION"
  case domain = "DOMAIN"
  case subseteq = "Subseteq"
  case mem = "Mem"
  case notmem = "Notmem"
  case setminus = "Setminus"
  case cap = "Cap"
  case cup = "Cup"
  case prime = "Prime"
  case strongPrime = "StrongPrime"
  case leadsto = "Leadsto"
  case enabled = "ENABLED"
  case unchanged = "UNCHANGED"
  case cdot = "Cdot"
  case actplus = "Actplus"
  case boxTrue = "BoxTrue"
  case boxFalse = "BoxFalse"
  case diamond = "Diamond"
  case nat = "Nat"
  case int = "Int"
  case real = "Real"
  case plus = "Plus"
  case minus = "Minus"
  case uminus = "Uminus"
  case times = "Times"
  case ratio = "Ratio"
  case quotient = "Quotient"
  case remainder = "Remainder"
  case exp = "Exp"
  case infinity = "Infinity"
  case lteq = "Lteq"
  case lt = "Lt"
  case gteq = "Gteq"
  case gt = "Gt"
  case divides = "Divides"
  case range = "Range"
  case seq = "Seq"
  case len = "Len"
  case bSeq = "BSeq"
  case cat = "Cat"
  case append = "Append"
  case head = "Head"
  case tail = "Tail"
  case subSeq = "SubSeq"
  case selectSeq = "SelectSeq"
  case oneArg = "OneArg"
  case extend = "Extend"
  case print = "Print"
  case printT = "PrintT"
  case assert = "Assert"
  case javaTime = "JavaTime"
  case tlcGet = "TLCGet"
  case tlcSet = "TLCSet"
  case permutations = "Permutations"
  case sortSeq = "SortSeq"
  case randomElement = "RandomElement"
  case `any` = "Any"
  case toString = "ToString"
  case unprimable = "Unprimable"
  case irregular = "Irregular"
}

typealias Shape = Int

enum ProofLevel: String {
  case constant = "Constant"
  case state = "State"
  case action = "Action"
  case temporal = "Temporal"
  case unknown = "Unknown"
}

enum BoundDomain {
  case noDomain
  case domain(Expr)
  case ditto
}

struct ProofBound {
  var name: String
  var level: ProofLevel
  var domain: BoundDomain
  var location: Locus?
}

enum ProofSelector {
  case down
  case number(Int)
  case left
  case right
  case at
  case instance(args: [Expr])
  case label(String, args: [Expr])
}

enum ExceptPoint {
  case dot(field: String)
  case apply(Expr)
}

struct ExceptSpec {
  var trail: [ExceptPoint]
  var value: Expr
}

struct ProofLabelIndex {
  var name: String
  var index: Int
}

enum ParenForm {
  case syntax
  case nlabel(label: String, names: [String], location: Locus?)
  case xlabel(label: String, indices: [ProofLabelIndex])
}

struct ProofParam {
  var name: String
  var shape: Shape
  var location: Locus?
}

struct ExprProps {
  var location: Locus?
  var isAtomic = false
}

enum Bullet: String {
  case and = "And"
  case or = "Or"
  case refs = "Refs"
}

enum ProofQuantifier: String {
  case forall = "Forall"
  case exists = "Exists"
}

enum Modal: String {
  case box = "Box"
  case dia = "Dia"
}

enum Fairness: String {
  case weak = "Weak"
  case strong = "Strong"
}

struct ProofCaseArm {
  var condition: Expr
  var body: Expr
}

struct ProofField {
  var name: String
  var value: Expr
}

enum ExprCore {
  case ix(Int)
  case opaque(String)
  case `internal`(ProofBuiltin)
  case lambda(params: [ProofParam], body: Expr)
  case sequent(Sequent)
  case bang(Expr, selectors: [ProofSelector])
  case apply(`operator`: Expr, args: [Expr])
  case with(Expr, method: OldMethod)
  case ifThenElse(condition: Expr, consequent: Expr, alternative: Expr)
  case list(Bullet, items: [Expr])
  case letIn(definitions: [Defn], body: Expr)
  case quant(ProofQuantifier, bounds: [ProofBound], body: Expr)
  case tquant(ProofQuantifier, names: [String], body: Expr)
  case choose(name: String, domain: Expr?, body: Expr)
  case setSt(name: String, domain: Expr, body: Expr)
  case setOf(element: Expr, bounds: [ProofBound])
  case setEnum([Expr])
  case product([Expr])
  case tuple([Expr])
  case fcn(bounds: [ProofBound], body: Expr)
  case fcnApp(function: Expr, args: [Expr])
  case arrow(domain: Expr, range: Expr)
  case rect([ProofField])
  case record([ProofField])
  case except(function: Expr, specs: [ExceptSpec])
  case dot(Expr, field: String)
  case sub(Modal, action: Expr, `subscript`: Expr)
  case tsub(Modal, action: Expr, `subscript`: Expr)
  case fair(Fairness, `subscript`: Expr, action: Expr)
  case caseOf(arms: [ProofCaseArm], other: Expr?)
  case string(String)
  case num(integer: String, fraction: String)
  case at(isExcept: Bool)
  case parens(Expr, form: ParenForm)
}

/// tla-ts compares expressions with ===, so an expression is a class.
final class Expr {
  let core: ExprCore
  let props: ExprProps

  init(_ core: ExprCore, _ props: ExprProps = ExprProps()) {
    self.core = core
    self.props = props
  }

  var location: Locus? { props.location }
  var isAtomic: Bool { props.isAtomic }

  /// `{ ...expression, field: value }`
  func with(_ core: ExprCore) -> Expr { Expr(core, props) }
}

struct ProofSubstitution {
  var name: String
  var expression: Expr
  var location: Locus?
}

struct InstanceDefinition {
  var args: [String]
  var module: String
  var substitutions: [ProofSubstitution]
  var location: Locus?
  var instanceLocation: Locus?
}

enum DefnCore {
  case recursive(name: String, shape: Shape)
  case `operator`(name: String, body: Expr, shouldBindSelf: Bool)
  case instance(name: String, InstanceDefinition)
  case bpragma(name: String, body: Expr, methods: [[PragmaSetting]])
}

final class Defn {
  let core: DefnCore
  let location: Locus?

  init(_ core: DefnCore, _ location: Locus? = nil) {
    self.core = core
    self.location = location
  }

  var name: String {
    switch core {
    case .recursive(let name, _), .operator(let name, _, _), .instance(let name, _),
      .bpragma(let name, _, _):
      return name
    }
  }

  func with(_ core: DefnCore) -> Defn { Defn(core, location) }
}

enum Visibility: String {
  case visible = "Visible"
  case hidden = "Hidden"
}

enum Time: String {
  case now = "Now"
  case always = "Always"
}

enum WhereDefined {
  case builtin
  case user
  case proof(time: Time)
}

struct FreshHyp {
  var name: String
  var shape: Shape
  var level: ProofLevel
  var domain: Expr?
  var domainVisibility: Visibility
}

struct DefnHyp {
  var definition: Defn
  var whereDefined: WhereDefined
  var visibility: Visibility
  var isLocal: Bool
  var isConstnessUnset = false
}

struct FactHyp {
  var expression: Expr
  var visibility: Visibility
  var time: Time
  var useLocation: Locus?
}

enum HypCore {
  case fresh(FreshHyp)
  case flex(name: String)
  case defn(DefnHyp)
  case fact(FactHyp)
}

final class Hyp {
  let core: HypCore
  let location: Locus?

  init(_ core: HypCore, _ location: Locus? = nil) {
    self.core = core
    self.location = location
  }

  func with(_ core: HypCore) -> Hyp { Hyp(core, location) }
}

final class Sequent {
  let context: [Hyp]
  let active: Expr

  init(context: [Hyp], active: Expr) {
    self.context = context
    self.active = active
  }
}

final class LevelInfo {
  var level: Int
  var weights: [Bool]
  var params: Set<String>

  init(level: Int, weights: [Bool], params: Set<String>) {
    self.level = level
    self.weights = weights
    self.params = params
  }
}

final class ProofScope {
  let hyp: Hyp
  let rest: ProofScope?
  let skip: ProofScope?
  let skipStep: Int
  let size: Int
  let name: String?
  let nextNamed: ProofScope?
  let namedCount: Int
  var nameMap: [String: ProofScope]?
  var hypLevel: LevelInfo?

  init(
    hyp: Hyp, rest: ProofScope?, skip: ProofScope?, skipStep: Int, size: Int, name: String?,
    nextNamed: ProofScope?, namedCount: Int
  ) {
    self.hyp = hyp
    self.rest = rest
    self.skip = skip
    self.skipStep = skipStep
    self.size = size
    self.name = name
    self.nextNamed = nextNamed
    self.namedCount = namedCount
  }
}
