/// tla-ts src/obligations/anonymize.ts

nonisolated(unsafe) private let dummyFact = Hyp(
  .fact(
    FactHyp(
      expression: Expr(.at(isExcept: false)), visibility: .visible, time: .always, useLocation: nil)
  ))

private let anonSelectorFailures = [
  "Number": "1NUM", "Down": "1DOWN", "At": "1AT", "Instance": "1INST", "Left": "1", "Right": "1",
]

nonisolated(unsafe) private let badExpression = Expr(.opaque("$badexp"))

private func withLocus(_ expression: Expr, _ from: Expr) -> Expr {
  guard let location = from.location else { return expression }
  var props = expression.props
  props.location = location
  return Expr(expression.core, props)
}

private struct AnonContext {
  var warnedSteps: [String]
  var scope: ProofScope?
}

struct AnonymizerOptions {
  var isRecursionOpaque: Bool? = nil
}

final class Anonymizer {
  typealias ExpandInstance = (ProofScope?, Defn) throws -> [Defn]
  private let getStepLabel: () throws -> String
  private let expandInstance: ExpandInstance
  private let onWarning: Warn
  private let options: AnonymizerOptions
  private var currentAt: (expression: Expr, size: Int)?

  init(
    getStepLabel: @escaping () throws -> String,
    expandInstance: @escaping ExpandInstance,
    onWarning: @escaping Warn,
    options: AnonymizerOptions
  ) {
    self.getStepLabel = getStepLabel
    self.expandInstance = expandInstance
    self.onWarning = onWarning
    self.options = options
  }

  func expr(_ scope: ProofScope?, _ expression: Expr) throws -> Expr {
    try anonymizeExpr(getContext(scope), expression)
  }

  func defn(_ scope: ProofScope?, _ definition: Defn) throws -> Defn {
    try anonymizeDefn(getContext(scope), definition)
  }

  func sequent(_ scope: ProofScope?, _ item: Sequent) throws -> Sequent {
    try anonymizeSequent(getContext(scope), item).1
  }

  func usable(_ scope: ProofScope?, _ item: Usable) throws -> Usable {
    try anonymizeUsable(getContext(scope), item)
  }

  func proof(_ scope: ProofScope?, _ item: ObligationProof) throws -> ObligationProof {
    try anonymizeProof(getContext(scope), item)
  }

  private func getContext(_ scope: ProofScope?) -> AnonContext {
    AnonContext(warnedSteps: [], scope: scope)
  }

  private func getSize(_ context: AnonContext) -> Int {
    context.scope?.size ?? 0
  }

  private func anonymizeExpr(_ context: AnonContext, _ expression: Expr) throws -> Expr {
    if case .at(true) = expression.core {
      guard let currentAt else { return expression }
      return try shiftExpr(getSize(context) - currentAt.size, currentAt.expression)
    }
    if case .except(let function, let specs) = expression.core {
      let base = try anonymizeExpr(context, function)
      var result = base
      for spec in specs {
        let (path, trail) = try mapAccumulate(result, spec.trail) { current, point in
          switch point {
          case .dot(let field):
            return (placeAt(.dot(current, field: field), current.props), point)
          case .apply(let pointExpression):
            let key = try anonymizeExpr(context, pointExpression)
            return (placeAt(.fcnApp(function: current, args: [key]), current.props), .apply(key))
          }
        }
        let saved = currentAt
        currentAt = (expression: path, size: getSize(context))
        let value: Expr
        do {
          defer { currentAt = saved }
          value = try anonymizeExpr(context, spec.value)
        }
        result = placeAt(
          .except(function: result, specs: [ExceptSpec(trail: trail, value: value)]),
          expression.props)
      }
      return result
    }
    return try anonymizeCore(context, expression)
  }

  private func createAnonApply(_ index: Int, _ args: [Expr], _ from: Expr) -> Expr {
    let indexed = placeAt(.ix(index), from.props)
    return args.isEmpty ? indexed : placeAt(.apply(operator: indexed, args: args), from.props)
  }

  private func createStandardForm(
    _ index: Int, _ whereDefined: WhereDefined, _ body: Expr, _ args: [Expr],
    _ from: Expr
  ) throws -> Expr {
    guard case .builtin = whereDefined else {
      return createAnonApply(index, args, from)
    }
    let shifted = try shiftExpr(index, body)
    if args.isEmpty {
      return Expr(
        shifted.core,
        ExprProps(
          location: from.location ?? shifted.location, isAtomic: from.isAtomic || shifted.isAtomic))
    }
    return placeAt(try normalizeApply(shifted, args), from.props)
  }

  private func resolveName(
    _ context: AnonContext, _ name: String, _ args: [Expr], _ from: Expr
  ) throws -> Expr {
    guard let found = findNamed(context.scope, name) else {
      let message = "Operator \"\(name)\" not found"
      try warnError(onWarning, from.location, message)
      throw TlaProofError(message, failure: "Expr.Anon: 4")
    }
    let index = found.depth + 1
    switch found.hyp.core {
    case .defn(let hyp):
      switch hyp.definition.core {
      case .operator(_, let body, _):
        return try createStandardForm(index, hyp.whereDefined, body, args, from)
      case .recursive:
        if options.isRecursionOpaque == true { return createAnonApply(index, args, from) }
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
      return placeAt(.ix(index), from.props)
    case .fact:
      throw TlapmBugError(
        "File \"src/expr/e_anon.ml\", line 230, characters 24-36: Assertion failed")
    }
  }

  private func resolveBang(
    _ context: AnonContext, _ prefix: String, _ args: [Expr], _ selectors: [ProofSelector],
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
      if selector != nil {
        onWarning(getErrorNote(from.location, message))
      }
      onWarning(getErrorSetting(from.location, message))
      let failure: String
      switch selector {
      case .number: failure = anonSelectorFailures["Number"] ?? "undefined"
      case .down: failure = anonSelectorFailures["Down"] ?? "undefined"
      case .at: failure = anonSelectorFailures["At"] ?? "undefined"
      case .instance: failure = anonSelectorFailures["Instance"] ?? "undefined"
      case .left: failure = anonSelectorFailures["Left"] ?? "undefined"
      case .right: failure = anonSelectorFailures["Right"] ?? "undefined"
      case .label: failure = "undefined"
      case nil: failure = "1EMPTY"
      }
      throw TlaProofError(message, failure: "Expr.Anon: \(failure)")
    }
    let hyp = found.hyp
    let body: Expr?
    let whereDefined: WhereDefined?
    if case .defn(let defn) = hyp.core {
      whereDefined = defn.whereDefined
      switch defn.definition.core {
      case .operator(_, let inner, _), .bpragma(_, let inner, _): body = inner
      default: body = nil
      }
    } else {
      body = nil
      whereDefined = nil
    }
    guard let body, let whereDefined else {
      onWarning(
        getErrorNote(
          from.location,
          "invalid subexpression reference in:  \(renderDoc(try printExpression([], from)))"))
      onWarning(getErrorSetting(from.location, "invalid subexpression reference"))
      throw TlaProofError("invalid subexpression reference", failure: "Expr.Anon: 3")
    }
    let index = found.depth + 1
    if selectors.isEmpty && isInstance {
      if args.isEmpty { return placeAt(.ix(index), from.props) }
      return try createStandardForm(index, whereDefined, body, args, from)
    }
    let shiftedBody = withLocus(try shiftExpr(index, body), from)
    let hyps = getScopeHyps(context.scope)
    let resolved = try resolveSubexpression(onWarning, hyps, shiftedBody, args, selectors)
    return withLocus(resolved, from)
  }

  private func anonymizeCore(_ context: AnonContext, _ expression: Expr) throws -> Expr {
    switch expression.core {
    case .bang(let inner, let selectors):
      if case .apply(let operatorExpr, let innerArgs) = inner.core,
        case .opaque(let name) = operatorExpr.core
      {
        let mappedSelectors = try selectors.map { selector in
          try mapSelectorArgs(selector) { try anonymizeExpr(context, $0) }
        }
        let args = try innerArgs.map { try anonymizeExpr(context, $0) }
        let bangContext = getContext(context.scope)
        return try resolveBang(bangContext, name, args, mappedSelectors, false, expression)
      }
      let wrapped = placeAt(.apply(operator: inner, args: []), inner.props)
      return try anonymizeExpr(
        context,
        expression.with(.bang(wrapped, selectors: selectors)))
    case .apply(let operatorExpr, let args):
      if case .opaque(let name) = operatorExpr.core {
        if context.warnedSteps.contains(name) {
          onWarning(
            ObligationWarning(
              text:
                "\(getLocusPrefix(expression.location))Warning: \(name) does not introduce any assumptions. It does not make sense to use it here.\n",
              channel: .toolbox, locus: nil))
          return getTrue(expression.props)
        }
        let mapped = try args.map { try anonymizeExpr(context, $0) }
        return try resolveName(context, name, mapped, expression)
      }
      return try visit(context, expression)
    case .opaque:
      return try anonymizeExpr(
        context, placeAt(.apply(operator: expression, args: []), expression.props))
    case .parens(let inner, let form):
      if case .syntax = form { return try anonymizeExpr(context, inner) }
      let mapped = try anonymizeExpr(context, inner)
      let mappedForm = try anonymizeParenForm(context, form)
      return expression.with(.parens(mapped, form: mappedForm))
    default:
      return try visit(context, expression)
    }
  }

  private func anonymizeParenForm(
    _ context: AnonContext, _ form: ParenForm
  ) throws -> ParenForm {
    guard case .nlabel(let label, let names, let location) = form else { return form }
    var indices: [ProofLabelIndex] = []
    for name in names {
      guard let found = findNamed(context.scope, name) else {
        let message = "Identifier \"\(name)\" in label parameters not found"
        try warnError(onWarning, location, message)
        throw TlaProofError(message, failure: "Expr.Anon")
      }
      indices.append(ProofLabelIndex(name: name, index: found.depth + 1))
    }
    return .xlabel(label: label, indices: indices)
  }

  private func withScope(_ context: AnonContext, _ scope: ProofScope?) -> AnonContext {
    AnonContext(warnedSteps: context.warnedSteps, scope: scope)
  }

  private func adjoinContext(_ context: AnonContext, _ hyp: Hyp) -> AnonContext {
    withScope(context, adjoin(context.scope, hyp))
  }

  private func adjoinBounds(_ context: AnonContext, _ items: [ProofBound]) -> AnonContext {
    withScope(context, adjoinAll(context.scope, items.map(getBoundFresh)))
  }

  private func anonymizeBounds(
    _ context: AnonContext, _ items: [ProofBound]
  ) throws -> (AnonContext, [ProofBound]) {
    let mapped = try mapBoundDomains(items) { try anonymizeExpr(context, $0) }
    return (adjoinBounds(context, mapped), mapped)
  }

  private func visit(_ context: AnonContext, _ expression: Expr) throws -> Expr {
    if case .sequent(let sequent) = expression.core {
      let mapped = try anonymizeSequent(context, sequent).1
      return expression.with(.sequent(mapped))
    }
    if case .letIn(let definitions, let body) = expression.core {
      let (inner, mappedDefinitions) = try anonymizeDefns(context, definitions)
      let mappedBody = try anonymizeExpr(inner, body)
      return expression.with(.letIn(definitions: mappedDefinitions, body: mappedBody))
    }
    return try mapScoped(context, expression, anonymizeExpr, adjoinContext)
  }

  private func anonymizeDefn(_ context: AnonContext, _ definition: Defn) throws -> Defn {
    switch definition.core {
    case .operator(let name, let body, let shouldBindSelf):
      // Deviation from tlapm: Binding an imported function twice can redirect it to a different definition.
      if !shouldBindSelf {
        return definition.with(
          .operator(
            name: name, body: try anonymizeExpr(context, body), shouldBindSelf: shouldBindSelf))
      }
      return try anonymizeBoundDefn(context, name, body, definition.location)
    case .bpragma(let name, let body, let methods):
      return definition.with(
        .bpragma(name: name, body: try anonymizeExpr(context, body), methods: methods))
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
    let isRecursive = !(try isEqualExpr(substituted, inner))
    let mappedBody: Expr
    if isRecursive {
      mappedBody = placeAt(
        .choose(
          name: name, domain: nil,
          body: applyBuiltin(.eq, [placeAt(.ix(1), inner.props), inner], inner.props)),
        inner.props)
    } else {
      mappedBody = try shiftExpr(-1, inner)
    }
    return Defn(.operator(name: name, body: mappedBody, shouldBindSelf: false), location)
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
      if case .instance = definition.core {
        let expanded = try expandInstance(current.scope, definition)
        queue.insert(contentsOf: expanded, at: index + 1)
        index += 1
        continue
      }
      let result = try anonymizeDefn(current, definition)
      var hyp = getLocalDefn(result)
      if case .defn(var defn) = hyp.core {
        defn.isConstnessUnset = true
        hyp = hyp.with(.defn(defn))
      }
      current = adjoinContext(current, hyp)
      mapped.append(result)
      index += 1
    }
    return (current, mapped)
  }

  private func anonymizeHyp(_ context: AnonContext, _ item: Hyp) throws -> (AnonContext, Hyp) {
    let mapped: Hyp
    switch item.core {
    case .fresh(var fresh):
      if let domain = fresh.domain {
        fresh.domain = try anonymizeExpr(context, domain)
        mapped = item.with(.fresh(fresh))
      } else {
        mapped = item
      }
    case .flex:
      mapped = item
    case .defn(var defn):
      defn.definition = try anonymizeDefn(context, defn.definition)
      mapped = item.with(.defn(defn))
    case .fact(var fact):
      let expression = try anonymizeExpr(context, fact.expression)
      fact.expression = expression
      fact.time = getTime(context.scope, expression)
      mapped = item.with(.fact(fact))
    }
    return (adjoinContext(context, mapped), mapped)
  }

  private func anonymizeSequent(
    _ context: AnonContext, _ item: Sequent
  ) throws -> (AnonContext, Sequent) {
    let (inner, hyps) = try mapAccumulate(context, item.context, anonymizeHyp)
    return (inner, Sequent(context: hyps, active: try anonymizeExpr(inner, item.active)))
  }

  private func pushWarnedStep(_ context: AnonContext, _ step: StepNumber) -> AnonContext {
    AnonContext(warnedSteps: [getStepName(step)] + context.warnedSteps, scope: context.scope)
  }

  private func adjoinStep(
    _ context: AnonContext, _ step: StepNumber, _ body: Expr, _ from: ObligationStep
  ) -> AnonContext {
    adjoinContext(
      context,
      Hyp(
        .defn(
          DefnHyp(
            definition: Defn(
              .operator(name: getStepName(step), body: body, shouldBindSelf: false),
              from.props.location),
            whereDefined: .proof(time: .always), visibility: .visible, isLocal: true,
            isConstnessUnset: true)),
        from.props.location))
  }

  private func bumpContext(_ context: AnonContext, _ count: Int) -> AnonContext {
    withScope(
      context,
      adjoinAll(context.scope, Array(repeating: dummyFact, count: count)))
  }

  private func getTupleForm(_ item: Sequent) throws -> ExprCore {
    var facts: [Expr] = []
    for (index, entry) in item.context.enumerated() {
      let amount = item.context.count - index + 1
      switch entry.core {
      case .fact(let fact):
        facts.append(try shiftExpr(amount, fact.expression))
      case .fresh(let fresh):
        guard let domain = fresh.domain else {
          facts.append(badExpression)
          continue
        }
        let membership = applyBuiltin(
          .mem, [placeAt(.ix(0), domain.props), domain], domain.props)
        facts.append(try shiftExpr(amount, membership))
      default:
        facts.append(badExpression)
      }
    }
    let elements = facts + [try shiftExpr(1, item.active)]
    return elements.count == 1 ? elements[0].core : .tuple(elements)
  }

  private func isCitable(_ step: ObligationStep) -> Bool {
    switch step.core {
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
      switch def.core {
      case .dx:
        defs.append(def)
      case .dvar(let name):
        let resolved = try anonymizeExpr(
          context, placeAt(.opaque(name), ExprProps(location: def.location)))
        guard case .ix(let index) = resolved.core else {
          onWarning(
            ObligationWarning(
              text:
                "\(getLocusPrefix(def.location))Ignored unexpandable identifier \(toJsonText(name)) in BY DEF.",
              channel: .stderr, locus: nil))
          continue
        }
        let hypKind = getScopeAt(context.scope, index - 1)?.hyp.core
        if case .defn = hypKind {
          defs.append(UseDef(core: .dx(index: index), location: def.location))
          continue
        }
        onWarning(
          ObligationWarning(
            text:
              "\(getLocusPrefix(def.location))\(toJsonText(name)) is not a definition and cannot be used in a DEF clause.",
            channel: .toolbox, locus: nil))
      }
    }
    return Usable(facts: facts, defs: defs)
  }

  private func anonymizeProof(_ context: AnonContext, _ item: ObligationProof) throws
    -> ObligationProof
  {
    switch item.core {
    case .steps(let steps, let qed):
      let (inner, mappedSteps) = try mapAccumulate(context, steps, anonymizeStep)
      let qedContext = item.props.step.map { pushWarnedStep(inner, $0) } ?? inner
      let qedProof = try anonymizeProof(qedContext, qed.proof)
      return ObligationProof(.steps(mappedSteps, qed: QedStep(qedProof, qed.props)), item.props)
    case .by(let usable, let isOnly):
      return ObligationProof(.by(try anonymizeUsable(context, usable), isOnly: isOnly), item.props)
    default:
      return item
    }
  }

  private func anonymizeStep(
    _ context: AnonContext, _ original: ObligationStep
  ) throws -> (AnonContext, ObligationStep) {
    let number: StepNumber?
    if case .unnamed(let level, _)? = original.props.step, isCitable(original) {
      number = .named(level: level, label: try getStepLabel(), isAnonymous: true)
    } else {
      number = original.props.step
    }
    guard let number else { throw TlapmBugError() }
    var props = original.props
    props.step = number
    let item = ObligationStep(original.core, props)
    switch item.core {
    case .assert(let sequent, let proof):
      let (_, mapped) = try anonymizeSequent(context, sequent)
      let assumptions = mapped.context.reduce(context) { adjoinContext($0, $1) }
      let tuple = placeAt(try getTupleForm(mapped), ExprProps(location: item.props.location))
      let withTuple = bumpContext(
        adjoinStep(bumpContext(assumptions, 1), number, tuple, item), 1)
      let inner = mapped.context.isEmpty ? pushWarnedStep(withTuple, number) : withTuple
      let result = ObligationStep(
        .assert(mapped, proof: try anonymizeProof(inner, proof)), item.props)
      let after = bumpContext(
        adjoinStep(
          context, number,
          placeAt(exprifySequent(mapped), ExprProps(location: item.props.location)), item), 1)
      return (after, result)
    case .pcase(let expression, let proof):
      let mappedExpression = try anonymizeExpr(context, expression)
      let tuple = placeAt(
        .tuple([try shiftExpr(2, mappedExpression)]), ExprProps(location: item.props.location))
      let inner = bumpContext(
        adjoinStep(bumpContext(context, 2), number, tuple, item), 1)
      let result = ObligationStep(
        .pcase(
          mappedExpression, proof: try anonymizeProof(inner, proof)), item.props)
      let after = adjoinStep(
        context, number,
        placeAt(.tuple([mappedExpression]), ExprProps(location: item.props.location)), item)
      return (bumpContext(after, 1), result)
    case .suffices(let sequent, let proof):
      let (_, mapped) = try anonymizeSequent(context, sequent)
      let fact = placeAt(
        .tuple([placeAt(exprifySequent(mapped), ExprProps(location: item.props.location))]),
        ExprProps(location: item.props.location))
      let inner = bumpContext(adjoinStep(context, number, fact, item), 1)
      let result = ObligationStep(
        .suffices(mapped, proof: try anonymizeProof(inner, proof)), item.props)
      let assumptions = mapped.context.reduce(context) { adjoinContext($0, $1) }
      let tuple = placeAt(
        .tuple([placeAt(try getTupleForm(mapped), ExprProps(location: item.props.location))]),
        ExprProps(location: item.props.location))
      let after = bumpContext(
        adjoinStep(bumpContext(assumptions, 1), number, tuple, item), 1)
      return (after, result)
    case .have(let expression):
      let mappedExpression = try anonymizeExpr(context, expression)
      let tuple = placeAt(
        .tuple([try shiftExpr(2, mappedExpression)]), ExprProps(location: item.props.location))
      let after = bumpContext(
        adjoinStep(bumpContext(context, 2), number, tuple, item), 1)
      let result = ObligationStep(.have(mappedExpression), item.props)
      return (after, result)
    case .take(let bounds):
      let (inner, mapped) = try anonymizeBounds(context, bounds)
      let universal = placeAt(
        .quant(.forall, bounds: mapped, body: badExpression),
        ExprProps(location: item.props.location))
      let after = bumpContext(
        adjoinStep(bumpContext(inner, 1), number, universal, item), 1)
      let result = ObligationStep(.take(mapped), item.props)
      return (after, result)
    case .witness(let expressions):
      let mapped = try expressions.map { try anonymizeExpr(context, $0) }
      let tuple = placeAt(.tuple(mapped), ExprProps(location: item.props.location))
      let after = bumpContext(
        adjoinStep(bumpContext(context, 1), number, tuple, item), 1)
      let result = ObligationStep(.witness(mapped), item.props)
      return (after, result)
    case .pick(let bounds, let expression, let proof):
      let (boundContext, mapped) = try anonymizeBounds(context, bounds)
      let mappedExpression = try anonymizeExpr(boundContext, expression)
      let existential = placeAt(
        .quant(.exists, bounds: mapped, body: mappedExpression),
        ExprProps(location: item.props.location))
      let inner = pushWarnedStep(
        bumpContext(adjoinStep(bumpContext(context, 1), number, existential, item), 1),
        number)
      let result = ObligationStep(
        .pick(
          mapped, mappedExpression,
          proof: try anonymizeProof(inner, proof)), item.props)
      let declared = adjoinBounds(bumpContext(context, 2), mapped)
      let shifted = try shiftExpr(4 + mapped.count, existential)
      let after = bumpContext(
        adjoinStep(bumpContext(declared, 2), number, shifted, item), 1)
      return (after, result)
    case .use(let usable, let isOnly):
      let mapped = try anonymizeUsable(context, usable)
      let result = ObligationStep(.use(mapped, isOnly: isOnly), item.props)
      return (bumpContext(context, mapped.facts.count), result)
    case .hide(let usable):
      let mapped = try anonymizeUsable(context, usable)
      let result = ObligationStep(.hide(mapped), item.props)
      return (context, result)
    case .define(let definitions):
      let (inner, mapped) = try anonymizeDefns(context, definitions)
      let result = ObligationStep(.define(mapped), item.props)
      return (inner, result)
    case .forget:
      return (context, item)
    }
  }
}

func createAnonymizer(
  _ getStepLabel: @escaping () throws -> String,
  _ expandInstance: @escaping Anonymizer.ExpandInstance,
  _ onWarning: @escaping Warn,
  _ options: AnonymizerOptions = AnonymizerOptions()
) -> Anonymizer {
  Anonymizer(
    getStepLabel: getStepLabel, expandInstance: expandInstance, onWarning: onWarning,
    options: options)
}
