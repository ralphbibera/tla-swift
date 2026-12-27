import Foundation

private func getProps(_ from: Step) -> ProofProps {
  ProofProps(
    location: from.location, step: from.step, method: from.method,
    isSuppressed: from.isSuppressed)
}

private func fullProps(_ from: Proof) -> ProofProps {
  ProofProps(
    location: from.location, step: from.step, obligation: from.obligation,
    method: from.method, useLocation: from.useLocation, isSuppressed: from.isSuppressed,
    isEnabledAxiomsSound: from.isEnabledAxiomsSound)
}

private func fullProps(_ from: Step) -> ProofProps {
  ProofProps(
    location: from.location, step: from.step, obligation: from.obligation,
    method: from.method, useLocation: from.useLocation, isSuppressed: from.isSuppressed,
    isEnabledAxiomsSound: from.isEnabledAxiomsSound)
}

private func copyProof(_ proof: Proof) -> Proof {
  Proof(proof.kind, props: fullProps(proof))
}

private func copyStep(_ step: Step) -> Step {
  Step(step.kind, props: fullProps(step))
}

private func getLevel(_ step: StepNumber?) -> Int {
  if case .named(let level, _, _)? = step { return level }
  if case .unnamed(let level, _)? = step { return level }
  return 0
}

private func getVisibleFact(
  _ context: [Hyp], _ expression: Expr, _ location: Locus?
) -> Hyp {
  getFact(expression, .visible, getTime(adjoinAll(nil, context), expression), location)
}

private func isBinary(_ expression: Expr, _ builtin: ObligationBuiltin) -> Bool {
  if case .apply(_, let args) = expression.kind {
    return isBuiltinApply(expression, builtin) && args.count == 2
  }
  return false
}

private func getMessage(_ pattern: String, _ args: FormatValue...) -> String {
  renderDoc(format(pattern, args.map { $0.formatDoc }))
}

private func expandDittoes(_ bounds: [ObligationBound]) -> [ObligationBound] {
  var domain: ObligationBoundDomain = .noDomain
  return bounds.map { bound in
    if case .ditto = bound.domain {
      var updated = bound
      updated.domain = domain
      return updated
    }
    domain = bound.domain
    return bound
  }
}

private func getBoundHyps(_ bounds: [ObligationBound]) throws -> [Hyp] {
  let expanded = expandDittoes(bounds)
  var result: [Hyp] = []
  for (index, bound) in expanded.enumerated() {
    let domain: Expr?
    if case .domain(let expression) = bound.domain {
      domain = try shiftExpr(index, expression)
    } else {
      domain = nil
    }
    result.append(
      Hyp(
        kind: .fresh(
          name: bound.name, shape: 0, level: domain != nil ? .constant : bound.level,
          domain: domain, domainVisibility: .visible)))
  }
  return result
}

private func getRemainingBounds(
  _ first: ObligationBound, _ rest: [ObligationBound]
) throws -> [ObligationBound] {
  let shifted = try substituteBounds(shift(1), rest).1
  guard !shifted.isEmpty else { return shifted }
  guard case .ditto = shifted[0].domain, case .domain(let firstDomain) = first.domain else {
    return shifted
  }
  var updated = shifted
  updated[0].domain = .domain(try shiftExpr(1, firstDomain))
  return updated
}

private func getWitnessProof(_ step: Step, _ sideFacts: [Expr]) throws -> Proof {
  if sideFacts.isEmpty || step.isSuppressed == true {
    return Proof(.obvious, props: getProps(step))
  }
  var steps: [Step] = []
  for (index, item) in sideFacts.enumerated() {
    let active = try shiftExpr(2 * index + 2, item)
    let byProof = Proof(
      .by(usable: Usable(facts: [try shiftExpr(3, active)], defs: []), isOnly: false),
      props: ProofProps(location: item.location, method: step.method))
    steps.append(
      Step(
        .assert(sequent: Sequent(context: [], active: active), proof: byProof),
        props: ProofProps(location: item.location)))
  }
  var facts: [Expr] = [placeAt(.ix(2 * sideFacts.count + 2), location: step.location)]
  for index in sideFacts.indices {
    facts.append(placeAt(.ix(2 * (sideFacts.count - index)), location: step.location))
  }
  let qedProof = Proof(
    .by(usable: Usable(facts: facts, defs: []), isOnly: true),
    props: ProofProps(
      location: step.location, step: step.step, method: nil, isSuppressed: step.isSuppressed))
  let qed = QedStep(
    proof: qedProof, location: qedProof.location, step: nil, method: nil, isSuppressed: nil)
  return Proof(.steps(steps: steps, qed: qed), props: getProps(step))
}

private func replaceAt(_ expression: Expr, _ replacement: Expr) -> Expr {
  if case .at(let isExcept) = expression.kind, !isExcept {
    return placeAt(replacement.kind, from: expression)
  }
  return mapChildren(expression) { inner in replaceAt(inner, replacement) }
}

private struct SimplifiedSteps {
  var context: [Hyp]
  var goal: Expr
  var steps: [Step]
  var time: ObligationTime
}

private enum TakeStripResult {
  case error(String)
  case result(sideFacts: [Expr], goal: Expr)
}

private final class Simplifier {
  let counter: Counter

  init(counter: Counter) {
    self.counter = counter
  }

  func getAnonymous(_ level: Int) -> StepNumber {
    .named(level: level, label: "_a\(getUnique(counter))", isAnonymous: true)
  }

  func renumberNumber(_ level: Int, _ step: StepNumber?) -> StepNumber {
    if case .named(_, let label, let isAnonymous)? = step {
      return .named(level: level, label: label, isAnonymous: isAnonymous)
    }
    return getAnonymous(level)
  }

  func renumber(_ level: Int, _ proof: Proof) -> Proof {
    let renumbered = copyProof(proof)
    renumbered.step = renumberNumber(level, proof.step)
    if case .steps(let steps, let qed) = renumbered.kind {
      let renumberedSteps = steps.map { renumberStep(level, $0) }
      let updatedQed = QedStep(
        proof: renumber(level + 1, qed.proof), location: qed.location, step: qed.step,
        method: qed.method, isSuppressed: qed.isSuppressed)
      renumbered.kind = .steps(steps: renumberedSteps, qed: updatedQed)
    }
    return renumbered
  }

  func renumberStep(_ level: Int, _ step: Step) -> Step {
    let renumbered = copyStep(step)
    renumbered.step = renumberNumber(level, step.step)
    switch renumbered.kind {
    case .assert(let sequent, let proof):
      renumbered.kind = .assert(sequent: sequent, proof: renumber(level + 1, proof))
    case .suffices(let sequent, let proof):
      renumbered.kind = .suffices(sequent: sequent, proof: renumber(level + 1, proof))
    case .pcase(let expression, let proof):
      renumbered.kind = .pcase(expression: expression, proof: renumber(level + 1, proof))
    case .pick(let bounds, let expression, let proof):
      renumbered.kind = .pick(
        bounds: bounds, expression: expression, proof: renumber(level + 1, proof))
    default:
      break
    }
    return renumbered
  }

  func exposeConnective(_ context: [Hyp], _ goal: Expr) throws -> Expr {
    let head: Expr
    if case .apply(let operatorExpr, _) = goal.kind {
      head = operatorExpr
    } else {
      head = goal
    }
    if case .ix(let headIndex) = head.kind {
      let position = context.count - headIndex
      guard position >= 0, position < context.count else {
        throw TlaProofError("expose_connective")
      }
      let hyp = context[position]
      guard case .defn(let definition, _, _, _, _) = hyp.kind,
        case .operator(_, let body, _) = definition.kind
      else {
        return goal
      }
      let shiftedBody = try shiftExpr(headIndex, body)
      if case .apply(_, let goalArgs) = goal.kind {
        let operatorExpr = Expr(
          shiftedBody.kind, location: goal.location, isAtomic: shiftedBody.isAtomic)
        return try exposeConnective(
          context, placeAt(try normalizeApply(operatorExpr, goalArgs), from: operatorExpr))
      }
      return try exposeConnective(context, shiftedBody)
    }
    if isBuiltinApply(goal, .prime), case .apply(_, let goalArgs) = goal.kind,
      let argument = goalArgs.first
    {
      let inner = try exposeConnective(context, argument)
      func prime(_ expression: Expr) -> Expr {
        applyBuiltin(.prime, [expression], from: expression)
      }
      if case .quant(let quantifier, let bounds, let body) = inner.kind {
        return placeAt(
          .quant(quantifier, mapBoundDomains(bounds, prime), prime(body)), from: goal)
      }
      if isBinary(inner, .implies) || isBinary(inner, .mem),
        case .apply(let innerOperator, let innerArgs) = inner.kind
      {
        return placeAt(
          .apply(innerOperator, [prime(innerArgs[0]), prime(innerArgs[1])]), from: goal)
      }
      return prime(inner)
    }
    if case .parens(let inner, _) = goal.kind {
      return try exposeConnective(context, inner)
    }
    return goal
  }

  func getRightOperand(_ step: Step) -> Expr? {
    guard case .assert(let sequent, _) = step.kind else { return nil }
    if case .apply(_, let args) = sequent.active.kind, args.count == 2 {
      return args[1]
    }
    return nil
  }

  func expandAt(_ proof: Proof) -> Proof {
    guard case .steps(let proofSteps, let qed) = proof.kind else { return proof }
    var steps: [Step] = []
    for step in proofSteps {
      let right = (try? getRightOperand(steps.last ?? step)).flatMap { $0 }
      let previousRight: Expr? = steps.last.flatMap { getRightOperand($0) }
      _ = right
      if case .assert(let sequent, let stepProof) = step.kind, let previousRight {
        let active = replaceAt(sequent.active, unsafeShiftExpr(2, previousRight))
        let updated = copyStep(step)
        updated.kind = .assert(
          sequent: Sequent(context: sequent.context, active: active), proof: stepProof)
        steps.append(updated)
      } else {
        steps.append(step)
      }
    }
    let updated = copyProof(proof)
    updated.kind = .steps(steps: steps, qed: qed)
    return updated
  }

  func simplify(
    _ context: [Hyp], _ goal: Expr, _ original: Proof, _ time: ObligationTime
  ) throws -> Proof {
    let proof = expandAt(original)
    switch proof.kind {
    case .obvious, .omitted, .error:
      return proof
    case .by(let usable, let isOnly):
      var useDefs: [Step] = []
      if !usable.defs.isEmpty {
        useDefs.append(
          Step(
            .use(usable: Usable(facts: [], defs: usable.defs), isOnly: false),
            props: ProofProps(location: proof.location)))
      }
      var useFacts: [Step] = []
      for (index, fact) in usable.facts.enumerated() {
        useFacts.append(
          Step(
            .use(
              usable: Usable(facts: [try shiftExpr(index, fact)], defs: []), isOnly: false),
            props: ProofProps(
              location: fact.location, useLocation: proof.location,
              isSuppressed: proof.isSuppressed)))
      }
      var forget: [Step] = []
      if isOnly {
        forget.append(
          Step(
            .forget(count: usable.facts.count), props: ProofProps(location: proof.location)))
      }
      let level = getLevel(proof.step)
      let steps = (useDefs + useFacts + forget).map { step -> Step in
        let updated = copyStep(step)
        updated.step = getAnonymous(level)
        return updated
      }
      let qedProof = Proof(
        .obvious,
        props: ProofProps(
          location: proof.location, step: getAnonymous(level), method: proof.method,
          isSuppressed: proof.isSuppressed))
      let qed = QedStep(
        proof: qedProof, location: qedProof.location, step: qedProof.step, method: nil,
        isSuppressed: nil)
      return Proof(
        .steps(steps: steps, qed: qed),
        props: ProofProps(location: proof.location, step: proof.step))
    case .steps(let proofSteps, let qed):
      var state = SimplifiedSteps(context: context, goal: goal, steps: [], time: time)
      var allSteps: [Step] = []
      for step in proofSteps {
        let next = try simplifyStep(state.context, state.goal, step, state.time)
        allSteps.append(contentsOf: next.steps)
        state = SimplifiedSteps(
          context: next.context, goal: next.goal, steps: [], time: next.time)
      }
      let qedProof = try simplify(state.context, state.goal, qed.proof, state.time)
      let updatedQed = QedStep(
        proof: qedProof, location: qed.location, step: qed.step, method: qed.method,
        isSuppressed: qed.isSuppressed)
      let result = copyProof(proof)
      result.kind = .steps(steps: allSteps, qed: updatedQed)
      return result
    }
  }

  func simplifyStep(
    _ context: [Hyp], _ goal: Expr, _ step: Step, _ time: ObligationTime
  ) throws -> SimplifiedSteps {
    let level = getLevel(step.step)
    switch step.kind {
    case .forget:
      return SimplifiedSteps(context: context, goal: goal, steps: [step], time: time)
    case .assert(_, let stepProof):
      let inner = try proveAssertion(context, step, time)
      let simplified = copyStep(step)
      simplified.kind = .assert(
        sequent: try {
          if case .assert(let sequent, _) = step.kind { return sequent }
          obligationFail()
        }(),
        proof: try simplify(inner.context, inner.active, stepProof, inner.time))
      let next = try useAssertion(context, goal, simplified, time)
      return SimplifiedSteps(
        context: next.context, goal: next.active, steps: [simplified], time: time)
    case .suffices(_, let stepProof):
      let inner = try useAssertion(context, goal, step, time)
      let simplified = copyStep(step)
      simplified.kind = .suffices(
        sequent: try {
          if case .suffices(let sequent, _) = step.kind { return sequent }
          obligationFail()
        }(),
        proof: try simplify(inner.context, inner.active, stepProof, time))
      let next = try proveAssertion(context, simplified, time)
      return SimplifiedSteps(
        context: next.context, goal: next.active, steps: [simplified], time: next.time)
    case .use(let usable, let isOnly):
      let byProof = Proof(
        .by(usable: usable, isOnly: isOnly),
        props: ProofProps(
          location: step.location, step: step.step, method: step.method,
          isSuppressed: step.isSuppressed))
      let simplified = try simplify(context, goal, byProof, time)
      guard case .steps(let simplifiedSteps, _) = simplified.kind else {
        throw TlaProofError("simplifying BY does not produce a non-leaf proof!")
      }
      let assumed = usable.facts.map { _ in
        getFact(AT_NOWHERE, .visible, time, step.location)
      }
      return SimplifiedSteps(
        context: context + assumed,
        goal: try shiftExpr(usable.facts.count, goal), steps: simplifiedSteps, time: time)
    case .hide(let usable):
      var hidden = context
      for definition in usable.defs {
        guard case .dx(let dxIndex) = definition.kind else {
          throw TlaProofError("set_vis")
        }
        let index = hidden.count - dxIndex
        guard index >= 0, index < hidden.count else {
          throw TlaProofError(
            "USE DEF  invalid because  is not a defined operator")
        }
        let hyp = hidden[index]
        guard case .defn(let defn, let whereDefined, _, let isLocal, let isConstnessUnset) =
          hyp.kind
        else {
          let name: String
          if case .fact = hyp.kind {
            name = "??? FACT ???"
          } else {
            name = getHypName(hyp) ?? ""
          }
          throw TlaProofError(
            "USE DEF \(name) invalid because \(name) is not a defined operator")
        }
        hidden = hidden.enumerated().map { position, entry in
          guard position == index else { return entry }
          return Hyp(
            kind: .defn(
              definition: defn, whereDefined: whereDefined, visibility: .hidden,
              isLocal: isLocal, isConstnessUnset: isConstnessUnset),
            location: step.location)
        }
      }
      return SimplifiedSteps(context: hidden, goal: goal, steps: [step], time: time)
    case .define(let definitions):
      let added = definitions.map {
        getDefinitionHyp($0, .proof(time), .visible, true, step.location)
      }
      return SimplifiedSteps(
        context: context + added, goal: try shiftExpr(definitions.count, goal),
        steps: [step], time: time)
    case .have(let expression):
      let connective = try exposeConnective(context, goal)
      let isImplication = isBinary(connective, .implies)
      let active: Expr
      if isImplication, case .apply(_, let connectiveArgs) = connective.kind {
        active = try shiftExpr(1, connectiveArgs[1])
      } else {
        active = connective
      }
      let sequent = Sequent(
        context: [getVisibleFact(context, expression, step.location)], active: active)
      let proof: Proof
      if isImplication {
        proof = Proof(
          .by(usable: Usable(facts: [placeAt(.ix(2), location: step.location)], defs: []), isOnly: true),
          props: getProps(step))
      } else {
        proof = Proof(
          .error(
            getMessage(
              "@.@[<v2>@[%s@ %s@]@,%a@]@.",
              "Error: this HAVE step is applied to the following goal,",
              "which is not an implication:",
              printExpression(context, goal))),
          props: getProps(step))
      }
      let suffices = Step(
        .suffices(sequent: sequent, proof: proof),
        props: ProofProps(
          location: step.location, step: step.step, method: step.method,
          isSuppressed: step.isSuppressed))
      return try simplifyStep(
        context, goal, renumberStep(level, suffices), time)
    case .take(let bounds):
      return try simplifyStep(
        context, goal,
        renumberStep(level, try getTakeSuffices(context, goal, step, bounds)), time)
    case .witness(let expressions):
      return try simplifyStep(
        context, goal,
        renumberStep(level, try getWitnessSuffices(context, goal, step, expressions)), time)
    case .pcase(let expression, let stepProof):
      let assertion = Step(
        .assert(
          sequent: Sequent(
            context: [getVisibleFact(context, expression, step.location)],
            active: try shiftExpr(1, goal)),
          proof: stepProof),
        props: getProps(step))
      return try simplifyStep(context, goal, renumberStep(level, assertion), time)
    case .pick(let bounds, let expression, let stepProof):
      let existential = Expr(
        .quant(.exists, bounds, expression), location: step.location)
      let salted = getSalted(step.step, "ex")
      let asserted = try simplifyStep(
        context, goal,
        Step(
          .assert(
            sequent: Sequent(context: [], active: existential), proof: stepProof),
          props: ProofProps(
            location: step.location, step: salted, method: step.method,
            isSuppressed: step.isSuppressed)),
        time)
      let shifted = try shiftExpr(2, existential)
      guard case .quant(_, let shiftedBounds, let shiftedBody) = shifted.kind else {
        throw TlaProofError("Proof.Simplify.simplify_step/PICK")
      }
      let boundHyps = try getBoundHyps(shiftedBounds)
      let hyps =
        boundHyps
        + [getVisibleFact(asserted.context + boundHyps, shiftedBody, shiftedBody.location)]
      let sufficed = try simplifyStep(
        asserted.context, asserted.goal,
        Step(
          .suffices(
            sequent: Sequent(
              context: hyps, active: try shiftExpr(hyps.count, asserted.goal)),
            proof: Proof(.omitted(.elsewhere), props: getProps(step))),
          props: ProofProps(
            location: step.location, step: step.step, method: step.method,
            isSuppressed: step.isSuppressed)),
        asserted.time)
      return SimplifiedSteps(
        context: sufficed.context, goal: sufficed.goal,
        steps: asserted.steps + sufficed.steps, time: sufficed.time)
    }
  }

  func getSalted(_ step: StepNumber?, _ salt: String) -> StepNumber {
    let label: String
    if case .named(_, let existing, _)? = step {
      label = existing
    } else {
      label = "_a"
    }
    return .named(
      level: getLevel(step), label: "\(label)\(salt)\(getUnique(counter))", isAnonymous: false)
  }

  func stripBounds(
    _ context: [Hyp], _ amount: Int, _ sideFacts: [Expr], _ current: Expr,
    _ rest: [ObligationBound], _ step: Step
  ) throws -> TakeStripResult {
    guard let bound = rest.first else {
      return .result(sideFacts: sideFacts, goal: current)
    }
    let exposed = try exposeConnective(context, current)
    guard case .quant(let quantifier, let exposedBounds, let exposedBody) = exposed.kind,
      quantifier == .forall, !exposedBounds.isEmpty
    else {
      return .error(
        getMessage(
          "@.@[<v2>@[<b0>%s@ %s@]@,%a@]@.",
          "Error: this TAKE step is applied to the following goal,",
          "which is not a universal formula:",
          printExpression(context, current)))
    }
    let goalBound = exposedBounds[0]
    let goalBounds = Array(expandDittoes(exposedBounds).dropFirst())
    if case .noDomain = bound.domain, case .domain(let goalDomain) = goalBound.domain {
      return .error(
        getMessage(
          "@.@[<b0>%s (%s)@ %s (%s \\in %a)@]@.",
          "Error: the TAKE argument", bound.name,
          "does not match the pattern", goalBound.name,
          printExpression(context, goalDomain)))
    }
    if case .domain(let domain) = bound.domain, case .noDomain = goalBound.domain {
      return .error(
        getMessage(
          "@.@[<b0>%s (%s \\in %a)@ %s (%s)@]@.",
          "Error: the TAKE argument", bound.name,
          printExpression(context, domain),
          "does not match the pattern", goalBound.name))
    }
    var nextSideFacts = sideFacts
    if case .domain(let domain) = bound.domain,
      case .domain(let goalDomain) = goalBound.domain,
      !(try isEqualExpr(goalDomain, domain))
    {
      let subset = Expr(
        .apply(Expr(.internal(.subseteq)), [goalDomain, domain]), location: bound.location)
      nextSideFacts = [subset] + nextSideFacts
    }
    let remaining = Array(rest.dropFirst())
    if goalBounds.isEmpty {
      return try stripBounds(context, 1, nextSideFacts, exposedBody, remaining, step)
    }
    let shiftedBounds: [ObligationBound]
    if rest.count == 1 {
      var mapped: [ObligationBound] = []
      for item in goalBounds {
        mapped.append(try substituteBounds(shift(amount), [item]).1[0])
      }
      shiftedBounds = mapped
    } else {
      shiftedBounds = goalBounds
    }
    let rebuilt = placeAt(
      .quant(.forall, shiftedBounds, exposedBody), from: exposed)
    return try stripBounds(
      context, amount + 1, nextSideFacts, rebuilt, remaining, step)
  }

  func getTakeSuffices(
    _ context: [Hyp], _ goal: Expr, _ step: Step, _ bounds: [ObligationBound]
  ) throws -> Step {
    let expanded = expandDittoes(bounds)
    let stripped = try stripBounds(context, 1, [], goal, expanded, step)
    guard case .result(let sideFacts, let strippedGoal) = stripped else {
      if case .error(let message) = stripped {
        return Step(
          .suffices(
            sequent: Sequent(
              context: [getFact(getTrue(goal), .visible, .now, step.location)],
              active: goal),
            proof: Proof(.error(message), props: getProps(step))),
          props: getProps(step))
      }
      obligationFail()
    }
    var unique: [Expr] = []
    for item in sideFacts {
      var duplicate = false
      for other in unique where try isEqualExpr(item, other) {
        duplicate = true
        break
      }
      if !duplicate { unique.append(item) }
    }
    var facts: [Expr] = [placeAt(.ix(2), location: step.location)]
    for item in unique { facts.append(try shiftExpr(2, item)) }
    return Step(
      .suffices(
        sequent: Sequent(context: try getBoundHyps(bounds), active: strippedGoal),
        proof: Proof(
          .by(usable: Usable(facts: facts, defs: []), isOnly: true), props: getProps(step))),
      props: getProps(step))
  }

  func getWitnessSuffices(
    _ context: [Hyp], _ goal: Expr, _ step: Step, _ expressions: [Expr]
  ) throws -> Step {
    var sideFacts: [Expr] = []
    var error = ""
    var current = goal
    for witness in expressions {
      let exposed = try exposeConnective(context, current)
      guard case .quant(let quantifier, let exposedBounds, let exposedBody) = exposed.kind,
        quantifier == .exists, !exposedBounds.isEmpty
      else {
        if error.isEmpty {
          error = getMessage(
            "@.@[<v2>@[<b0>%s@ %s@]@,%a@]@.",
            "Error: this WITNESS step is applied to the following goal,",
            "which is not an existential formula:",
            printExpression(context, exposed))
        }
        current = exposed
        break
      }
      let first = exposedBounds[0]
      let rest = Array(exposedBounds.dropFirst())
      let next: Expr
      if rest.isEmpty {
        next = exposedBody
      } else {
        next = placeAt(
          .quant(.exists, try getRemainingBounds(first, rest), exposedBody), from: exposed)
      }
      var value = witness
      if case .domain(let domain) = first.domain {
        let membership = try exposeConnective(context, witness)
        if isBinary(membership, .mem), case .apply(_, let membershipArgs) = membership.kind {
          let term = membershipArgs[0]
          let termDomain = membershipArgs[1]
          if !(try isEqualExpr(termDomain, domain)) {
            sideFacts.append(
              applyBuiltin(.subseteq, [termDomain, domain], from: termDomain))
          }
          sideFacts.append(membership)
          value = term
        } else {
          if error.isEmpty {
            error = getMessage(
              "@.@[<b0>%s (%a)@ %s (%s \\in %a)@]@.",
              "Error: the WITNESS argument",
              printExpression(context, membership),
              "does not match the pattern",
              first.name,
              printExpression(context, domain))
          }
          value = membership
        }
      }
      let unprimable = applyBuiltin(.unprimable, [value], from: value)
      current = try substituteExpr(consSubstitution(unprimable, shift(0)), next)
    }
    let proof: Proof
    if error.isEmpty {
      proof = try getWitnessProof(step, sideFacts)
    } else {
      proof = Proof(.error(error), props: getProps(step))
    }
    return Step(
      .suffices(sequent: Sequent(context: [], active: current), proof: proof),
      props: getProps(step))
  }
}

func createSimplifier(
  _ counter: Counter
) -> ([Hyp], Expr, Proof, ObligationTime) throws -> Proof {
  let simplifier = Simplifier(counter: counter)
  return { context, goal, original, time in
    try simplifier.simplify(context, goal, original, time)
  }
}
