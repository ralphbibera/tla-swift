import Foundation

enum StepNumber {
  case named(level: Int, label: String, isAnonymous: Bool)
  case unnamed(level: Int, id: Int)
}

enum UseDefKind {
  case dvar(String)
  case dx(Int)
}

struct UseDef {
  var kind: UseDefKind
  var location: Locus?
}

struct Usable {
  var facts: [Expr]
  var defs: [UseDef]
}

enum ProofOmission: String {
  case implicit = "Implicit"
  case explicit = "Explicit"
  case elsewhere = "Elsewhere"
}

enum ObligationKind {
  case main
  case support
  case error(String)
  case omitted(ProofOmission)
}

enum Obligation {
  case skipped
  case selected(SelectedObligation)
}

struct SelectedObligation {
  var sequent: Sequent
  var location: Locus?
  var kind: ObligationKind
  var method: OldMethod?
  var isEnabledAxiomsSound: Bool?
}

struct ProofProps {
  var location: Locus?
  var step: StepNumber?
  var obligation: Obligation?
  var method: OldMethod?
  var useLocation: Locus?
  var isSuppressed: Bool?
  var isEnabledAxiomsSound: Bool?
}

enum ProofKind {
  case obvious
  case omitted(ProofOmission)
  case by(usable: Usable, isOnly: Bool)
  case steps(steps: [Step], qed: QedStep)
  case error(String)
}

final class Proof {
  var kind: ProofKind
  var location: Locus?
  var step: StepNumber?
  var obligation: Obligation?
  var method: OldMethod?
  var useLocation: Locus?
  var isSuppressed: Bool?
  var isEnabledAxiomsSound: Bool?

  init(_ kind: ProofKind, props: ProofProps = ProofProps()) {
    self.kind = kind
    self.location = props.location
    self.step = props.step
    self.obligation = props.obligation
    self.method = props.method
    self.useLocation = props.useLocation
    self.isSuppressed = props.isSuppressed
    self.isEnabledAxiomsSound = props.isEnabledAxiomsSound
  }
}

struct QedStep {
  var proof: Proof
  var location: Locus?
  var step: StepNumber?
  var method: OldMethod?
  var isSuppressed: Bool?
}

enum StepKind {
  case hide(usable: Usable)
  case define(definitions: [Defn])
  case assert(sequent: Sequent, proof: Proof)
  case suffices(sequent: Sequent, proof: Proof)
  case pcase(expression: Expr, proof: Proof)
  case pick(bounds: [ObligationBound], expression: Expr, proof: Proof)
  case use(usable: Usable, isOnly: Bool)
  case have(expression: Expr)
  case take(bounds: [ObligationBound])
  case witness(expressions: [Expr])
  case forget(count: Int)
}

final class Step {
  var kind: StepKind
  var location: Locus?
  var step: StepNumber?
  var obligation: Obligation?
  var method: OldMethod?
  var useLocation: Locus?
  var isSuppressed: Bool?
  var isEnabledAxiomsSound: Bool?

  init(_ kind: StepKind, props: ProofProps = ProofProps()) {
    self.kind = kind
    self.location = props.location
    self.step = props.step
    self.obligation = props.obligation
    self.method = props.method
    self.useLocation = props.useLocation
    self.isSuppressed = props.isSuppressed
    self.isEnabledAxiomsSound = props.isEnabledAxiomsSound
  }
}

func getStepName(_ step: StepNumber) -> String {
  switch step {
  case .named(let level, let label, _): return "<\(level)>\(label)"
  case .unnamed(let level, _): return "<\(level)>"
  }
}

final class Counter {
  var value: Int
  init(value: Int = 0) { self.value = value }
}

func getUnique(_ counter: Counter) -> Int {
  counter.value += 1
  return counter.value
}
