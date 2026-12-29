/// tla-ts src/obligations/generate.ts
private func isAnonymous(_ step: StepNumber?) -> Bool {
  if case .named(_, _, let isAnonymous)? = step { return isAnonymous }
  return false
}

private func getAssumedFacts(_ offset: Int, _ sequent: Sequent) throws -> [Expr] {
  try sequent.context.enumerated().compactMap { index, hyp -> Expr? in
    guard case .fact(let fact) = hyp.core, fact.visibility == .visible else { return nil }
    return try shiftExpr(offset &+ sequent.context.count &- 1 &- index, fact.expression)
  }
}

func getStepDefinition(_ step: ObligationStep, _ body: Expr, _ time: Time) throws -> Hyp {
  guard let number = step.props.step else { throw TlapmBugError() }
  let definition = Defn(
    .operator(name: getStepName(number), body: body, shouldBindSelf: false), step.props.location
  )
  return getDefinitionHyp(definition, .proof(time: time), .visible, true, step.props.location)
}

func getDefineHyp(_ definition: Defn) -> Hyp {
  Hyp(getLocalDefn(definition).core, definition.location)
}

func proveAssertion(
  _ context: [Hyp], _ step: ObligationStep, _ time: Time
) throws -> (context: [Hyp], active: Expr, time: Time) {
  let sequent = try getAssertionSequent(step)
  let visibility: Visibility = isAnonymous(step.props.step) ? .visible : .hidden
  let hyps = sequent.context.map { hyp in
    guard case .fact(var fact) = hyp.core else { return hyp }
    fact.visibility = visibility
    return hyp.with(.fact(fact))
  }
  let props = ExprProps(location: step.props.location)
  let body = try placeAt(.list(.refs, items: getAssumedFacts(2, sequent)), props)
  let scopeTime = getScopeTime(context, sequent.context, time)
  var inner = context + hyps
  inner.append(getFact(getTrue(props), .hidden, time, step.props.location))
  inner.append(try getStepDefinition(step, body, scopeTime))
  inner.append(getFact(placeAt(.ix(1), props), .hidden, scopeTime, step.props.location))
  return (inner, try shiftExpr(3, sequent.active), scopeTime)
}

func getAssertionFact(_ step: ObligationStep, _ time: Time) -> Hyp {
  let isSuffices: Bool
  if case .suffices = step.core { isSuffices = true } else { isSuffices = false }
  let visibility: Visibility = isSuffices || isAnonymous(step.props.step) ? .visible : .hidden
  return getFact(
    placeAt(.ix(1), ExprProps(location: step.props.location)), visibility, time, step.props.location
  )
}

func useAssertion(_ context: [Hyp], _ goal: Expr, _ step: ObligationStep, _ time: Time) throws
  -> Sequent
{
  let body = try placeAt(
    exprifySequent(getAssertionSequent(step)), ExprProps(location: step.props.location))
  let definition = try getStepDefinition(step, body, time)
  return Sequent(
    context: context + [definition, getAssertionFact(step, time)], active: try shiftExpr(2, goal))
}

private func getFactTime(_ context: [Hyp], _ fact: Expr, _ time: Time) -> Time {
  guard case .ix(let offset) = fact.core else { return time }
  let index = context.count &- offset
  guard context.indices.contains(index) else { return time }
  switch context[index].core {
  case .fact(let hyp): return hyp.time
  case .defn(let hyp):
    if case .proof(let time) = hyp.whereDefined { return time }
    return time
  default: return time
  }
}

private func setDefinitions(_ context: [Hyp], _ defs: [UseDef], _ visibility: Visibility) throws
  -> [Hyp]
{
  var result = context
  for def in defs {
    switch def.core {
    case .dvar(let name):
      throw TlaProofError("Unknown definition \(name)")
    case .dx(let offset):
      let index = result.count &- offset
      guard result.indices.contains(index) else { continue }
      let hyp = result[index]
      guard case .defn(var definition) = hyp.core else {
        throw TlaProofError("Indicated point is not a definition")
      }
      if definition.visibility == visibility { continue }
      definition.visibility = visibility
      result[index] = hyp.with(.defn(definition))
    }
  }
  return result
}

private func isDomainMatch(_ fact: Expr, _ domain: Expr) throws -> Bool {
  guard isBuiltinApply(fact, .mem), case .apply(_, let args) = fact.core,
    let first = args.first, case .ix(0) = first.core, args.count > 1
  else { return false }
  return try isEqualExpr(domain, args[1])
}

private func hideExpression(_ context: [Hyp], _ fact: Expr, _ onWarning: Warn) throws -> [Hyp] {
  var isFound = false
  var current = fact
  var result = context
  for index in context.indices.reversed() {
    current = try shiftExpr(-1, current)
    let hyp = context[index]
    if case .fact(var inner) = hyp.core, try isEqualExpr(inner.expression, current) {
      isFound = true
      if inner.visibility == .hidden { continue }
      inner.visibility = .hidden
      result[index] = hyp.with(.fact(inner))
      continue
    }
    if case .fresh(var inner) = hyp.core, let domain = inner.domain,
      try isDomainMatch(current, domain)
    {
      isFound = true
      if inner.domainVisibility == .hidden { continue }
      inner.domainVisibility = .hidden
      result[index] = hyp.with(.fresh(inner))
    }
  }
  if !isFound {
    let message = "This expression does not appear in the context and cannot be hidden."
    onWarning(getErrorNote(fact.location, "\(message)\n"))
    throw TlaProofError(message, failure: "proof.Gen.set_expr")
  }
  return result
}

func hideStep(_ context: [Hyp], _ usable: Usable, _ onWarning: Warn) throws -> [Hyp] {
  try usable.facts.reversed().reduce(setDefinitions(context, usable.defs, .hidden)) {
    try hideExpression($0, $1, onWarning)
  }
}

func hideModule(_ context: [Hyp], _ usable: Usable, _ onWarning: Warn) throws -> [Hyp] {
  var current = try setDefinitions(context, usable.defs, .hidden)
  // Deviation from tlapm: HIDE adds no hypotheses, so shifting later facts can hide the wrong ones.
  for fact in usable.facts { current = try hideExpression(current, fact, onWarning) }
  return current
}

struct LineRange {
  var start: Int
  var end: Int
}

private final class ProofSummary {
  var total = 0
  var absent: [Locus] = []
  var omitted: [Locus] = []
}

private func addSummary(_ summary: ProofSummary, _ next: ProofSummary) {
  summary.total &+= next.total
  for locus in next.absent { summary.absent.append(locus) }
  for locus in next.omitted { summary.omitted.append(locus) }
}

struct TheoremSummary {
  var total: Int
  var absent: [Locus]
  var omitted: [Locus]
  var location: Locus?
}

struct ModuleSummary {
  var total: Int
  var absent: [Locus]
  var omitted: [Locus]
  var theorems: [TheoremSummary]
}

private struct GeneratedStep {
  var sequent: Sequent
  var step: ObligationStep
  var time: Time
}

func createGenerator(
  _ inputFiles: Set<String>, _ lines: LineRange, _ onWarning: @escaping Warn,
  _ keepSequent: @escaping (Sequent, ObligationKind) throws -> Sequent?
) -> ([Hyp], Mule, inout [Obligation]) throws -> ModuleSummary {
  Generator(inputFiles, lines, onWarning, keepSequent).generateModule
}

private final class Generator {
  private let inputFiles: Set<String>
  private let lines: LineRange
  private let onWarning: Warn
  private let keepSequent: (Sequent, ObligationKind) throws -> Sequent?

  init(
    _ inputFiles: Set<String>, _ lines: LineRange, _ onWarning: @escaping Warn,
    _ keepSequent: @escaping (Sequent, ObligationKind) throws -> Sequent?
  ) {
    self.inputFiles = inputFiles
    self.lines = lines
    self.onWarning = onWarning
    self.keepSequent = keepSequent
  }

  private func obligate(
    _ sequent: Sequent, _ from: ProofProps, _ kind: ObligationKind, _ summary: ProofSummary?
  ) throws -> Obligation? {
    let location = from.location
    let omission: Omission?
    if case .omitted(let value) = kind { omission = value } else { omission = nil }
    let isKept =
      omission == nil
      && !(location.map { $0.startLine < lines.start || $0.endLine > lines.end } ?? false)
    let kept = isKept ? try keepSequent(sequent, kind) : nil
    if isKept && kept == nil { return nil }
    if let summary {
      summary.total &+= 1
      if let location = from.location {
        if omission == .implicit { summary.absent.append(location) }
        if omission == .explicit { summary.omitted.append(location) }
      }
    }
    guard let kept else { return .skipped }
    return .selected(
      SelectedObligation(
        sequent: kept, location: location, kind: kind, method: from.method,
        isEnabledAxiomsSound: from.isEnabledAxiomsSound
      )
    )
  }

  private func generate(
    _ sequent: Sequent, _ proof: ObligationProof, _ time: Time, _ summary: ProofSummary?
  ) throws -> ObligationProof {
    guard let location = proof.props.location, inputFiles.contains(location.file),
      location.endLine >= lines.start, location.startLine <= lines.end
    else { return proof }
    var props = proof.props
    switch proof.core {
    case .obvious:
      props.obligation = try obligate(sequent, proof.props, .main, summary)
    case .omitted(let omission):
      props.obligation = try obligate(sequent, proof.props, .omitted(omission), summary)
    case .error(let message):
      props.obligation = try obligate(sequent, proof.props, .error(message: message), summary)
    case .by:
      throw TlaProofError("Proof.Gen.generate")
    case .steps(let original, let qed):
      let (inner, steps) = try mapAccumulate((sequent: sequent, time: time), original) {
        state, step in
        let next = try self.generateStep(state.sequent, step, state.time, summary)
        return ((sequent: next.sequent, time: next.time), next.step)
      }
      let qedProof = try generate(inner.sequent, qed.proof, inner.time, summary)
      return ObligationProof(.steps(steps, qed: QedStep(qedProof, qed.props)), props)
    }
    return ObligationProof(proof.core, props)
  }

  private func generateStep(
    _ sequent: Sequent, _ step: ObligationStep, _ time: Time, _ summary: ProofSummary?
  ) throws -> GeneratedStep {
    switch step.core {
    case .forget(let forgotten):
      let count = sequent.context.count
      let context = sequent.context.enumerated().map { index, hyp in
        guard case .fact(var fact) = hyp.core, fact.visibility == .visible,
          forgotten &+ index < count
        else { return hyp }
        fact.visibility = .hidden
        return hyp.with(.fact(fact))
      }
      return GeneratedStep(
        sequent: Sequent(context: context, active: sequent.active), step: step, time: time)
    case .use(let usable, _):
      return try generateUse(sequent, step, time, summary, usable)
    case .hide(let usable):
      let context = try hideStep(sequent.context, usable, onWarning)
      return GeneratedStep(
        sequent: Sequent(context: context, active: sequent.active), step: step, time: time)
    case .define(let definitions):
      let context = sequent.context + definitions.map(getDefineHyp)
      let active = try shiftExpr(definitions.count, sequent.active)
      return GeneratedStep(
        sequent: Sequent(context: context, active: active), step: step, time: time)
    case .assert(let statement, let proof):
      let inner = try proveAssertion(sequent.context, step, time)
      let proof = try generate(
        Sequent(context: inner.context, active: inner.active), proof, inner.time, summary)
      let generated = ObligationStep(.assert(statement, proof: proof), step.props)
      let next = try useAssertion(sequent.context, sequent.active, generated, time)
      return GeneratedStep(sequent: next, step: generated, time: time)
    case .suffices(let statement, let proof):
      let proof = try generate(
        useAssertion(sequent.context, sequent.active, step, time), proof, time, summary)
      let generated = ObligationStep(.suffices(statement, proof: proof), step.props)
      let next = try proveAssertion(sequent.context, generated, time)
      return GeneratedStep(
        sequent: Sequent(context: next.context, active: next.active), step: generated,
        time: next.time
      )
    default:
      throw TlaProofError("Proof.Gen.gen_step")
    }
  }

  private func generateUse(
    _ sequent: Sequent, _ step: ObligationStep, _ time: Time, _ summary: ProofSummary?,
    _ usable: Usable
  ) throws -> GeneratedStep {
    if usable.defs.isEmpty, usable.facts.count == 1, let fact = usable.facts.first {
      let obligation = try obligate(
        Sequent(context: sequent.context, active: fact), step.props, .support, summary)
      let hyp = FactHyp(
        expression: fact, visibility: .visible, time: getFactTime(sequent.context, fact, time),
        useLocation: step.props.useLocation
      )
      let next = Sequent(
        context: sequent.context + [Hyp(.fact(hyp), fact.location)],
        active: try shiftExpr(1, sequent.active)
      )
      var props = step.props
      props.obligation = obligation
      return GeneratedStep(sequent: next, step: ObligationStep(step.core, props), time: time)
    }
    if !usable.facts.isEmpty {
      throw TlaProofError("Proof.Gen.gen_step: USE with facts and definitions")
    }
    let context = try setDefinitions(sequent.context, usable.defs, .visible)
    return GeneratedStep(
      sequent: Sequent(context: context, active: sequent.active), step: step, time: time)
  }

  private func mutateOne(
    _ context: [Hyp], _ usable: Usable, _ location: Locus?, _ obligations: inout [Obligation]
  ) throws -> [Hyp] {
    let step = StepNumber.unnamed(level: 0, id: 0)
    let generated = try generateStep(
      Sequent(context: context, active: Expr(atNowhere.core, ExprProps(location: location))),
      ObligationStep(
        .use(usable, isOnly: false),
        ProofProps(location: location, step: step, useLocation: location)),
      .always, nil
    )
    if let obligation = generated.step.props.obligation { obligations.append(obligation) }
    return generated.sequent.context
  }

  private func mutate(
    _ context: [Hyp], _ mode: MutateMode, _ usable: Usable, _ location: Locus?,
    _ obligations: inout [Obligation]
  ) throws -> [Hyp] {
    if mode == .hide { return try hideModule(context, usable, onWarning) }
    var current =
      usable.defs.isEmpty
      ? context
      : try mutateOne(context, Usable(facts: [], defs: usable.defs), location, &obligations)
    for (index, fact) in usable.facts.enumerated() {
      let facts = [try shiftExpr(index, fact)]
      current = try mutateOne(current, Usable(facts: facts, defs: []), location, &obligations)
    }
    return current
  }

  private func collect(_ proof: ObligationProof, _ obligations: inout [Obligation]) {
    guard case .steps(let steps, let qed) = proof.core else {
      if let obligation = proof.props.obligation, !proof.props.isSuppressed {
        obligations.append(obligation)
      }
      return
    }
    collect(qed.proof, &obligations)
    for step in steps {
      if case .use = step.core, let obligation = step.props.obligation, !step.props.isSuppressed {
        obligations.append(obligation)
      }
      switch step.core {
      case .assert(_, let proof), .suffices(_, let proof), .pcase(_, let proof),
        .pick(_, _, let proof):
        collect(proof, &obligations)
      default:
        continue
      }
    }
  }

  func generateModule(_ context: [Hyp], _ module: Mule, _ obligations: inout [Obligation]) throws
    -> ModuleSummary
  {
    let summary = ProofSummary()
    var theorems: [TheoremSummary] = []
    var current = context
    for unit in module.body {
      switch unit.core {
      case .theorem(let name, let sequent, _, let proof):
        let binding = try bindTheoremName(name, sequent, unit.location)
        for hyp in binding.hyps { current.append(hyp) }
        let innerContext: [Hyp]
        if case .omitted = proof.core {
          innerContext = binding.sequent.context
        } else {
          innerContext = current + binding.sequent.context
        }
        let theorem = ProofSummary()
        let generated = try generate(
          Sequent(context: innerContext, active: binding.sequent.active), proof,
          getScopeTime([], innerContext, .always), theorem
        )
        collect(generated, &obligations)
        theorems.append(
          TheoremSummary(
            total: theorem.total, absent: theorem.absent, omitted: theorem.omitted,
            location: unit.location)
        )
        addSummary(summary, theorem)
        let props = ExprProps(location: unit.location)
        let fact = name == nil ? placeAt(exprifySequent(sequent), props) : Expr(.ix(1), props)
        current.append(getFact(fact, .hidden, .always, unit.location))
      case .submod(let submodule):
        let result = try generateModule(current, submodule, &obligations)
        let next = ProofSummary()
        next.total = result.total
        next.absent = result.absent
        next.omitted = result.omitted
        addSummary(summary, next)
      case .mutate(let mode, let usable):
        current = try mutate(current, mode, usable, unit.location, &obligations)
      default:
        for hyp in try getUnitHyps(unit) { current.append(hyp) }
      }
    }
    return ModuleSummary(
      total: summary.total, absent: summary.absent, omitted: summary.omitted, theorems: theorems)
  }
}

private func getAssertionSequent(_ step: ObligationStep) throws -> Sequent {
  switch step.core {
  case .assert(let sequent, _), .suffices(let sequent, _): return sequent
  default: throw TlapmBugError()
  }
}
