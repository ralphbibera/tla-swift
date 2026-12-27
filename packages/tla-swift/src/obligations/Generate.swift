import Foundation

struct LineRange {
  var start: Int
  var end: Int
}

struct ProofSummary {
  var total: Int = 0
  var absent: [Locus] = []
  var omitted: [Locus] = []
}

struct TheoremSummary {
  var total: Int = 0
  var absent: [Locus] = []
  var omitted: [Locus] = []
  var location: Locus?
}

struct ModuleSummary {
  var total: Int = 0
  var absent: [Locus] = []
  var omitted: [Locus] = []
  var theorems: [TheoremSummary] = []
}

private func isAnonymous(_ step: StepNumber?) -> Bool {
  if case .named(_, _, let isAnonymous) = step { return isAnonymous }
  return false
}

private func getAssumedFacts(_ offset: Int, _ sequent: Sequent) -> [Expr] {
  var facts: [Expr] = []
  for (index, hyp) in sequent.context.enumerated() {
    if case .fact(let expression, let visibility, _, _) = hyp.kind, visibility == .visible {
      facts.append(unsafeShiftExpr(offset + sequent.context.count - 1 - index, expression))
    }
  }
  return facts
}

func getStepDefinition(_ step: Step, _ body: Expr, _ time: ObligationTime) -> Hyp {
  guard let number = step.step else { obligationFail("tlapm bug") }
  return getDefinitionHyp(
    Defn(kind: .operator(getStepName(number), body, false), location: step.location),
    .proof(time), .visible, true, step.location)
}

func getDefineHyp(_ definition: Defn) -> Hyp {
  var hyp = getLocalDefn(definition)
  hyp.location = definition.location
  return hyp
}

enum AssertionStep {
  case assert(Step)
  case suffices(Step)

  var step: Step {
    switch self {
    case .assert(let step), .suffices(let step): return step
    }
  }

  var isSuffices: Bool {
    if case .suffices = self { return true }
    return false
  }

  var sequent: Sequent {
    switch step.kind {
    case .assert(let sequent, _), .suffices(let sequent, _): return sequent
    default: obligationFail("not an assertion")
    }
  }

  var proof: Proof {
    switch step.kind {
    case .assert(_, let proof), .suffices(_, let proof): return proof
    default: obligationFail("not an assertion")
    }
  }
}

struct ProvedAssertion {
  var context: [Hyp]
  var active: Expr
  var time: ObligationTime
}

func proveAssertion(_ context: [Hyp], _ step: AssertionStep, _ time: ObligationTime)
  -> ProvedAssertion
{
  let assertion = step.step
  let sequent = step.sequent
  let visibility: ObligationVisibility = isAnonymous(assertion.step) ? .visible : .hidden
  let hyps = sequent.context.map { hyp -> Hyp in
    if case .fact(let expression, _, let factTime, let useLocation) = hyp.kind {
      return Hyp(
        kind: .fact(
          expression: expression, visibility: visibility, time: factTime,
          useLocation: useLocation), location: hyp.location)
    }
    return hyp
  }
  let body = Expr(
    .list(.refs, getAssumedFacts(2, sequent)), location: assertion.location)
  let scopeTime = getScopeTime(context, sequent.context, time)
  var newContext = context
  newContext.append(contentsOf: hyps)
  newContext.append(getFact(Expr(.internal(.true), location: assertion.location), .hidden, time, assertion.location))
  newContext.append(getStepDefinition(assertion, body, scopeTime))
  newContext.append(
    getFact(
      Expr(.ix(1), location: assertion.location), .hidden, scopeTime, assertion.location))
  return ProvedAssertion(
    context: newContext, active: unsafeShiftExpr(3, sequent.active), time: scopeTime)
}

private func getAssertionFact(_ step: AssertionStep, _ time: ObligationTime) -> Hyp {
  let visibility: ObligationVisibility =
    step.isSuffices || isAnonymous(step.step.step) ? .visible : .hidden
  return getFact(
    Expr(.ix(1), location: step.step.location), visibility, time, step.step.location)
}

struct UsedAssertion {
  var context: [Hyp]
  var active: Expr
}

func useAssertion(
  _ context: [Hyp], _ goal: Expr, _ step: AssertionStep, _ time: ObligationTime
) -> UsedAssertion {
  var newContext = context
  let sequent = step.sequent
  newContext.append(
    getStepDefinition(
      step.step, Expr(exprifySequent(sequent), location: step.step.location), time))
  newContext.append(getAssertionFact(step, time))
  return UsedAssertion(context: newContext, active: unsafeShiftExpr(2, goal))
}

private func getFactTime(_ context: [Hyp], _ fact: Expr, _ time: ObligationTime) -> ObligationTime {
  guard case .ix(let index) = fact.kind else { return time }
  let position = context.count - index
  guard position >= 0, position < context.count else { return time }
  let hyp = context[position]
  switch hyp.kind {
  case .fact(_, _, let factTime, _):
    return factTime
  case .defn(_, .proof(let defTime), _, _, _):
    return defTime
  default:
    return time
  }
}

private func setDefinitions(
  _ context: [Hyp], _ defs: [UseDef], _ visibility: ObligationVisibility
) -> [Hyp] {
  var result = context
  for definition in defs {
    guard case .dx(let offset) = definition.kind else {
      obligationFail("Unknown definition")
    }
    let index = result.count - offset
    if index < 0 || index >= result.count { continue }
    let hyp = result[index]
    guard case .defn(let def, let whereDefined, let oldVisibility, let isLocal, let isConst) =
      hyp.kind else {
      obligationFail("Indicated point is not a definition")
    }
    if oldVisibility == visibility { continue }
    result[index] = Hyp(
      kind: .defn(
        definition: def, whereDefined: whereDefined, visibility: visibility, isLocal: isLocal,
        isConstnessUnset: isConst), location: hyp.location)
  }
  return result
}

private func isDomainMatch(_ fact: Expr, _ domain: Expr) -> Bool {
  guard isBuiltinApply(fact, .mem), case .apply(_, let args) = fact.kind,
    args.count >= 2, case .ix(let index) = args[0].kind, index == 0
  else { return false }
  return unsafeIsEqualExpr(domain, args[1])
}

private func hideExpression(_ context: [Hyp], _ fact: Expr, _ onWarning: Warn) -> [Hyp] {
  var isFound = false
  var current = fact
  var result = context
  for index in stride(from: context.count - 1, through: 0, by: -1) {
    current = unsafeShiftExpr(-1, current)
    let hyp = context[index]
    if case .fact(let expression, let visibility, let factTime, let useLocation) = hyp.kind {
      if unsafeIsEqualExpr(expression, current) {
        isFound = true
        if visibility == .hidden { continue }
        result[index] = Hyp(
          kind: .fact(
            expression: expression, visibility: .hidden, time: factTime,
            useLocation: useLocation), location: hyp.location)
        continue
      }
    }
    if case .fresh(let name, let shape, let level, let domain, let domainVisibility) = hyp.kind,
      let domain, isDomainMatch(current, domain)
    {
      isFound = true
      if domainVisibility == .hidden { continue }
      result[index] = Hyp(
        kind: .fresh(
          name: name, shape: shape, level: level, domain: domain,
          domainVisibility: .hidden), location: hyp.location)
    }
  }
  if !isFound {
    let message = "This expression does not appear in the context and cannot be hidden."
    onWarning(getErrorNote(fact.location, message + "\n"))
    obligationFail(message)
  }
  return result
}

func hideStep(_ context: [Hyp], _ usable: Usable, _ onWarning: Warn) -> [Hyp] {
  usable.facts.reversed().reduce(setDefinitions(context, usable.defs, .hidden)) { current, fact in
    hideExpression(current, fact, onWarning)
  }
}

func hideModule(_ context: [Hyp], _ usable: Usable, _ onWarning: Warn) -> [Hyp] {
  var current = setDefinitions(context, usable.defs, .hidden)
  for fact in usable.facts { current = hideExpression(current, fact, onWarning) }
  return current
}

private func addSummary(_ summary: inout ProofSummary, _ next: ProofSummary) {
  summary.total += next.total
  summary.absent.append(contentsOf: next.absent)
  summary.omitted.append(contentsOf: next.omitted)
}

private func addSummary(_ summary: inout ModuleSummary, _ next: ProofSummary) {
  summary.total += next.total
  summary.absent.append(contentsOf: next.absent)
  summary.omitted.append(contentsOf: next.omitted)
}

private struct GeneratedStep {
  var sequent: Sequent
  var step: Step
  var time: ObligationTime
}

private func copyProof(_ proof: Proof, kind: ProofKind? = nil) -> Proof {
  let copy = Proof(
    kind ?? proof.kind,
    props: ProofProps(
      location: proof.location, step: proof.step, obligation: proof.obligation,
      method: proof.method, useLocation: proof.useLocation,
      isSuppressed: proof.isSuppressed, isEnabledAxiomsSound: proof.isEnabledAxiomsSound))
  return copy
}

private func copyStep(_ step: Step, kind: StepKind? = nil) -> Step {
  Step(
    kind ?? step.kind,
    props: ProofProps(
      location: step.location, step: step.step, obligation: step.obligation,
      method: step.method, useLocation: step.useLocation, isSuppressed: step.isSuppressed,
      isEnabledAxiomsSound: step.isEnabledAxiomsSound))
}

private func assertionStep(_ step: Step) -> AssertionStep? {
  switch step.kind {
  case .assert: return .assert(step)
  case .suffices: return .suffices(step)
  default: return nil
  }
}

final class ObligationGenerator {
  let inputFiles: Set<String>
  let lines: LineRange
  let onWarning: Warn
  let keepSequent: (Sequent, ObligationKind) -> Sequent?

  init(
    inputFiles: Set<String>, lines: LineRange, onWarning: @escaping Warn,
    keepSequent: @escaping (Sequent, ObligationKind) -> Sequent?
  ) {
    self.inputFiles = inputFiles
    self.lines = lines
    self.onWarning = onWarning
    self.keepSequent = keepSequent
  }

  private func obligate(
    _ sequent: Sequent,
    _ from: (location: Locus?, method: OldMethod?, isEnabledAxiomsSound: Bool?),
    _ kind: ObligationKind,
    _ summary: inout ProofSummary?
  ) -> Obligation? {
    let location = from.location
    let isKept: Bool
    if case .omitted = kind {
      isKept = false
    } else if let location {
      isKept = !(location.startLine < lines.start || location.endLine > lines.end)
    } else {
      isKept = true
    }
    let kept = isKept ? keepSequent(sequent, kind) : nil
    if isKept && kept == nil { return nil }
    if summary != nil {
      summary!.total += 1
      if case .omitted(let omission) = kind, let location {
        if omission == .implicit { summary!.absent.append(location) }
        if omission == .explicit { summary!.omitted.append(location) }
      }
    }
    guard let kept else { return .skipped }
    return .selected(
      SelectedObligation(
        sequent: kept, location: location, kind: kind, method: from.method,
        isEnabledAxiomsSound: from.isEnabledAxiomsSound))
  }

  func generate(_ sequent: Sequent, _ proof: Proof, _ time: ObligationTime, _ summary: inout ProofSummary?)
    -> Proof
  {
    let location = proof.location
    guard let location, inputFiles.contains(location.file),
      location.endLine >= lines.start, location.startLine <= lines.end
    else { return proof }
    func fromProof(_ proof: Proof) -> (location: Locus?, method: OldMethod?, isEnabledAxiomsSound: Bool?) {
      (proof.location, proof.method, proof.isEnabledAxiomsSound)
    }
    switch proof.kind {
    case .obvious:
      let copy = copyProof(proof)
      copy.obligation = obligate(sequent, fromProof(proof), .main, &summary)
      return copy
    case .omitted(let omission):
      let copy = copyProof(proof)
      copy.obligation = obligate(sequent, fromProof(proof), .omitted(omission), &summary)
      return copy
    case .error(let message):
      let copy = copyProof(proof)
      copy.obligation = obligate(sequent, fromProof(proof), .error(message), &summary)
      return copy
    case .by:
      obligationFail("Proof.Gen.generate")
    case .steps(let steps, let qed):
      let (inner, generatedSteps) = mapAccumulate(
        (sequent: sequent, time: time), steps
      ) { state, step in
        let next = generateStep(state.sequent, step, state.time, &summary)
        return ((sequent: next.sequent, time: next.time), next.step)
      }
      let qedProof = generate(inner.sequent, qed.proof, inner.time, &summary)
      var newQed = qed
      newQed.proof = qedProof
      let copy = copyProof(proof)
      copy.kind = .steps(steps: generatedSteps, qed: newQed)
      return copy
    }
  }

  private func generateStep(
    _ sequent: Sequent, _ step: Step, _ time: ObligationTime, _ summary: inout ProofSummary?
  ) -> GeneratedStep {
    switch step.kind {
    case .forget(let count):
      let total = sequent.context.count
      let context = sequent.context.enumerated().map { index, hyp -> Hyp in
        if case .fact(let expression, let visibility, let factTime, let useLocation) = hyp.kind,
          visibility == .visible, count + index < total
        {
          return Hyp(
            kind: .fact(
              expression: expression, visibility: .hidden, time: factTime,
              useLocation: useLocation), location: hyp.location)
        }
        return hyp
      }
      return GeneratedStep(
        sequent: Sequent(context: context, active: sequent.active), step: step, time: time)
    case .use(let usable, let isOnly):
      _ = isOnly
      if usable.defs.isEmpty && usable.facts.count == 1 {
        let fact = usable.facts[0]
        let obligation = obligate(
          Sequent(context: sequent.context, active: fact),
          (step.location, step.method, step.isEnabledAxiomsSound),
          .support, &summary)
        var hyp = getFact(
          fact, .visible, getFactTime(sequent.context, fact, time), fact.location)
        hyp.kind = .fact(
          expression: fact, visibility: .visible,
          time: getFactTime(sequent.context, fact, time),
          useLocation: step.useLocation)
        var newStep = copyStep(step)
        newStep.obligation = obligation
        return GeneratedStep(
          sequent: Sequent(
            context: sequent.context + [hyp], active: unsafeShiftExpr(1, sequent.active)),
          step: newStep, time: time)
      }
      if !usable.facts.isEmpty {
        obligationFail("Proof.Gen.gen_step: USE with facts and definitions")
      }
      let context = setDefinitions(sequent.context, usable.defs, .visible)
      return GeneratedStep(
        sequent: Sequent(context: context, active: sequent.active), step: step, time: time)
    case .hide(let usable):
      let context = hideStep(sequent.context, usable, onWarning)
      return GeneratedStep(
        sequent: Sequent(context: context, active: sequent.active), step: step, time: time)
    case .define(let definitions):
      return GeneratedStep(
        sequent: Sequent(
          context: sequent.context + definitions.map(getDefineHyp),
          active: unsafeShiftExpr(definitions.count, sequent.active)),
        step: step, time: time)
    case .assert:
      guard let assertion = assertionStep(step) else { obligationFail("not an assertion") }
      let inner = proveAssertion(sequent.context, assertion, time)
      let proof = generate(
        Sequent(context: inner.context, active: inner.active), assertion.proof, inner.time,
        &summary)
      let generated = copyStep(step)
      generated.kind = .assert(sequent: assertion.sequent, proof: proof)
      let used = useAssertion(sequent.context, sequent.active, assertion, time)
      return GeneratedStep(
        sequent: Sequent(context: used.context, active: used.active), step: generated, time: time)
    case .suffices:
      guard let assertion = assertionStep(step) else { obligationFail("not an assertion") }
      let used = useAssertion(sequent.context, sequent.active, assertion, time)
      let proof = generate(
        Sequent(context: used.context, active: used.active), assertion.proof, time, &summary)
      let generated = copyStep(step)
      generated.kind = .suffices(sequent: assertion.sequent, proof: proof)
      let next = proveAssertion(sequent.context, assertion, time)
      return GeneratedStep(
        sequent: Sequent(context: next.context, active: next.active), step: generated,
        time: next.time)
    default:
      obligationFail("Proof.Gen.gen_step")
    }
  }

  private func mutateOne(
    _ context: [Hyp], _ usable: Usable, _ location: Locus?, _ obligations: inout [Obligation]
  ) -> [Hyp] {
    let step = StepNumber.unnamed(level: 0, id: 0)
    var noSummary: ProofSummary? = nil
    let generated = generateStep(
      Sequent(context: context, active: Expr(.at(false), location: location)),
      Step(
        .use(usable: usable, isOnly: false),
        props: ProofProps(location: location, step: step, useLocation: location)),
      .always, &noSummary)
    if let obligation = generated.step.obligation { obligations.append(obligation) }
    return generated.sequent.context
  }

  private func mutate(
    _ context: [Hyp], _ mode: MutationMode, _ usable: Usable, _ location: Locus?,
    _ obligations: inout [Obligation]
  ) -> [Hyp] {
    if mode == .hide { return hideModule(context, usable, onWarning) }
    var current =
      usable.defs.isEmpty
      ? context : mutateOne(context, Usable(facts: [], defs: usable.defs), location, &obligations)
    for index in usable.facts.indices {
      let facts = [unsafeShiftExpr(index, usable.facts[index])]
      current = mutateOne(
        current, Usable(facts: facts, defs: []), location, &obligations)
    }
    return current
  }

  private func collect(_ proof: Proof, _ obligations: inout [Obligation]) {
    if case .steps(let steps, let qed) = proof.kind {
      collect(qed.proof, &obligations)
      for step in steps {
        if case .use = step.kind, let obligation = step.obligation,
          step.isSuppressed != true
        {
          obligations.append(obligation)
        }
        switch step.kind {
        case .assert(_, let proof), .suffices(_, let proof), .pcase(_, let proof),
          .pick(_, _, let proof):
          collect(proof, &obligations)
        default:
          break
        }
      }
      return
    }
    if let obligation = proof.obligation, proof.isSuppressed != true {
      obligations.append(obligation)
    }
  }

  func generateModule(_ context: [Hyp], _ module: Mule, _ obligations: inout [Obligation])
    -> ModuleSummary
  {
    var summary = ModuleSummary()
    var current = context
    for unit in module.body {
      switch unit.kind {
      case .theorem(let name, let sequent, _, let proof):
        let binding = bindTheoremName(name, sequent, unit.location)
        current.append(contentsOf: binding.hyps)
        let innerContext: [Hyp]
        if case .omitted = proof.kind {
          innerContext = binding.sequent.context
        } else {
          innerContext = current + binding.sequent.context
        }
        var theoremProof: ProofSummary? = ProofSummary()
        let generated = generate(
          Sequent(context: innerContext, active: binding.sequent.active), proof,
          getScopeTime([], innerContext, .always), &theoremProof)
        collect(generated, &obligations)
        let proofSummary = theoremProof ?? ProofSummary()
        let theorem = TheoremSummary(
          total: proofSummary.total, absent: proofSummary.absent,
          omitted: proofSummary.omitted, location: unit.location)
        summary.theorems.append(theorem)
        addSummary(&summary, proofSummary)
        let fact: Expr
        if let name {
          _ = name
          fact = Expr(.ix(1), location: unit.location)
        } else {
          fact = Expr(exprifySequent(sequent), location: unit.location)
        }
        current.append(getFact(fact, .hidden, .always, unit.location))
      case .submod(let submodule):
        let next = generateModule(current, submodule, &obligations)
        let proofSummary = ProofSummary(
          total: next.total, absent: next.absent, omitted: next.omitted)
        addSummary(&summary, proofSummary)
      case .mutate(let mode, let usable):
        current = mutate(current, mode, usable, unit.location, &obligations)
      default:
        current.append(contentsOf: getUnitHyps(unit))
      }
    }
    return summary
  }
}

func createGenerator(
  _ inputFiles: Set<String>, _ lines: LineRange, _ onWarning: @escaping Warn,
  _ keepSequent: @escaping (Sequent, ObligationKind) -> Sequent?
) -> ObligationGenerator {
  ObligationGenerator(
    inputFiles: inputFiles, lines: lines, onWarning: onWarning, keepSequent: keepSequent)
}

func proveAssertion(
  _ context: [Hyp], _ step: Step, _ time: ObligationTime
) throws -> ProvedAssertion {
  guard let assertion = assertionStep(step) else { throw TlaProofError("not an assertion") }
  return proveAssertion(context, assertion, time)
}

func useAssertion(
  _ context: [Hyp], _ goal: Expr, _ step: Step, _ time: ObligationTime
) throws -> UsedAssertion {
  guard let assertion = assertionStep(step) else { throw TlaProofError("not an assertion") }
  return useAssertion(context, goal, assertion, time)
}
