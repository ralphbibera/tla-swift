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
  var core: ExprCore
  let props: ExprProps

  init(_ core: ExprCore, _ props: ExprProps = ExprProps()) {
    self.core = core
    self.props = props
  }

  deinit {
    guard hasExprChildren(core) else { return }
    var exprs: [Expr] = []
    var defns: [Defn] = []
    var hyps: [Hyp] = []
    var sequents: [Sequent] = []
    detachExprChildren(&core, &exprs, &defns, &sequents)
    drainObligationAst(&exprs, &defns, &hyps, &sequents)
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
  var core: DefnCore
  let location: Locus?

  init(_ core: DefnCore, _ location: Locus? = nil) {
    self.core = core
    self.location = location
  }

  deinit {
    guard hasDefnChildren(core) else { return }
    var exprs: [Expr] = []
    var defns: [Defn] = []
    var hyps: [Hyp] = []
    var sequents: [Sequent] = []
    detachDefnChildren(&core, &exprs)
    drainObligationAst(&exprs, &defns, &hyps, &sequents)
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
  var core: HypCore
  let location: Locus?

  init(_ core: HypCore, _ location: Locus? = nil) {
    self.core = core
    self.location = location
  }

  deinit {
    guard hasHypChildren(core) else { return }
    var exprs: [Expr] = []
    var defns: [Defn] = []
    var hyps: [Hyp] = []
    var sequents: [Sequent] = []
    detachHypChildren(&core, &exprs, &defns)
    drainObligationAst(&exprs, &defns, &hyps, &sequents)
  }

  func with(_ core: HypCore) -> Hyp { Hyp(core, location) }
}

final class Sequent {
  var context: [Hyp]
  var active: Expr

  init(context: [Hyp], active: Expr) {
    self.context = context
    self.active = active
  }

  deinit {
    if context.isEmpty && !hasExprChildren(active.core) { return }
    var exprs: [Expr] = []
    var defns: [Defn] = []
    var hyps: [Hyp] = []
    var sequents: [Sequent] = []
    detachSequentChildren(&context, &active, &exprs, &hyps)
    drainObligationAst(&exprs, &defns, &hyps, &sequents)
  }
}

private func hasExprChildren(_ core: ExprCore) -> Bool {
  switch core {
  case .ix, .opaque, .internal, .string, .num, .at:
    return false
  default:
    return true
  }
}

private func hasDefnChildren(_ core: DefnCore) -> Bool {
  switch core {
  case .recursive:
    return false
  default:
    return true
  }
}

private func hasHypChildren(_ core: HypCore) -> Bool {
  switch core {
  case .flex:
    return false
  case .fresh(let fresh):
    return fresh.domain != nil
  case .defn, .fact:
    return true
  }
}

private func appendBoundChildren(_ bounds: [ProofBound], _ exprs: inout [Expr]) {
  for bound in bounds {
    if case .domain(let domain) = bound.domain { exprs.append(domain) }
  }
}

private func appendExprChildren(
  _ core: ExprCore, _ exprs: inout [Expr], _ defns: inout [Defn], _ sequents: inout [Sequent]
) {
  switch core {
  case .ix, .opaque, .internal, .string, .num, .at:
    break
  case .lambda(_, let body), .with(let body, _), .tquant(_, _, let body), .dot(let body, _),
    .parens(let body, _):
    exprs.append(body)
  case .sequent(let sequent):
    sequents.append(sequent)
  case .bang(let inner, let selectors):
    exprs.append(inner)
    for selector in selectors {
      switch selector {
      case .instance(let args), .label(_, let args):
        exprs.append(contentsOf: args)
      case .down, .number, .left, .right, .at:
        break
      }
    }
  case .apply(let op, let args), .fcnApp(let op, let args):
    exprs.append(op)
    exprs.append(contentsOf: args)
  case .ifThenElse(let cond, let cons, let alt):
    exprs.append(cond)
    exprs.append(cons)
    exprs.append(alt)
  case .list(_, let items), .setEnum(let items), .product(let items), .tuple(let items):
    exprs.append(contentsOf: items)
  case .letIn(let definitions, let body):
    defns.append(contentsOf: definitions)
    exprs.append(body)
  case .quant(_, let bounds, let body), .fcn(let bounds, let body):
    appendBoundChildren(bounds, &exprs)
    exprs.append(body)
  case .choose(_, let domain, let body):
    if let domain { exprs.append(domain) }
    exprs.append(body)
  case .setSt(_, let domain, let body), .arrow(let domain, let body),
    .sub(_, let domain, let body), .tsub(_, let domain, let body),
    .fair(_, let domain, let body):
    exprs.append(domain)
    exprs.append(body)
  case .setOf(let element, let bounds):
    exprs.append(element)
    appendBoundChildren(bounds, &exprs)
  case .rect(let fields), .record(let fields):
    for field in fields { exprs.append(field.value) }
  case .except(let fn, let specs):
    exprs.append(fn)
    for spec in specs {
      for point in spec.trail {
        if case .apply(let index) = point { exprs.append(index) }
      }
      exprs.append(spec.value)
    }
  case .caseOf(let arms, let other):
    for arm in arms {
      exprs.append(arm.condition)
      exprs.append(arm.body)
    }
    if let other { exprs.append(other) }
  }
}

private func appendDefnChildren(_ core: DefnCore, _ exprs: inout [Expr]) {
  switch core {
  case .recursive:
    break
  case .operator(_, let body, _), .bpragma(_, let body, _):
    exprs.append(body)
  case .instance(_, let instance):
    for sub in instance.substitutions { exprs.append(sub.expression) }
  }
}

private func appendHypChildren(_ core: HypCore, _ exprs: inout [Expr], _ defns: inout [Defn]) {
  switch core {
  case .flex:
    break
  case .fresh(let fresh):
    if let domain = fresh.domain { exprs.append(domain) }
  case .defn(let defn):
    defns.append(defn.definition)
  case .fact(let fact):
    exprs.append(fact.expression)
  }
}

private func detachExprChildren(
  _ core: inout ExprCore, _ exprs: inout [Expr], _ defns: inout [Defn],
  _ sequents: inout [Sequent]
) {
  let old = core
  core = .at(isExcept: false)
  appendExprChildren(old, &exprs, &defns, &sequents)
}

private func detachDefnChildren(_ core: inout DefnCore, _ exprs: inout [Expr]) {
  let old = core
  core = .recursive(name: "", shape: 0)
  appendDefnChildren(old, &exprs)
}

private func detachHypChildren(
  _ core: inout HypCore, _ exprs: inout [Expr], _ defns: inout [Defn]
) {
  let old = core
  core = .flex(name: "")
  appendHypChildren(old, &exprs, &defns)
}

private func detachSequentChildren(
  _ context: inout [Hyp], _ active: inout Expr, _ exprs: inout [Expr], _ hyps: inout [Hyp]
) {
  let oldContext = context
  let oldActive = active
  context = []
  active = Expr(.at(isExcept: false))
  hyps.append(contentsOf: oldContext)
  exprs.append(oldActive)
}

private func drainObligationAst(
  _ exprs: inout [Expr], _ defns: inout [Defn], _ hyps: inout [Hyp],
  _ sequents: inout [Sequent]
) {
  while !exprs.isEmpty || !defns.isEmpty || !hyps.isEmpty || !sequents.isEmpty {
    if var current = exprs.popLast() {
      guard isKnownUniquelyReferenced(&current) else { continue }
      detachExprChildren(&current.core, &exprs, &defns, &sequents)
    } else if var current = defns.popLast() {
      guard isKnownUniquelyReferenced(&current) else { continue }
      detachDefnChildren(&current.core, &exprs)
    } else if var current = hyps.popLast() {
      guard isKnownUniquelyReferenced(&current) else { continue }
      detachHypChildren(&current.core, &exprs, &defns)
    } else if var current = sequents.popLast() {
      guard isKnownUniquelyReferenced(&current) else { continue }
      detachSequentChildren(&current.context, &current.active, &exprs, &hyps)
    }
  }
}

final class LevelInfo: Sendable {
  let level: Int
  let weights: [Bool]
  let params: Set<String>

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
