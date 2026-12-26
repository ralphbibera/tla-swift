import Foundation

private let DUMMY_FACT = Hyp(
  kind: .fact(expression: AT_NOWHERE, visibility: .visible, time: .always, useLocation: nil))

private let BAD_EXPRESSION = Expr(.opaque("$badexp"))

private func anonymizerFailureKey(_ selector: ObligationSelector?) -> String {
  guard let selector else { return "1EMPTY" }
  switch selector {
  case .number: return "1NUM"
  case .down: return "1DOWN"
  case .at: return "1AT"
  case .instance: return "1INST"
  case .left: return "1"
  case .right: return "1"
  case .label: return "1EMPTY"
  }
}

private func withLocus(_ expression: Expr, _ from: Expr) -> Expr {
  guard let location = from.location else { return expression }
  return Expr(expression.kind, location: location, isAtomic: expression.isAtomic)
}

private func fullProps(_ proof: Proof) -> ProofProps {
  ProofProps(
    location: proof.location, step: proof.step, obligation: proof.obligation, method: proof.method,
    useLocation: proof.useLocation, isSuppressed: proof.isSuppressed,
    isEnabledAxiomsSound: proof.isEnabledAxiomsSound)
}

private func fullProps(_ step: Step) -> ProofProps {
  ProofProps(
    location: step.location, step: step.step, obligation: step.obligation, method: step.method,
    useLocation: step.useLocation, isSuppressed: step.isSuppressed,
    isEnabledAxiomsSound: step.isEnabledAxiomsSound)
}

private func copyProof(_ proof: Proof) -> Proof {
  Proof(proof.kind, props: fullProps(proof))
}

private func copyStep(_ step: Step) -> Step {
  Step(step.kind, props: fullProps(step))
}

private struct AnonContext {
  var warnedSteps: [String]
  var scope: ObligationScope?
}

final class Anonymizer {
  typealias ExpandInstance = (ObligationScope?, Defn) throws -> [Defn]
  private let getStepLabel: () -> String
  private let expandInstance: ExpandInstance
  private let onWarning: Warn
  private let isRecursionOpaque: Bool
  private var currentAt: (expression: Expr, size: Int)?

  init(
    getStepLabel: @escaping () -> String,
    expandInstance: @escaping ExpandInstance,
    onWarning: @escaping Warn,
    isRecursionOpaque: Bool = false
  ) {
    self.getStepLabel = getStepLabel
    self.expandInstance = expandInstance
    self.onWarning = onWarning
    self.isRecursionOpaque = isRecursionOpaque
  }

  func expr(_ scope: ObligationScope?, _ expression: Expr) throws -> Expr {
    try anonymizeExpr(getContext(scope), expression)
  }

  func defn(_ scope: ObligationScope?, _ definition: Defn) throws -> Defn {
    try anonymizeDefn(getContext(scope), definition)
  }

  func sequent(_ scope: ObligationScope?, _ item: Sequent) throws -> Sequent {
    try anonymizeSequent(getContext(scope), item).1
  }

  func usable(_ scope: ObligationScope?, _ item: Usable) throws -> Usable {
    try anonymizeUsable(getContext(scope), item)
  }

  func proof(_ scope: ObligationScope?, _ item: Proof) throws -> Proof {
    try anonymizeProof(getContext(scope), item)
  }

  private func getContext(_ scope: ObligationScope?) -> AnonContext {
    AnonContext(warnedSteps: [], scope: scope)
  }

  private func getSize(_ context: AnonContext) -> Int {
    context.scope?.size ?? 0
  }

  private func anonymizeExpr(_ context: AnonContext, _ expression: Expr) throws -> Expr {
    if case .at(true) = expression.kind {
      guard let currentAt else { return expression }
      return try shiftExpr(getSize(context) - currentAt.size, currentAt.expression)
    }
    if case .except(let function, let specs) = expression.kind {
      let base = try anonymizeExpr(context, function)
      var result = base
      for spec in specs {
        var path = result
        var trail: [ExceptPoint] = []
        for point in spec.trail {
          switch point {
          case .dot(let field):
            path = placeAt(.dot(path, field), from: path)
            trail.append(point)
          case .apply(let pointExpression):
            let key = try anonymizeExpr(context, pointExpression)
            path = placeAt(.fcnApp(path, [key]), from: path)
            trail.append(.apply(key))
          }
        }
        let saved = currentAt
        currentAt = (expression: path, size: getSize(context))
        let value = try anonymizeExpr(context, spec.value)
        currentAt = saved
        result = placeAt(
          .except(result, [ExceptSpec(trail: trail, value: value)]), from: expression)
      }
      return result
    }
    return try anonymizeCore(context, expression)
  }

  private func createAnonApply(_ index: Int, _ args: [Expr], _ from: Expr) -> Expr {
    let indexed = placeAt(.ix(index), from: from)
    return args.isEmpty ? indexed : placeAt(.apply(indexed, args), from: from)
  }

  private func createStandardForm(
    _ index: Int, _ whereDefined: ObligationWhereDefined, _ body: Expr, _ args: [Expr],
    _ from: Expr
  ) throws -> Expr {
    if case .builtin = whereDefined {
    } else {
      return createAnonApply(index, args, from)
    }
    let shifted = try shiftExpr(index, body)
    if args.isEmpty { return placeAt(shifted.kind, from: from) }
    return placeAt(try normalizeApply(shifted, args), from: from)
  }

  private func resolveName(
    _ context: AnonContext, _ name: String, _ args: [Expr], _ from: Expr
  ) throws -> Expr {
    guard let found = findNamed(context.scope, name) else {
      let message = "Operator \"\(name)\" not found"
      warnError(onWarning, from.location, message)
      throw TlaProofError(message, failure: "Expr.Anon: 4")
    }
    let index = found.depth + 1
    switch found.hyp.kind {
    case .defn(let definition, let whereDefined, _, _, _):
      switch definition.kind {
      case .operator(_, let body, _):
        return try createStandardForm(index, whereDefined, body, args, from)
      case .recursive:
        if isRecursionOpaque { return createAnonApply(index, args, from) }
        let message = "Recursive operators not supported by TLAPS"
        onWarning(getErrorSetting(found.hyp.location, message))
        throw TlaProofError(message, failure: "Expr.Anon: Recursive")
      default:
        return createAnonApply(index, args, from)
      }
    case .fresh:
      return createAnonApply(index, args, from)
    case .flex:
      if !args.isEmpty {
        throw TlapmBugError(
          "File \"src/expr/e_anon.ml\", line 224, characters 24-30: Assertion failed")
      }
      return placeAt(.ix(index), from: from)
    case .fact:
      throw TlapmBugError(
        "File \"src/expr/e_anon.ml\", line 230, characters 24-36: Assertion failed")
    }
  }

  private func resolveBang(
    _ context: AnonContext, _ prefix: String, _ args: [Expr], _ selectors: [ObligationSelector],
    _ isInstance: Bool, _ from: Expr
  ) throws -> Expr {
    guard let found = findNamed(context.scope, prefix) else {
      let selector = selectors.first
      if let selector, case .label(let label, let labelArgs) = selector {
        let mapped = try labelArgs.map { try anonymizeExpr(context, $0) }
        return try resolveBang(
          context, "\(prefix)!\(label)", args + mapped, Array(selectors.dropFirst()), true, from)
      }
      let message = "Operator \"\(prefix)\" not found"
      if let selector {
        _ = selector
        onWarning(getErrorNote(from.location, message))
      }
      onWarning(getErrorSetting(from.location, message))
      throw TlaProofError(
        message, failure: "Expr.Anon: \(anonymizerFailureKey(selectors.first))")
    }
    let hyp = found.hyp
    if case .defn(let definition, let whereDefined, _, _, _) = hyp.kind,
      definition.isOperatorLike
    {
      return try resolveBangFound(
        context, found.depth + 1, whereDefined, definition, args, selectors, isInstance, from)
    }
    onWarning(
      getErrorNote(
        from.location,
        "invalid subexpression reference in:  \(renderDoc(printExpression([], from)))"))
    onWarning(getErrorSetting(from.location, "invalid subexpression reference"))
    throw TlaProofError("invalid subexpression reference", failure: "Expr.Anon: 3")
  }

  private func resolveBangFound(
    _ context: AnonContext, _ index: Int, _ whereDefined: ObligationWhereDefined,
    _ definition: Defn, _ args: [Expr], _ selectors: [ObligationSelector], _ isInstance: Bool,
    _ from: Expr
  ) throws -> Expr {
    guard let body = definition.body else {
      onWarning(
        getErrorNote(
          from.location,
          "invalid subexpression reference in:  \(renderDoc(printExpression([], from)))"))
      onWarning(getErrorSetting(from.location, "invalid subexpression reference"))
      throw TlaProofError("invalid subexpression reference", failure: "Expr.Anon: 3")
    }
    if selectors.isEmpty && isInstance {
      if args.isEmpty { return placeAt(.ix(index), from: from) }
      return try createStandardForm(index, whereDefined, body, args, from)
    }
    let shiftedBody = withLocus(try shiftExpr(index, body), from)
    let hyps = getScopeHyps(context.scope)
    let resolved = try resolveSubexpression(onWarning, hyps, shiftedBody, args, selectors)
    return withLocus(resolved, from)
  }

  private func anonymizeCore(_ context: AnonContext, _ expression: Expr) throws -> Expr {
    switch expression.kind {
    case .bang(let inner, let selectors):
      if case .apply(let operatorExpr, let innerArgs) = inner.kind,
        case .opaque(let name) = operatorExpr.kind
      {
        let mappedSelectors = try selectors.map { selector -> ObligationSelector in
          switch selector {
          case .instance(let args):
            return .instance(try args.map { try anonymizeExpr(context, $0) })
          case .label(let label, let args):
            return .label(label, try args.map { try anonymizeExpr(context, $0) })
          default:
            return selector
          }
        }
        let args = try innerArgs.map { try anonymizeExpr(context, $0) }
        let bangContext = getContext(context.scope)
        return try resolveBang(bangContext, name, args, mappedSelectors, false, expression)
      }
      let wrapped = placeAt(.apply(inner, []), from: inner)
      return try anonymizeExpr(
        context,
        Expr(.bang(wrapped, selectors), location: expression.location, isAtomic: expression.isAtomic))
    case .apply(let operatorExpr, let args):
      if case .opaque(let name) = operatorExpr.kind {
        if context.warnedSteps.contains(name) {
          onWarning(
            ObligationWarning(
              text:
                "\(getLocusPrefix(expression.location))Warning: \(name) does not introduce any assumptions. It does not make sense to use it here.\n",
              channel: .toolbox, locus: nil))
          return getTrue(expression)
        }
        let mapped = try args.map { try anonymizeExpr(context, $0) }
        return try resolveName(context, name, mapped, expression)
      }
      return try visit(context, expression)
    case .opaque:
      return try anonymizeExpr(context, placeAt(.apply(expression, []), from: expression))
    case .parens(let inner, let form):
      if case .syntax = form { return try anonymizeExpr(context, inner) }
      let mapped = try anonymizeExpr(context, inner)
      let mappedForm = try anonymizeParenForm(context, form)
      return Expr(.parens(mapped, mappedForm), location: expression.location, isAtomic: expression.isAtomic)
    default:
      return try visit(context, expression)
    }
  }

  private func anonymizeParenForm(
    _ context: AnonContext, _ form: ObligationParenForm
  ) throws -> ObligationParenForm {
    guard case .nlabel(let label, let names, let location) = form else { return form }
    var indices: [(name: String, index: Int)] = []
    for name in names {
      guard let found = findNamed(context.scope, name) else {
        let message = "Identifier \"\(name)\" in label parameters not found"
        warnError(onWarning, location, message)
        throw TlaProofError(message, failure: "Expr.Anon")
      }
      indices.append((name: name, index: found.depth + 1))
    }
    return .xlabel(label, indices)
  }

  private func withScope(_ context: AnonContext, _ scope: ObligationScope?) -> AnonContext {
    AnonContext(warnedSteps: context.warnedSteps, scope: scope)
  }

  private func adjoinContext(_ context: AnonContext, _ hyp: Hyp) -> AnonContext {
    withScope(context, adjoin(context.scope, hyp))
  }

  private func adjoinBounds(_ context: AnonContext, _ items: [ObligationBound]) -> AnonContext {
    withScope(context, adjoinAll(context.scope, items.map(getBoundFresh)))
  }

  private func anonymizeBounds(
    _ context: AnonContext, _ items: [ObligationBound]
  ) throws -> (AnonContext, [ObligationBound]) {
    var mapped: [ObligationBound] = []
    for item in items {
      var bound = item
      if case .domain(let domain) = item.domain {
        bound.domain = .domain(try anonymizeExpr(context, domain))
      }
      mapped.append(bound)
    }
    return (adjoinBounds(context, mapped), mapped)
  }

  private func visit(_ context: AnonContext, _ expression: Expr) throws -> Expr {
    if case .sequent(let sequent) = expression.kind {
      let mapped = try anonymizeSequent(context, sequent).1
      return Expr(.sequent(mapped), location: expression.location, isAtomic: expression.isAtomic)
    }
    if case .letExpr(let definitions, let body) = expression.kind {
      let (inner, mappedDefinitions) = try anonymizeDefns(context, definitions)
      let mappedBody = try anonymizeExpr(inner, body)
      return Expr(
        .letExpr(mappedDefinitions, mappedBody), location: expression.location,
        isAtomic: expression.isAtomic)
    }
    var error: Error?
    let mapped = mapScoped(
      context, expression,
      { current, inner in
        if error != nil { return inner }
        do {
          return try self.anonymizeExpr(current, inner)
        } catch let caught {
          error = caught
          return inner
        }
      },
      { current, hyp in self.adjoinContext(current, hyp) })
    if let error { throw error }
    return mapped
  }

  private func anonymizeDefn(_ context: AnonContext, _ definition: Defn) throws -> Defn {
    switch definition.kind {
    case .operator(let name, let body, let shouldBindSelf):
      if !shouldBindSelf {
        return Defn(
          kind: .operator(name, try anonymizeExpr(context, body), shouldBindSelf),
          location: definition.location)
      }
      return try anonymizeBoundDefn(context, name, body, definition.location)
    case .bpragma(let name, let body, let methods):
      return Defn(
        kind: .bpragma(name, try anonymizeExpr(context, body), methods),
        location: definition.location)
    default:
      return definition
    }
  }

  private func anonymizeBoundDefn(
    _ context: AnonContext, _ name: String, _ body: Expr, _ location: Locus?
  ) throws -> Defn {
    let inner = try anonymizeExpr(adjoinContext(context, getFresh(name, .constant)), body)
    let marker = Expr(.opaque("%%%"))
    let substituted = try substituteExpr(consSubstitution(marker, shift(1)), inner)
    let isRecursive = try !isEqualExpr(substituted, inner)
    let mappedBody: Expr
    if isRecursive {
      mappedBody = placeAt(
        .choose(
          name, nil,
          applyBuiltin(.eq, [placeAt(.ix(1), from: inner), inner], from: inner)),
        from: inner)
    } else {
      mappedBody = try shiftExpr(-1, inner)
    }
    return Defn(kind: .operator(name, mappedBody, false), location: location)
  }

  private func anonymizeDefns(
    _ context: AnonContext, _ definitions: [Defn]
  ) throws -> (AnonContext, [Defn]) {
    var current = context
    var queue = definitions
    var mapped: [Defn] = []
    var index = 0
    while index < queue.count {
      let definition = queue[index]
      if case .instance = definition.kind {
        let expanded = try expandInstance(current.scope, definition)
        queue.insert(contentsOf: expanded, at: index + 1)
        index += 1
        continue
      }
      let result = try anonymizeDefn(current, definition)
      var hyp = getLocalDefn(result)
      if case .defn(let d, let w, let v, let l, _) = hyp.kind {
        hyp.kind = .defn(definition: d, whereDefined: w, visibility: v, isLocal: l, isConstnessUnset: true)
      }
      current = adjoinContext(current, hyp)
      mapped.append(result)
      index += 1
    }
    return (current, mapped)
  }

  private func anonymizeHyp(_ context: AnonContext, _ item: Hyp) throws -> (AnonContext, Hyp) {
    let mapped: Hyp
    switch item.kind {
    case .fresh(let name, let shape, let level, let domain, let domainVisibility):
      if let domain {
        mapped = Hyp(
          kind: .fresh(
            name: name, shape: shape, level: level,
            domain: try anonymizeExpr(context, domain), domainVisibility: domainVisibility),
          location: item.location)
      } else {
        mapped = item
      }
    case .flex:
      mapped = item
    case .defn(let original, let whereDefined, let visibility, let isLocal, let isConstnessUnset):
      let definition = try anonymizeDefn(context, original)
      mapped = Hyp(
        kind: .defn(
          definition: definition, whereDefined: whereDefined, visibility: visibility,
          isLocal: isLocal, isConstnessUnset: isConstnessUnset),
        location: item.location)
    case .fact(let expression, let visibility, _, let useLocation):
      let mappedExpression = try anonymizeExpr(context, expression)
      mapped = Hyp(
        kind: .fact(
          expression: mappedExpression, visibility: visibility,
          time: getTime(context.scope, mappedExpression), useLocation: useLocation),
        location: item.location)
    }
    return (adjoinContext(context, mapped), mapped)
  }

  private func anonymizeSequent(
    _ context: AnonContext, _ item: Sequent
  ) throws -> (AnonContext, Sequent) {
    var inner = context
    var hyps: [Hyp] = []
    for hyp in item.context {
      let (next, mapped) = try anonymizeHyp(inner, hyp)
      inner = next
      hyps.append(mapped)
    }
    return (inner, Sequent(context: hyps, active: try anonymizeExpr(inner, item.active)))
  }

  private func pushWarnedStep(_ context: AnonContext, _ step: StepNumber) -> AnonContext {
    AnonContext(warnedSteps: [getStepName(step)] + context.warnedSteps, scope: context.scope)
  }

  private func adjoinStep(
    _ context: AnonContext, _ step: StepNumber, _ body: Expr, _ from: Step
  ) -> AnonContext {
    adjoinContext(
      context,
      Hyp(
        kind: .defn(
          definition: Defn(
            kind: .operator(getStepName(step), body, false), location: from.location),
          whereDefined: .proof(.always), visibility: .visible, isLocal: true,
          isConstnessUnset: true),
        location: from.location))
  }

  private func bumpContext(_ context: AnonContext, _ count: Int) -> AnonContext {
    withScope(
      context,
      adjoinAll(context.scope, Array(repeating: DUMMY_FACT, count: count)))
  }

  private func getTupleForm(_ item: Sequent) throws -> ExprKind {
    var facts: [Expr] = []
    for (index, entry) in item.context.enumerated() {
      let amount = item.context.count - index + 1
      switch entry.kind {
      case .fact(let expression, _, _, _):
        facts.append(try shiftExpr(amount, expression))
      case .fresh(_, _, _, let domain?, _):
        let membership = applyBuiltin(
          .mem, [placeAt(.ix(0), from: domain), domain], from: domain)
        facts.append(try shiftExpr(amount, membership))
      default:
        facts.append(BAD_EXPRESSION)
      }
    }
    let elements = facts + [try shiftExpr(1, item.active)]
    return elements.count == 1 ? elements[0].kind : .tuple(elements)
  }

  private func isCitable(_ step: Step) -> Bool {
    switch step.kind {
    case .use, .hide, .define:
      return false
    default:
      return true
    }
  }

  private func anonymizeUsable(_ context: AnonContext, _ item: Usable) throws -> Usable {
    let facts = try item.facts.map { try anonymizeExpr(context, $0) }
    var defs: [UseDef] = []
    for def in item.defs {
      switch def.kind {
      case .dx:
        defs.append(def)
      case .dvar(let name):
        let resolved = try anonymizeExpr(
          context, Expr(.opaque(name), location: def.location))
        guard case .ix(let index) = resolved.kind else {
          onWarning(
            ObligationWarning(
              text:
                "\(getLocusPrefix(def.location))Ignored unexpandable identifier \(jsonString(name)) in BY DEF.",
              channel: .stderr, locus: nil))
          continue
        }
        let hypKind = getScopeAt(context.scope, index - 1)?.hyp.kind
        if case .defn = hypKind {
          defs.append(UseDef(kind: .dx(index), location: def.location))
          continue
        }
        onWarning(
          ObligationWarning(
            text:
              "\(getLocusPrefix(def.location))\(jsonString(name)) is not a definition and cannot be used in a DEF clause.",
            channel: .toolbox, locus: nil))
      }
    }
    return Usable(facts: facts, defs: defs)
  }

  private func anonymizeProof(_ context: AnonContext, _ item: Proof) throws -> Proof {
    switch item.kind {
    case .steps(let steps, let qed):
      var inner = context
      var mappedSteps: [Step] = []
      for step in steps {
        let (next, mapped) = try anonymizeStep(inner, step)
        inner = next
        mappedSteps.append(mapped)
      }
      let qedContext = item.step.map { pushWarnedStep(inner, $0) } ?? inner
      let qedProof = try anonymizeProof(qedContext, qed.proof)
      let result = copyProof(item)
      result.kind = .steps(
        steps: mappedSteps,
        qed: QedStep(
          proof: qedProof, location: qed.location, step: qed.step, method: qed.method,
          isSuppressed: qed.isSuppressed))
      return result
    case .by(let usable, let isOnly):
      let result = copyProof(item)
      result.kind = .by(usable: try anonymizeUsable(context, usable), isOnly: isOnly)
      return result
    default:
      return item
    }
  }

  private func anonymizeStep(
    _ context: AnonContext, _ original: Step
  ) throws -> (AnonContext, Step) {
    let number: StepNumber?
    if case .unnamed(let level, _)? = original.step, isCitable(original) {
      number = .named(level: level, label: getStepLabel(), isAnonymous: true)
    } else {
      number = original.step
    }
    guard let number else { throw TlapmBugError() }
    let item = copyStep(original)
    item.step = number
    switch item.kind {
    case .assert(let sequent, let proof):
      let (_, mapped) = try anonymizeSequent(context, sequent)
      let assumptions = mapped.context.reduce(context) { adjoinContext($0, $1) }
      let tuple = placeAt(try getTupleForm(mapped), location: item.location)
      let withTuple = bumpContext(
        adjoinStep(bumpContext(assumptions, 1), number, tuple, item), 1)
      let inner = mapped.context.isEmpty ? pushWarnedStep(withTuple, number) : withTuple
      let result = copyStep(item)
      result.kind = .assert(sequent: mapped, proof: try anonymizeProof(inner, proof))
      let after = bumpContext(
        adjoinStep(
          context, number, placeAt(exprifySequent(mapped), location: item.location), item), 1)
      return (after, result)
    case .pcase(let expression, let proof):
      let mappedExpression = try anonymizeExpr(context, expression)
      let tuple = placeAt(.tuple([try shiftExpr(2, mappedExpression)]), location: item.location)
      let inner = bumpContext(
        adjoinStep(bumpContext(context, 2), number, tuple, item), 1)
      let result = copyStep(item)
      result.kind = .pcase(
        expression: mappedExpression, proof: try anonymizeProof(inner, proof))
      let after = adjoinStep(
        context, number, placeAt(.tuple([mappedExpression]), location: item.location), item)
      return (bumpContext(after, 1), result)
    case .suffices(let sequent, let proof):
      let (_, mapped) = try anonymizeSequent(context, sequent)
      let fact = placeAt(
        .tuple([placeAt(exprifySequent(mapped), location: item.location)]), location: item.location)
      let inner = bumpContext(adjoinStep(context, number, fact, item), 1)
      let result = copyStep(item)
      result.kind = .suffices(sequent: mapped, proof: try anonymizeProof(inner, proof))
      let assumptions = mapped.context.reduce(context) { adjoinContext($0, $1) }
      let tuple = placeAt(
        .tuple([placeAt(try getTupleForm(mapped), location: item.location)]), location: item.location)
      let after = bumpContext(
        adjoinStep(bumpContext(assumptions, 1), number, tuple, item), 1)
      return (after, result)
    case .have(let expression):
      let mappedExpression = try anonymizeExpr(context, expression)
      let tuple = placeAt(.tuple([try shiftExpr(2, mappedExpression)]), location: item.location)
      let after = bumpContext(
        adjoinStep(bumpContext(context, 2), number, tuple, item), 1)
      let result = copyStep(item)
      result.kind = .have(expression: mappedExpression)
      return (after, result)
    case .take(let bounds):
      let (inner, mapped) = try anonymizeBounds(context, bounds)
      let universal = placeAt(
        .quant(.forall, mapped, BAD_EXPRESSION), location: item.location)
      let after = bumpContext(
        adjoinStep(bumpContext(inner, 1), number, universal, item), 1)
      let result = copyStep(item)
      result.kind = .take(bounds: mapped)
      return (after, result)
    case .witness(let expressions):
      let mapped = try expressions.map { try anonymizeExpr(context, $0) }
      let tuple = placeAt(.tuple(mapped), location: item.location)
      let after = bumpContext(
        adjoinStep(bumpContext(context, 1), number, tuple, item), 1)
      let result = copyStep(item)
      result.kind = .witness(expressions: mapped)
      return (after, result)
    case .pick(let bounds, let expression, let proof):
      let (boundContext, mapped) = try anonymizeBounds(context, bounds)
      let mappedExpression = try anonymizeExpr(boundContext, expression)
      let existential = placeAt(
        .quant(.exists, mapped, mappedExpression), location: item.location)
      let inner = pushWarnedStep(
        bumpContext(adjoinStep(bumpContext(context, 1), number, existential, item), 1),
        number)
      let result = copyStep(item)
      result.kind = .pick(
        bounds: mapped, expression: mappedExpression,
        proof: try anonymizeProof(inner, proof))
      let declared = adjoinBounds(bumpContext(context, 2), mapped)
      let shifted = try shiftExpr(4 + mapped.count, existential)
      let after = bumpContext(
        adjoinStep(bumpContext(declared, 2), number, shifted, item), 1)
      return (after, result)
    case .use(let usable, let isOnly):
      let mapped = try anonymizeUsable(context, usable)
      let result = copyStep(item)
      result.kind = .use(usable: mapped, isOnly: isOnly)
      return (bumpContext(context, mapped.facts.count), result)
    case .hide(let usable):
      let mapped = try anonymizeUsable(context, usable)
      let result = copyStep(item)
      result.kind = .hide(usable: mapped)
      return (context, result)
    case .define(let definitions):
      let (inner, mapped) = try anonymizeDefns(context, definitions)
      let result = copyStep(item)
      result.kind = .define(definitions: mapped)
      return (inner, result)
    case .forget:
      return (context, item)
    }
  }
}

func createAnonymizer(
  _ getStepLabel: @escaping () -> String,
  _ expandInstance: @escaping Anonymizer.ExpandInstance,
  _ onWarning: @escaping Warn,
  isRecursionOpaque: Bool = false
) -> Anonymizer {
  Anonymizer(
    getStepLabel: getStepLabel, expandInstance: expandInstance, onWarning: onWarning,
    isRecursionOpaque: isRecursionOpaque)
}
