/// tla-ts src/obligations/simplify.ts
import Foundation

private func getProps(_ from: ObligationStep) -> ProofProps {
  ProofProps(
    location: from.props.location,
    step: from.props.step,
    method: from.props.method,
    isSuppressed: from.props.isSuppressed
  )
}

private func getLevel(_ step: StepNumber?) -> Int {
  switch step {
  case .named(let level, _, _), .unnamed(let level, _): return level
  case nil: return 0
  }
}

private func getVisibleFact(_ context: [Hyp], _ expression: Expr, _ location: Locus?) -> Hyp {
  getFact(expression, .visible, getTime(adjoinAll(nil, context), expression), location)
}

private func isBinary(_ expression: Expr, _ builtin: ProofBuiltin) -> Bool {
  guard isBuiltinApply(expression, builtin), case .apply(_, let args) = expression.core else {
    return false
  }
  return args.count == 2
}

private func getBoundHyps(_ bounds: [ProofBound]) throws -> [Hyp] {
  try expandDittoes(bounds).enumerated().map { index, bound in
    let domain: Expr?
    if case .domain(let expression) = bound.domain {
      domain = try shiftExpr(index, expression)
    } else {
      domain = nil
    }
    return Hyp(
      .fresh(
        FreshHyp(
          name: bound.name, shape: 0, level: domain != nil ? .constant : bound.level,
          domain: domain, domainVisibility: .visible
        )
      )
    )
  }
}

private func expandDittoes(_ bounds: [ProofBound]) -> [ProofBound] {
  var domain = BoundDomain.noDomain
  return bounds.map { bound in
    if case .ditto = bound.domain {
      return ProofBound(
        name: bound.name, level: bound.level, domain: domain, location: bound.location)
    }
    domain = bound.domain
    return bound
  }
}

private func getRemainingBounds(_ first: ProofBound, _ rest: [ProofBound]) throws -> [ProofBound] {
  let shifted = try substituteBounds(shift(1), rest).1
  if let head = shifted.first, case .ditto = head.domain,
    case .domain(let expression) = first.domain
  {
    let updated = ProofBound(
      name: head.name, level: head.level,
      domain: .domain(try shiftExpr(1, expression)), location: head.location
    )
    return [updated] + shifted.dropFirst()
  }
  return shifted
}

private func getWitnessProof(_ step: ObligationStep, _ sideFacts: [Expr]) throws -> ObligationProof
{
  if sideFacts.isEmpty || step.props.isSuppressed {
    return ObligationProof(.obvious, getProps(step))
  }
  let steps = try sideFacts.enumerated().map { index, item -> ObligationStep in
    let active = try shiftExpr(2 &* index &+ 2, item)
    let byProof = ObligationProof(
      .by(Usable(facts: [try shiftExpr(3, active)], defs: []), isOnly: false),
      ProofProps(location: item.location, method: step.props.method)
    )
    return ObligationStep(
      .assert(Sequent(context: [], active: active), proof: byProof),
      ProofProps(location: item.location)
    )
  }
  let stepProps = ExprProps(location: step.props.location)
  var facts: [Expr] = [placeAt(.ix(2 &* sideFacts.count &+ 2), stepProps)]
  for index in sideFacts.indices {
    facts.append(placeAt(.ix(2 &* (sideFacts.count &- index)), stepProps))
  }
  var qedProps = getProps(step)
  qedProps.method = nil
  let qedProof = ObligationProof(.by(Usable(facts: facts, defs: []), isOnly: true), qedProps)
  return ObligationProof(
    .steps(steps, qed: QedStep(qedProof, ProofProps(location: qedProof.props.location))),
    getProps(step)
  )
}

private func replaceAt(_ expression: Expr, _ replacement: Expr) throws -> Expr {
  if case .at(let isExcept) = expression.core, !isExcept {
    return placeAt(stripProps(replacement), expression.props)
  }
  return try mapChildren(expression) { inner in try replaceAt(inner, replacement) }
}

private struct SimplifiedSteps {
  var context: [Hyp]
  var goal: Expr
  var steps: [ObligationStep]
  var time: Time
}

private enum StripBoundsResult {
  case ok(sideFacts: [Expr], goal: Expr)
  case error(String)
}

final class Simplifier {
  private let counter: Counter

  init(_ counter: Counter) {
    self.counter = counter
  }

  private func getAnonymous(_ level: Int) -> StepNumber {
    .named(level: level, label: "_a\(getUnique(counter))", isAnonymous: true)
  }

  private func renumberNumber(_ level: Int, _ step: StepNumber?) -> StepNumber {
    if case .named(_, let label, let isAnonymous)? = step {
      return .named(level: level, label: label, isAnonymous: isAnonymous)
    }
    return getAnonymous(level)
  }

  private func renumber(_ level: Int, _ proof: ObligationProof) -> ObligationProof {
    var props = proof.props
    props.step = renumberNumber(level, props.step)
    guard case .steps(let original, let qed) = proof.core else {
      return ObligationProof(proof.core, props)
    }
    let steps = original.map { renumberStep(level, $0) }
    let nextQed = QedStep(renumber(level &+ 1, qed.proof), qed.props)
    return ObligationProof(.steps(steps, qed: nextQed), props)
  }

  private func renumberStep(_ level: Int, _ step: ObligationStep) -> ObligationStep {
    var props = step.props
    props.step = renumberNumber(level, props.step)
    switch step.core {
    case .assert(let sequent, let proof):
      return ObligationStep(.assert(sequent, proof: renumber(level &+ 1, proof)), props)
    case .suffices(let sequent, let proof):
      return ObligationStep(.suffices(sequent, proof: renumber(level &+ 1, proof)), props)
    case .pcase(let expression, let proof):
      return ObligationStep(.pcase(expression, proof: renumber(level &+ 1, proof)), props)
    case .pick(let bounds, let expression, let proof):
      return ObligationStep(.pick(bounds, expression, proof: renumber(level &+ 1, proof)), props)
    default:
      return ObligationStep(step.core, props)
    }
  }

  private func exposeConnective(_ context: [Hyp], _ goal: Expr) throws -> Expr {
    let head: Expr
    if case .apply(let op, _) = goal.core {
      head = op
    } else {
      head = goal
    }
    if case .ix(let index) = head.core {
      let target = context.count &- index
      guard context.indices.contains(target) else { throw TlaProofError("expose_connective") }
      let hyp = context[target]
      guard case .defn(let defnHyp) = hyp.core,
        case .operator(_, let defBody, _) = defnHyp.definition.core
      else {
        return goal
      }
      let body = try shiftExpr(index, defBody)
      guard case .apply(_, let args) = goal.core else {
        return try exposeConnective(context, body)
      }
      let op = Expr(body.core, ExprProps(location: goal.location, isAtomic: body.isAtomic))
      return try exposeConnective(context, placeAt(normalizeApply(op, args), op.props))
    }
    if isBuiltinApply(goal, .prime), case .apply(_, let args) = goal.core, let first = args.first {
      let inner = try exposeConnective(context, first)
      func prime(_ expression: Expr) -> Expr {
        applyBuiltin(.prime, [expression], expression.props)
      }
      if case .quant(let quantifier, let bounds, let body) = inner.core {
        return placeAt(
          .quant(quantifier, bounds: try mapBoundDomains(bounds, prime), body: prime(body)),
          goal.props
        )
      }
      if isBinary(inner, .implies) || isBinary(inner, .mem),
        case .apply(let op, let innerArgs) = inner.core, innerArgs.count >= 2
      {
        return placeAt(
          .apply(operator: op, args: [prime(innerArgs[0]), prime(innerArgs[1])]),
          goal.props
        )
      }
      return prime(inner)
    }
    if case .parens(let expression, _) = goal.core {
      return try exposeConnective(context, expression)
    }
    return goal
  }

  private func getRightOperand(_ step: ObligationStep) -> Expr? {
    guard case .assert(let sequent, _) = step.core else { return nil }
    guard case .apply(_, let args) = sequent.active.core, args.count == 2 else { return nil }
    return args[1]
  }

  private func expandAt(_ proof: ObligationProof) throws -> ObligationProof {
    guard case .steps(let original, let qed) = proof.core else { return proof }
    var steps: [ObligationStep] = []
    for step in original {
      let previous = steps.last
      let right = previous.flatMap(getRightOperand)
      guard case .assert(let sequent, let stepProof) = step.core, let right else {
        steps.append(step)
        continue
      }
      let active = try replaceAt(sequent.active, shiftExpr(2, right))
      steps.append(
        ObligationStep(
          .assert(Sequent(context: sequent.context, active: active), proof: stepProof), step.props)
      )
    }
    return ObligationProof(.steps(steps, qed: qed), proof.props)
  }

  func simplify(
    _ context: [Hyp], _ goal: Expr, _ original: ObligationProof, _ time: Time
  ) throws -> ObligationProof {
    let proof = try expandAt(original)
    switch proof.core {
    case .obvious, .omitted, .error:
      return proof
    case .by(let usable, let isOnly):
      let level = getLevel(proof.props.step)
      var rawSteps: [ObligationStep] = []
      if !usable.defs.isEmpty {
        rawSteps.append(
          ObligationStep(
            .use(Usable(facts: [], defs: usable.defs), isOnly: false),
            ProofProps(location: proof.props.location)
          )
        )
      }
      for (index, fact) in usable.facts.enumerated() {
        rawSteps.append(
          ObligationStep(
            .use(Usable(facts: [try shiftExpr(index, fact)], defs: []), isOnly: false),
            ProofProps(
              location: fact.location,
              useLocation: proof.props.location,
              isSuppressed: proof.props.isSuppressed
            )
          )
        )
      }
      if isOnly {
        rawSteps.append(
          ObligationStep(
            .forget(count: usable.facts.count),
            ProofProps(location: proof.props.location)
          )
        )
      }
      let steps = rawSteps.map { step -> ObligationStep in
        var props = step.props
        props.step = getAnonymous(level)
        return ObligationStep(step.core, props)
      }
      let qedProof = ObligationProof(
        .obvious,
        ProofProps(
          location: proof.props.location,
          step: getAnonymous(level),
          method: proof.props.method,
          isSuppressed: proof.props.isSuppressed
        )
      )
      return ObligationProof(
        .steps(
          steps,
          qed: QedStep(
            qedProof, ProofProps(location: qedProof.props.location, step: qedProof.props.step))),
        ProofProps(location: proof.props.location, step: proof.props.step)
      )
    case .steps(let originalSteps, let qed):
      let (inner, nested) = try mapAccumulate(
        (context: context, goal: goal, time: time), originalSteps
      ) {
        state, step in
        let next = try self.simplifyStep(state.context, state.goal, step, state.time)
        return ((context: next.context, goal: next.goal, time: next.time), next.steps)
      }
      let qedProof = try simplify(inner.context, inner.goal, qed.proof, inner.time)
      return ObligationProof(
        .steps(nested.flatMap { $0 }, qed: QedStep(qedProof, qed.props)),
        proof.props
      )
    }
  }

  private func simplifyStep(
    _ context: [Hyp], _ goal: Expr, _ step: ObligationStep, _ time: Time
  ) throws -> SimplifiedSteps {
    let level = getLevel(step.props.step)
    switch step.core {
    case .forget:
      return SimplifiedSteps(context: context, goal: goal, steps: [step], time: time)
    case .assert(let sequent, let proof):
      let inner = try proveAssertion(context, step, time)
      let simplified = ObligationStep(
        .assert(sequent, proof: try simplify(inner.context, inner.active, proof, inner.time)),
        step.props
      )
      let next = try useAssertion(context, goal, simplified, time)
      return SimplifiedSteps(
        context: next.context, goal: next.active, steps: [simplified], time: time)
    case .suffices(let sequent, let proof):
      let inner = try useAssertion(context, goal, step, time)
      let simplified = ObligationStep(
        .suffices(sequent, proof: try simplify(inner.context, inner.active, proof, time)),
        step.props
      )
      let next = try proveAssertion(context, simplified, time)
      return SimplifiedSteps(
        context: next.context, goal: next.active, steps: [simplified], time: next.time)
    case .use(let usable, let isOnly):
      let byProof = ObligationProof(
        .by(usable, isOnly: isOnly),
        ProofProps(
          location: step.props.location,
          step: step.props.step,
          method: step.props.method,
          isSuppressed: step.props.isSuppressed
        )
      )
      let simplified = try simplify(context, goal, byProof, time)
      guard case .steps(let steps, _) = simplified.core else {
        throw TlaProofError("simplifying BY does not produce a non-leaf proof!")
      }
      let assumed = usable.facts.map { _ in getFact(atNowhere, .visible, time, step.props.location)
      }
      return SimplifiedSteps(
        context: context + assumed,
        goal: try shiftExpr(usable.facts.count, goal),
        steps: steps,
        time: time
      )
    case .hide(let usable):
      var hidden = context
      for def in usable.defs {
        guard case .dx(let offset) = def.core else { throw TlaProofError("set_vis") }
        let index = hidden.count &- offset
        let hyp = hidden.indices.contains(index) ? hidden[index] : nil
        guard let hyp, case .defn(var definition) = hyp.core else {
          let name: String
          if let hyp {
            switch hyp.core {
            case .fact: name = "??? FACT ???"
            case .fresh(let fresh): name = fresh.name
            case .flex(let flexName): name = flexName
            case .defn(let defn): name = defn.definition.name
            }
          } else {
            name = ""
          }
          throw TlaProofError("USE DEF \(name) invalid because \(name) is not a defined operator")
        }
        definition.visibility = .hidden
        hidden[index] = Hyp(.defn(definition), step.props.location)
      }
      return SimplifiedSteps(context: hidden, goal: goal, steps: [step], time: time)
    case .define(let definitions):
      let definedHyps = definitions.map {
        getDefinitionHyp($0, .proof(time: time), .visible, true, step.props.location)
      }
      return SimplifiedSteps(
        context: context + definedHyps,
        goal: try shiftExpr(definitions.count, goal),
        steps: [step],
        time: time
      )
    case .have(let expression):
      let connective = try exposeConnective(context, goal)
      let isImplication = isBinary(connective, .implies)
      let active: Expr
      if isImplication, case .apply(_, let args) = connective.core, args.count >= 2 {
        active = try shiftExpr(1, args[1])
      } else {
        active = connective
      }
      let sequent = Sequent(
        context: [getVisibleFact(context, expression, step.props.location)],
        active: active
      )
      let proof: ObligationProof
      if isImplication {
        proof = ObligationProof(
          .by(
            Usable(facts: [placeAt(.ix(2), ExprProps(location: step.props.location))], defs: []),
            isOnly: true
          ),
          getProps(step)
        )
      } else {
        let message = renderDoc(
          format(
            "@.@[<v2>@[%s@ %s@]@,%a@]@.",
            "Error: this HAVE step is applied to the following goal,",
            "which is not an implication:",
            try printExpression(context, goal)
          )
        )
        proof = ObligationProof(.error(message: message), getProps(step))
      }
      let suffices = renumberStep(
        level,
        ObligationStep(
          .suffices(sequent, proof: proof),
          ProofProps(location: step.props.location, step: step.props.step)
        )
      )
      return try simplifyStep(context, goal, suffices, time)
    case .take(let bounds):
      return try simplifyStep(
        context,
        goal,
        renumberStep(level, getTakeSuffices(context, goal, step, bounds)),
        time
      )
    case .witness(let expressions):
      return try simplifyStep(
        context,
        goal,
        renumberStep(level, getWitnessSuffices(context, goal, step, expressions)),
        time
      )
    case .pcase(let expression, let proof):
      let assertion = ObligationStep(
        .assert(
          Sequent(
            context: [getVisibleFact(context, expression, step.props.location)],
            active: try shiftExpr(1, goal)
          ),
          proof: proof
        ),
        getProps(step)
      )
      return try simplifyStep(context, goal, renumberStep(level, assertion), time)
    case .pick(let bounds, let expression, let proof):
      let existential = placeAt(
        .quant(.exists, bounds: bounds, body: expression),
        ExprProps(location: step.props.location)
      )
      let salted = getSalted(step.props.step, "ex")
      var assertProps = getProps(step)
      assertProps.step = salted
      let asserted = try simplifyStep(
        context,
        goal,
        ObligationStep(
          .assert(Sequent(context: [], active: existential), proof: proof),
          assertProps
        ),
        time
      )
      let shifted = try shiftExpr(2, existential)
      guard case .quant(_, let shiftedBounds, let shiftedBody) = shifted.core else {
        throw TlaProofError("Proof.Simplify.simplify_step/PICK")
      }
      let boundHyps = try getBoundHyps(shiftedBounds)
      let hyps =
        boundHyps + [
          getVisibleFact(asserted.context + boundHyps, shiftedBody, shiftedBody.location)
        ]
      let sufficesProof = ObligationProof(.omitted(.elsewhere), getProps(step))
      let sufficed = try simplifyStep(
        asserted.context,
        asserted.goal,
        ObligationStep(
          .suffices(
            Sequent(context: hyps, active: try shiftExpr(hyps.count, asserted.goal)),
            proof: sufficesProof
          ),
          getProps(step)
        ),
        asserted.time
      )
      return SimplifiedSteps(
        context: sufficed.context,
        goal: sufficed.goal,
        steps: asserted.steps + sufficed.steps,
        time: sufficed.time
      )
    }
  }

  private func getSalted(_ step: StepNumber?, _ salt: String) -> StepNumber {
    let label: String
    if case .named(_, let existing, _)? = step { label = existing } else { label = "_a" }
    return .named(
      level: getLevel(step), label: "\(label)\(salt)\(getUnique(counter))", isAnonymous: false
    )
  }

  private func getTakeSuffices(
    _ context: [Hyp], _ goal: Expr, _ step: ObligationStep, _ rawBounds: [ProofBound]
  ) throws -> ObligationStep {
    let bounds = expandDittoes(rawBounds)
    func stripBounds(
      _ amount: Int, _ sideFacts: [Expr], _ current: Expr, _ rest: [ProofBound]
    ) throws -> StripBoundsResult {
      guard let bound = rest.first else { return .ok(sideFacts: sideFacts, goal: current) }
      let exposed = try exposeConnective(context, current)
      guard case .quant(.forall, let exposedBounds, let exposedBody) = exposed.core,
        let goalBound = exposedBounds.first
      else {
        return .error(
          renderDoc(
            format(
              "@.@[<v2>@[<b0>%s@ %s@]@,%a@]@.",
              "Error: this TAKE step is applied to the following goal,",
              "which is not a universal formula:",
              try printExpression(context, current)
            )
          )
        )
      }
      let goalBounds = Array(expandDittoes(exposedBounds).dropFirst())
      let domain = bound.domain
      let goalDomain = goalBound.domain
      if case .noDomain = domain, case .domain(let goalDomainExpr) = goalDomain {
        return .error(
          renderDoc(
            format(
              "@.@[<b0>%s (%s)@ %s (%s \\in %a)@]@.",
              "Error: the TAKE argument",
              bound.name,
              "does not match the pattern",
              goalBound.name,
              try printExpression(context, goalDomainExpr)
            )
          )
        )
      }
      if case .domain(let domainExpr) = domain, case .noDomain = goalDomain {
        return .error(
          renderDoc(
            format(
              "@.@[<b0>%s (%s \\in %a)@ %s (%s)@]@.",
              "Error: the TAKE argument",
              bound.name,
              try printExpression(context, domainExpr),
              "does not match the pattern",
              goalBound.name
            )
          )
        )
      }
      let nextSideFacts: [Expr]
      if case .domain(let domainExpr) = domain, case .domain(let goalDomainExpr) = goalDomain,
        !(try isEqualExpr(domainExpr, goalDomainExpr))
      {
        let subset = Expr(
          .apply(operator: Expr(.internal(.subseteq)), args: [goalDomainExpr, domainExpr]),
          ExprProps(location: bound.location)
        )
        nextSideFacts = [subset] + sideFacts
      } else {
        nextSideFacts = sideFacts
      }
      let tail = Array(rest.dropFirst())
      if goalBounds.isEmpty {
        return try stripBounds(1, nextSideFacts, exposedBody, tail)
      }
      let shiftedBounds: [ProofBound]
      if rest.count == 1 {
        shiftedBounds = try goalBounds.map { item in
          try required(substituteBounds(shift(amount), [item]).1.first)
        }
      } else {
        shiftedBounds = goalBounds
      }
      return try stripBounds(
        amount &+ 1,
        nextSideFacts,
        placeAt(.quant(.forall, bounds: shiftedBounds, body: exposedBody), exposed.props),
        tail
      )
    }
    let stripped = try stripBounds(1, [], goal, bounds)
    switch stripped {
    case .error(let message):
      return ObligationStep(
        .suffices(
          Sequent(
            context: [getFact(getTrue(goal.props), .visible, .now, step.props.location)],
            active: goal),
          proof: ObligationProof(.error(message: message), getProps(step))
        ),
        getProps(step)
      )
    case .ok(let sideFacts, let strippedGoal):
      var unique: [Expr] = []
      for item in sideFacts where !(try unique.contains(where: { try isEqualExpr(item, $0) })) {
        unique.append(item)
      }
      var facts: [Expr] = [placeAt(.ix(2), ExprProps(location: step.props.location))]
      for item in unique { facts.append(try shiftExpr(2, item)) }
      return ObligationStep(
        .suffices(
          Sequent(context: try getBoundHyps(bounds), active: strippedGoal),
          proof: ObligationProof(.by(Usable(facts: facts, defs: []), isOnly: true), getProps(step))
        ),
        getProps(step)
      )
    }
  }

  private func getWitnessSuffices(
    _ context: [Hyp], _ goal: Expr, _ step: ObligationStep, _ expressions: [Expr]
  ) throws -> ObligationStep {
    var sideFacts: [Expr] = []
    var error = ""
    var current = goal
    for witness in expressions {
      let exposed = try exposeConnective(context, current)
      guard case .quant(.exists, let bounds, let body) = exposed.core, let first = bounds.first
      else {
        if error.isEmpty {
          error = renderDoc(
            format(
              "@.@[<v2>@[<b0>%s@ %s@]@,%a@]@.",
              "Error: this WITNESS step is applied to the following goal,",
              "which is not an existential formula:",
              try printExpression(context, exposed)
            )
          )
        }
        current = exposed
        break
      }
      let rest = Array(bounds.dropFirst())
      let next: Expr
      if rest.isEmpty {
        next = body
      } else {
        next = placeAt(
          .quant(.exists, bounds: try getRemainingBounds(first, rest), body: body),
          exposed.props
        )
      }
      var value = witness
      if case .domain(let domain) = first.domain {
        let membership = try exposeConnective(context, witness)
        if isBinary(membership, .mem), case .apply(_, let args) = membership.core, args.count >= 2 {
          let term = args[0]
          let termDomain = args[1]
          if !(try isEqualExpr(termDomain, domain)) {
            sideFacts.append(applyBuiltin(.subseteq, [termDomain, domain], termDomain.props))
          }
          sideFacts.append(membership)
          value = term
        } else {
          if error.isEmpty {
            error = renderDoc(
              format(
                "@.@[<b0>%s (%a)@ %s (%s \\in %a)@]@.",
                "Error: the WITNESS argument",
                try printExpression(context, membership),
                "does not match the pattern",
                first.name,
                try printExpression(context, domain)
              )
            )
          }
          value = membership
        }
      }
      let unprimable = applyBuiltin(.unprimable, [value], value.props)
      current = try substituteExpr(consSubstitution(unprimable, shift(0)), next)
    }
    let proof =
      error.isEmpty
      ? try getWitnessProof(step, sideFacts)
      : ObligationProof(.error(message: error), getProps(step))
    return ObligationStep(
      .suffices(Sequent(context: [], active: current), proof: proof),
      getProps(step)
    )
  }
}

func createSimplifier(_ counter: Counter) -> ([Hyp], Expr, ObligationProof, Time) throws ->
  ObligationProof
{
  Simplifier(counter).simplify
}
