/// tla-ts src/obligations/proof.ts, the types

enum StepNumber {
  case named(level: Int, label: String, isAnonymous: Bool)
  case unnamed(level: Int, id: Int)
}

enum UseDefCore {
  case dvar(name: String)
  case dx(index: Int)
}

struct UseDef {
  var core: UseDefCore
  var location: Locus?
}

struct Usable {
  var facts: [Expr]
  var defs: [UseDef]
}

enum Omission: String {
  case implicit = "Implicit"
  case explicit = "Explicit"
  case elsewhere = "Elsewhere"
}

enum ObligationKind {
  case main
  case support
  case error(message: String)
  case omitted(Omission)
}

/// `Obligation` is `SelectedObligation | "Skipped"`
enum Obligation {
  case selected(SelectedObligation)
  case skipped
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
  var isSuppressed = false
  var isEnabledAxiomsSound: Bool?
}

enum ObligationProofCore {
  case obvious
  case omitted(Omission)
  case by(Usable, isOnly: Bool)
  case steps([ObligationStep], qed: QedStep)
  case error(message: String)
}

/// `Proof` of proof.ts. The syntax tree has its own Proof.
final class ObligationProof {
  let core: ObligationProofCore
  let props: ProofProps

  init(_ core: ObligationProofCore, _ props: ProofProps = ProofProps()) {
    self.core = core
    self.props = props
  }
}

final class QedStep {
  let proof: ObligationProof
  let props: ProofProps

  init(_ proof: ObligationProof, _ props: ProofProps = ProofProps()) {
    self.proof = proof
    self.props = props
  }
}

enum ObligationStepCore {
  case hide(Usable)
  case define([Defn])
  case assert(Sequent, proof: ObligationProof)
  case suffices(Sequent, proof: ObligationProof)
  case pcase(Expr, proof: ObligationProof)
  case pick([ProofBound], Expr, proof: ObligationProof)
  case use(Usable, isOnly: Bool)
  case have(Expr)
  case take([ProofBound])
  case witness([Expr])
  case forget(count: Int)
}

/// `Step` of proof.ts
final class ObligationStep {
  let core: ObligationStepCore
  let props: ProofProps

  init(_ core: ObligationStepCore, _ props: ProofProps = ProofProps()) {
    self.core = core
    self.props = props
  }
}

final class Counter {
  var value: Int

  init(value: Int) { self.value = value }
}
