/// tla-ts src/tableau.ts, lines 6-721

final class LiveBoolean: Sendable {
  let kind = "Boolean"
  let value: Bool

  init(_ value: Bool) {
    self.value = value
  }
}

final class LiveState {
  let kind = "State"
  let expression: Expression
  let scope: Scope?

  init(_ expression: Expression, _ scope: Scope?) {
    self.expression = expression
    self.scope = scope
  }
}

final class LiveEnabled {
  let kind = "Enabled"
  let step: Expression
  let scope: Scope?

  init(_ step: Expression, _ scope: Scope?) {
    self.step = step
    self.scope = scope
  }
}

final class LiveAction {
  let kind = "Action"
  let expression: Expression
  let `subscript`: Expression?
  let subscriptVariables: [Int]?
  let scope: Scope?
  var enabled: LiveEnabled?

  init(
    _ expression: Expression, _ `subscript`: Expression?, _ subscriptVariables: [Int]?,
    _ scope: Scope?, _ enabled: LiveEnabled? = nil
  ) {
    self.expression = expression
    self.`subscript` = `subscript`
    self.subscriptVariables = subscriptVariables
    self.scope = scope
    self.enabled = enabled
  }
}

final class LiveUnary {
  enum Kind: String {
    case not = "Not"
    case always = "Always"
    case eventually = "Eventually"
    case next = "Next"
  }

  let kind: Kind
  let body: LiveExpression

  init(_ kind: Kind, _ body: LiveExpression) {
    self.kind = kind
    self.body = body
  }
}

final class LiveJunction {
  enum Kind: String {
    case and = "And"
    case or = "Or"
  }

  let kind: Kind
  let operands: [LiveExpression]

  init(_ kind: Kind, _ operands: [LiveExpression]) {
    self.kind = kind
    self.operands = operands
  }
}

enum LiveExpression {
  case boolean(LiveBoolean)
  case state(LiveState)
  case enabled(LiveEnabled)
  case action(LiveAction)
  case unary(LiveUnary)
  case junction(LiveJunction)

  fileprivate var reference: AnyObject {
    switch self {
    case .boolean(let boolean): return boolean
    case .state(let state): return state
    case .enabled(let enabled): return enabled
    case .action(let action): return action
    case .unary(let unary): return unary
    case .junction(let junction): return junction
    }
  }
}

struct TableauNode {
  let particle: [LiveExpression]
  var successors: [Int]
  let statePredicates: [LiveExpression]
}

struct Tableau {
  let nodes: [TableauNode]
  let initialCount: Int
}

struct ErrorModel {
  let eventuallyAlways: [Int]
  let infinitelyOftenStates: [Int]
  let infinitelyOftenActions: [Int]
}

struct Solution {
  let tableau: Tableau?
  let promises: [LiveUnary]
  let stateChecks: [LiveExpression]
  let actionChecks: [LiveExpression]
  let actionKeys: [String]
  let models: [ErrorModel]
  let isFulfilling: ([LiveExpression], LiveUnary) -> Bool
}

private typealias GetTermKey = (LiveExpression) -> String

private final class Classification {
  var eventuallyAlways: [LiveExpression]
  var infinitelyOftenStates: [LiveExpression]
  var infinitelyOftenActions: [LiveExpression]
  var formulas: [LiveExpression]

  init(
    _ eventuallyAlways: [LiveExpression], _ infinitelyOftenStates: [LiveExpression],
    _ infinitelyOftenActions: [LiveExpression], _ formulas: [LiveExpression]
  ) {
    self.eventuallyAlways = eventuallyAlways
    self.infinitelyOftenStates = infinitelyOftenStates
    self.infinitelyOftenActions = infinitelyOftenActions
    self.formulas = formulas
  }
}

private final class SolutionGroup {
  let formula: LiveExpression?
  var classifications: [Classification]

  init(_ formula: LiveExpression?, _ classifications: [Classification]) {
    self.formula = formula
    self.classifications = classifications
  }
}

private struct Triple {
  let whole: LiveExpression
  let first: LiveExpression
  let second: LiveExpression
}

private let maximumDisjuncts = 2_147_483_647

private let `true` = LiveBoolean(true)
private let `false` = LiveBoolean(false)

func createBoolean(_ isTrue: Bool) -> LiveBoolean {
  isTrue ? `true` : `false`
}

private func isAtom(_ expression: LiveExpression) -> Bool {
  switch expression {
  case .state, .enabled, .action: return true
  default: return false
  }
}

private func isStateAtom(_ expression: LiveExpression) -> Bool {
  switch expression {
  case .state, .enabled, .boolean: return true
  default: return false
  }
}

func createUnary(_ kind: LiveUnary.Kind, _ body: LiveExpression) -> LiveUnary {
  LiveUnary(kind, body)
}

func createPair(
  _ kind: LiveJunction.Kind, _ left: LiveExpression, _ right: LiveExpression
) -> LiveJunction {
  LiveJunction(kind, [left, right])
}

func createJunction(_ kind: LiveJunction.Kind, _ operands: [LiveExpression]) -> LiveJunction {
  LiveJunction(
    kind,
    operands.flatMap { operand in
      if case .junction(let junction) = operand, junction.kind == kind {
        return createJunction(kind, junction.operands).operands
      }
      return [operand]
    })
}

func getLiveLevel(_ expression: LiveExpression) -> Int {
  switch expression {
  case .boolean:
    return constantLevel
  case .state, .enabled:
    return variableLevel
  case .action:
    return actionLevel
  case .unary(let unary):
    switch unary.kind {
    case .next:
      return actionLevel
    case .not:
      return getLiveLevel(unary.body)
    case .always, .eventually:
      return temporalLevel
    }
  case .junction(let junction):
    var level = constantLevel
    for operand in junction.operands {
      level = max(level, getLiveLevel(operand))
    }
    return level
  }
}

private func containsAction(_ expression: LiveExpression) -> Bool {
  switch expression {
  case .action:
    return true
  case .boolean, .state, .enabled:
    return false
  case .unary(let unary):
    return containsAction(unary.body)
  case .junction(let junction):
    return junction.operands.contains(where: containsAction)
  }
}

private func createTermKeys() -> GetTermKey {
  let termKeys = WeakMap<AnyObject, String>()
  var atomCount = 0
  func getTermKey(_ expression: LiveExpression) -> String {
    let cached = termKeys.get(expression.reference)
    if let cached { return cached }
    let key: String = {
      switch expression {
      case .boolean(let boolean):
        return String(boolean.value)
      case .state, .enabled, .action:
        defer { atomCount += 1 }
        return "#\(atomCount)"
      case .junction(let junction):
        return
          "\(junction.kind.rawValue)(\(junction.operands.map(getTermKey).joined(separator: ",")))"
      case .unary(let unary):
        return "\(unary.kind.rawValue)(\(getTermKey(unary.body)))"
      }
    }()
    termKeys.set(expression.reference, key)
    return key
  }
  return getTermKey
}

private func isEqual(
  _ left: LiveExpression, _ right: LiveExpression, _ getTermKey: GetTermKey
) -> Bool {
  left.reference === right.reference || getTermKey(left) == getTermKey(right)
}

private func isMember(
  _ items: [LiveExpression], _ expression: LiveExpression, _ getTermKey: GetTermKey
) -> Bool {
  let key = getTermKey(expression)
  return items.contains(where: { item in
    item.reference === expression.reference || getTermKey(item) == key
  })
}

private func getDual(_ kind: LiveJunction.Kind) -> LiveJunction.Kind {
  kind == .and ? .or : .and
}

private func pushNegation(_ expression: LiveExpression, _ isNegated: Bool) -> LiveExpression {
  switch expression {
  case .boolean(let boolean):
    return isNegated ? .boolean(createBoolean(!boolean.value)) : expression
  case .state, .enabled, .action:
    return isNegated ? .unary(createUnary(.not, expression)) : expression
  case .unary(let unary) where unary.kind == .next:
    return isNegated ? .unary(createUnary(.not, expression)) : expression
  case .unary(let unary) where unary.kind == .not:
    return pushNegation(unary.body, !isNegated)
  case .junction(let junction):
    return .junction(
      createJunction(
        isNegated ? getDual(junction.kind) : junction.kind,
        junction.operands.map { operand in pushNegation(operand, isNegated) }
      ))
  case .unary(let unary):
    let kind: LiveUnary.Kind = isNegated == (unary.kind == .always) ? .eventually : .always
    return .unary(createUnary(kind, pushNegation(unary.body, isNegated)))
  }
}

private func negate(_ expression: LiveExpression) -> LiveExpression {
  switch expression {
  case .boolean(let boolean):
    return .boolean(createBoolean(!boolean.value))
  case .unary(let unary) where unary.kind == .not:
    return unary.body
  case .junction(let junction):
    return .junction(createJunction(getDual(junction.kind), junction.operands.map(negate)))
  case .unary(let unary) where unary.kind == .always:
    return .unary(createUnary(.eventually, negate(unary.body)))
  case .unary(let unary) where unary.kind == .eventually:
    return .unary(createUnary(.always, negate(unary.body)))
  default:
    return .unary(createUnary(.not, expression))
  }
}

private func simplify(_ expression: LiveExpression) -> LiveExpression {
  switch expression {
  case .junction(let junction):
    let isAbsorbing = junction.kind == .or
    var operands: [LiveExpression] = []
    for operand in junction.operands {
      let simplified = simplify(operand)
      if case .boolean(let boolean) = simplified {
        if boolean.value == isAbsorbing { return .boolean(createBoolean(isAbsorbing)) }
      } else {
        operands.append(simplified)
      }
    }
    if operands.count == 0 { return .boolean(createBoolean(!isAbsorbing)) }
    return operands.count == 1 ? operands[0] : .junction(createJunction(junction.kind, operands))
  case .unary(let unary) where unary.kind == .not:
    let body = simplify(unary.body)
    if case .boolean(let boolean) = body { return .boolean(createBoolean(!boolean.value)) }
    return .unary(createUnary(.not, body))
  case .unary(let unary) where unary.kind == .always || unary.kind == .eventually:
    let body = simplify(unary.body)
    if case .unary(let inner) = body, inner.kind == unary.kind {
      return .unary(createUnary(unary.kind, inner.body))
    }
    return .unary(createUnary(unary.kind, body))
  default:
    return expression
  }
}

private func getInfinitelyOftenBody(_ expression: LiveExpression) -> LiveExpression? {
  if case .unary(let always) = expression, always.kind == .always,
    case .unary(let eventually) = always.body, eventually.kind == .eventually
  {
    return eventually.body
  }
  return nil
}

private func toDisjunctiveNormalForm(_ expression: LiveExpression) throws -> LiveExpression {
  switch expression {
  case .junction(let junction) where junction.kind == .and:
    var items: [LiveExpression] = []
    var total = 1
    for operand in junction.operands {
      let normal = try toDisjunctiveNormalForm(operand)
      if case .junction(let conjunction) = normal, conjunction.kind == .and {
        items.append(contentsOf: conjunction.operands)
        continue
      }
      if case .junction(let disjunction) = normal, disjunction.kind == .or {
        total *= disjunction.operands.count
        if total > maximumDisjuncts {
          throw TlaEvaluationError(deferred: {
            "TLC cannot handle the temporal formula because it exceeds the maximum supported size in disjunctive normal form."
          })
        }
      }
      items.append(normal)
    }
    if total == 1 { return .junction(LiveJunction(.and, items)) }
    var conjunctions = Array(repeating: [LiveExpression](), count: total)
    var groups = 1
    var `repeat` = Double(total)
    for item in items {
      guard case .junction(let disjunction) = item, disjunction.kind == .or else {
        for index in conjunctions.indices { conjunctions[index].append(item) }
        continue
      }
      `repeat` /= Double(disjunction.operands.count)
      var position = 0
      for _ in 0..<groups {
        for operand in disjunction.operands {
          var copy = 0
          while Double(copy) < `repeat` {
            conjunctions[position].append(operand)
            position += 1
            copy += 1
          }
        }
      }
      groups *= disjunction.operands.count
    }
    return .junction(
      LiveJunction(
        .or,
        conjunctions.map { conjunction in
          .junction(createJunction(.and, conjunction))
        }))
  case .junction(let junction):
    var infinitelyOften: [LiveExpression] = []
    var disjuncts: [LiveExpression] = []
    for operand in junction.operands {
      let normal = try toDisjunctiveNormalForm(operand)
      let disjunction: [LiveExpression]
      if case .junction(let candidate) = normal, candidate.kind == .or {
        disjunction = candidate.operands
      } else {
        disjunction = [normal]
      }
      for item in disjunction {
        let body = getInfinitelyOftenBody(item)
        if let body { infinitelyOften.append(body) } else { disjuncts.append(item) }
      }
    }
    if infinitelyOften.count > 0 {
      let body =
        infinitelyOften.count == 1
        ? infinitelyOften[0]
        : .junction(createJunction(.or, infinitelyOften))
      disjuncts.append(.unary(createUnary(.always, .unary(createUnary(.eventually, body)))))
    }
    return .junction(createJunction(.or, disjuncts))
  case .unary(let unary) where unary.kind == .not:
    return isAtom(unary.body) ? expression : try toDisjunctiveNormalForm(negate(unary.body))
  default:
    return expression
  }
}

private func flattenSingleJunctions(_ expression: LiveExpression) -> LiveExpression {
  switch expression {
  case .junction(let junction):
    return junction.operands.count == 1
      ? flattenSingleJunctions(junction.operands[0])
      : .junction(createJunction(junction.kind, junction.operands.map(flattenSingleJunctions)))
  case .unary(let unary) where unary.kind == .not:
    if case .unary(let body) = unary.body, body.kind == .not {
      return flattenSingleJunctions(body.body)
    }
    return .unary(createUnary(.not, flattenSingleJunctions(unary.body)))
  case .unary(let unary):
    return .unary(createUnary(unary.kind, flattenSingleJunctions(unary.body)))
  default:
    return expression
  }
}

private func makeBinary(_ expression: LiveExpression) -> LiveExpression {
  switch expression {
  case .junction(let junction):
    if junction.operands.count == 1 { return makeBinary(junction.operands[0]) }
    let middle = junction.operands.count / 2
    return .junction(
      createPair(
        junction.kind,
        makeBinary(
          .junction(createJunction(junction.kind, Array(junction.operands.prefix(middle))))),
        makeBinary(
          .junction(createJunction(junction.kind, Array(junction.operands.dropFirst(middle)))))
      ))
  case .unary(let unary):
    return .unary(createUnary(unary.kind, makeBinary(unary.body)))
  default:
    return expression
  }
}

private func extractPromises(
  _ expression: LiveExpression, _ promises: inout [LiveUnary], _ getTermKey: GetTermKey
) {
  if case .unary(let unary) = expression, unary.kind == .eventually,
    !isMember(promises.map(LiveExpression.unary), expression, getTermKey)
  {
    promises.append(unary)
  }
  if case .unary(let unary) = expression { extractPromises(unary.body, &promises, getTermKey) }
  if case .junction(let junction) = expression {
    for operand in junction.operands { extractPromises(operand, &promises, getTermKey) }
  }
}

private func getPositiveClosure(_ terms: [LiveExpression]) throws -> [LiveExpression] {
  var pending = terms
  var closure: [LiveExpression] = []
  while pending.count > 0 {
    let term = pending.popLast()
    guard let term else { break }
    switch term {
    case .unary(let unary) where unary.kind == .not:
      pending.append(unary.body)
    case .unary(let unary) where unary.kind == .next:
      closure.append(term)
      pending.append(unary.body)
    case .unary(let unary):
      closure.append(contentsOf: [term, .unary(createUnary(.next, term))])
      pending.append(unary.body)
    case .junction(let junction):
      pending.append(contentsOf: junction.operands)
      closure.append(term)
    case .action:
      throw TlaEvaluationError(deferred: {
        "TLC encountered actions while constructing the tableau"
      })
    default:
      closure.append(term)
    }
  }
  return closure
}

private enum RepeatedKind: String {
  case always = "Always"
  case eventually = "Eventually"
}

private func getExpansion(
  _ term: LiveExpression, _ repeated: RepeatedKind, _ junction: LiveJunction.Kind
) -> (first: LiveExpression, second: LiveExpression)? {
  if case .unary(let unary) = term, unary.kind.rawValue == repeated.rawValue {
    return (first: unary.body, second: .unary(createUnary(.next, term)))
  }
  if case .junction(let pair) = term, pair.kind == junction {
    return (first: pair.operands[0], second: pair.operands[1])
  }
  return nil
}

private func getTriples(
  _ closure: [LiveExpression], _ repeated: RepeatedKind, _ junction: LiveJunction.Kind
) -> [Triple] {
  closure.flatMap { term -> [Triple] in
    let parts = getExpansion(term, repeated, junction)
    if let parts { return [Triple(whole: term, first: parts.first, second: parts.second)] }
    return []
  }
}

private struct Particle {
  var terms: [LiveExpression]
  var bits: [Int]
}

private func createTermIds(_ getTermKey: @escaping GetTermKey) -> (LiveExpression) -> Int {
  let ids = OrderedMap<String, Int>()
  var idByRef: [ObjectIdentifier: (id: Int, ref: AnyObject)] = [:]
  return { term in
    let reference = term.reference
    let refId = ObjectIdentifier(reference)
    if let known = idByRef[refId], known.ref === reference { return known.id }
    let key = getTermKey(term)
    let id = ids.get(key) ?? ids.size
    if id == ids.size { ids.set(key, id) }
    idByRef[refId] = (id, reference)
    return id
  }
}

private func hasBit(_ bits: [Int], _ id: Int) -> Bool {
  let word = Int(UInt32(truncatingIfNeeded: id) >> 5)
  guard word < bits.count else { return false }
  return ((UInt32(truncatingIfNeeded: bits[word]) >> (id & 31)) & 1) == 1
}

private func setBit(_ bits: inout [Int], _ id: Int) {
  while bits.count <= Int(UInt32(truncatingIfNeeded: id) >> 5) { bits.append(0) }
  bits[Int(UInt32(truncatingIfNeeded: id) >> 5)] |= Int(Int32(1) << (id & 31))
}

private func getParticleKey(_ particle: Particle) -> [Int] {
  var end = particle.bits.count
  while end > 0 && particle.bits[end - 1] == 0 { end -= 1 }
  return Array(particle.bits.prefix(end))
}

private func unionParticles(_ left: [Particle], _ right: [Particle]) -> [Particle] {
  let rightKeys = Set(right.map(getParticleKey))
  return left.filter { particle in !rightKeys.contains(getParticleKey(particle)) } + right
}

private func getParticleClosure(
  _ terms: [LiveExpression], _ getId: (LiveExpression) -> Int
) throws -> [Particle] {
  let closure = try getPositiveClosure(terms)
  typealias IdentifiedTriple = (
    whole: LiveExpression, first: LiveExpression, second: LiveExpression,
    wholeId: Int, firstId: Int, secondId: Int
  )
  func getIds(_ triples: [Triple]) -> [IdentifiedTriple] {
    triples.map { triple in
      (
        whole: triple.whole, first: triple.first, second: triple.second,
        wholeId: getId(triple.whole), firstId: getId(triple.first), secondId: getId(triple.second)
      )
    }
  }
  let alphas = getIds(getTriples(closure, .always, .and))
  let betas = getIds(getTriples(closure, .eventually, .or))
  var alphaOf: [IdentifiedTriple?] = []
  for triple in alphas {
    while alphaOf.count <= triple.wholeId { alphaOf.append(nil) }
    alphaOf[triple.wholeId] = triple
  }
  var betaOf: [IdentifiedTriple?] = []
  for triple in betas {
    while betaOf.count <= triple.wholeId { betaOf.append(nil) }
    betaOf[triple.wholeId] = triple
  }
  func isInnerMember(_ particle: Particle, _ term: LiveExpression) -> Bool {
    hasBit(particle.bits, getId(term))
  }
  func extend(_ particle: Particle, _ term: LiveExpression) -> Particle {
    var bits = particle.bits
    setBit(&bits, getId(term))
    return Particle(terms: particle.terms + [term], bits: bits)
  }
  func isLocallyConsistent(_ particle: Particle) -> Bool {
    !particle.terms.contains(where: { term in
      if case .unary(let unary) = term, unary.kind == .not {
        return isStateAtom(unary.body) && isInnerMember(particle, unary.body)
      }
      return false
    })
  }

  func expandBeta(_ particle: Particle) -> [Particle] {
    for term in particle.terms {
      let id = getId(term)
      guard id < betaOf.count, let parts = betaOf[id] else { continue }
      if hasBit(particle.bits, parts.firstId) || hasBit(particle.bits, parts.secondId) { continue }
      return unionParticles(
        expand(extend(particle, parts.first)),
        expand(extend(particle, parts.second))
      )
    }
    let beta = betas.first(where: { triple in
      (hasBit(particle.bits, triple.firstId) || hasBit(particle.bits, triple.secondId))
        && !hasBit(particle.bits, triple.wholeId)
    })
    if let beta { return expand(extend(particle, beta.whole)) }
    return [particle]
  }

  func expand(_ particle: Particle) -> [Particle] {
    if !isLocallyConsistent(particle) { return [] }
    var expanded = Particle(terms: particle.terms, bits: particle.bits)
    func push(_ term: LiveExpression) {
      expanded.terms.append(term)
      setBit(&expanded.bits, getId(term))
    }
    var index = 0
    while index < expanded.terms.count {
      defer { index += 1 }
      let id = getId(expanded.terms[index])
      guard id < alphaOf.count, let parts = alphaOf[id] else { continue }
      if !hasBit(expanded.bits, parts.firstId) { push(parts.first) }
      if !hasBit(expanded.bits, parts.secondId) { push(parts.second) }
    }
    var isChanged = true
    while isChanged {
      isChanged = false
      for alpha in alphas {
        let isImplied =
          hasBit(expanded.bits, alpha.firstId)
          && hasBit(expanded.bits, alpha.secondId)
          && !hasBit(expanded.bits, alpha.wholeId)
        if isImplied {
          push(alpha.whole)
          isChanged = true
        }
      }
    }
    if expanded.terms.count > particle.terms.count && !isLocallyConsistent(expanded) { return [] }
    return expandBeta(expanded)
  }

  var initial = Particle(terms: terms, bits: [])
  for term in terms { setBit(&initial.bits, getId(term)) }
  return expand(initial)
}

private func createTableauNode(_ particle: [LiveExpression]) -> TableauNode {
  TableauNode(
    particle: particle,
    successors: [],
    // Constant terms count even for TLC 1.7.4, whose FALSE terms yield a bogus counterexample (tlaplus#604).
    statePredicates: particle.filter { term in getLiveLevel(term) <= variableLevel }
  )
}

private func createTableau(
  _ formula: LiveExpression, _ getTermKey: @escaping GetTermKey
) throws -> (nodes: [TableauNode], initialCount: Int) {
  let getId = createTermIds(getTermKey)
  let particles = try getParticleClosure([formula], getId)
  var nodes = particles.map { particle in createTableauNode(particle.terms) }
  let initialCount = nodes.count
  var indices: [[Int]: Int] = [:]
  for index in 0..<particles.count {
    let particle = particles[index]

    let key = getParticleKey(particle)
    if indices[key] == nil { indices[key] = index }
  }
  var index = 0
  while index < nodes.count {
    let implied = nodes[index].particle.flatMap { term -> [LiveExpression] in
      if case .unary(let unary) = term, unary.kind == .next { return [unary.body] }
      return []
    }
    for particle in try getParticleClosure(implied, getId) {
      let key = getParticleKey(particle)
      let existing = indices[key]
      if existing == nil {
        indices[key] = nodes.count
        nodes.append(createTableauNode(particle.terms))
      }
      nodes[index].successors.append(existing ?? nodes.count - 1)
    }
    index += 1
  }
  return (nodes: nodes, initialCount: initialCount)
}

private func classify(_ expression: LiveExpression, _ classification: Classification) throws {
  if case .unary(let eventually) = expression, eventually.kind == .eventually,
    case .unary(let always) = eventually.body, always.kind == .always,
    getLiveLevel(always.body) < temporalLevel
  {
    classification.eventuallyAlways.append(always.body)
    return
  }
  let infinitelyOften = getInfinitelyOftenBody(expression)
  if let infinitelyOften {
    let level = getLiveLevel(infinitelyOften)
    if level <= variableLevel {
      classification.infinitelyOftenStates.append(infinitelyOften)
      return
    }
    if level == actionLevel {
      classification.infinitelyOftenActions.append(infinitelyOften)
      return
    }
  }
  if containsAction(expression) {
    throw TlaEvaluationError(deferred: {
      "Temporal formulas containing actions must be of forms <>[]A or []<>A."
    })
  }
  classification.formulas.append(expression)
}

private func addToBin(
  _ bin: inout [LiveExpression], _ expression: LiveExpression, _ getTermKey: GetTermKey
) -> Int {
  let index = bin.firstIndex(where: { item in isEqual(item, expression, getTermKey) }) ?? -1
  if index != -1 { return index }
  bin.append(expression)
  return bin.count - 1
}

func getSolutions(_ formula: LiveExpression) throws -> [Solution] {
  let normal = try toDisjunctiveNormalForm(simplify(pushNegation(formula, false)))
  if case .boolean(let boolean) = normal, !boolean.value { return [] }
  let getTermKey = createTermKeys()
  var groups: [SolutionGroup] = []
  let disjuncts: [LiveExpression]
  if case .junction(let junction) = normal, junction.kind == .or {
    disjuncts = junction.operands
  } else {
    disjuncts = [normal]
  }
  for disjunct in disjuncts {
    let flattened = flattenSingleJunctions(disjunct)
    let classification = Classification([], [], [], [])
    let conjuncts: [LiveExpression]
    if case .junction(let junction) = flattened, junction.kind == .and {
      conjuncts = junction.operands
    } else {
      conjuncts = [flattened]
    }
    for conjunct in conjuncts { try classify(conjunct, classification) }
    let formulas = classification.formulas
    let temporal: LiveExpression? =
      formulas.count == 0
      ? nil
      : formulas.count == 1
        ? formulas[0]
        : .junction(createJunction(.and, formulas))
    let group = groups.first(where: { candidate in
      if let candidateFormula = candidate.formula, let temporal {
        return isEqual(candidateFormula, temporal, getTermKey)
      }
      return candidate.formula?.reference === temporal?.reference
    })
    if let group {
      group.classifications.append(classification)
    } else {
      groups.append(SolutionGroup(temporal, [classification]))
    }
  }
  return try groups.map { group in
    let binary = group.formula.map(makeBinary)
    var promises: [LiveUnary] = []
    if let binary { extractPromises(binary, &promises, getTermKey) }
    var stateChecks: [LiveExpression] = []
    var actionChecks: [LiveExpression] = []
    let models = group.classifications.map { classification in
      let infinitelyOftenActions = classification.infinitelyOftenActions.map { check in
        addToBin(&actionChecks, check, getTermKey)
      }
      let infinitelyOftenStates = classification.infinitelyOftenStates.map { check in
        addToBin(&stateChecks, check, getTermKey)
      }
      let eventuallyAlways = classification.eventuallyAlways.map { check in
        addToBin(&actionChecks, check, getTermKey)
      }
      return ErrorModel(
        eventuallyAlways: eventuallyAlways,
        infinitelyOftenStates: infinitelyOftenStates,
        infinitelyOftenActions: infinitelyOftenActions
      )
    }
    return Solution(
      tableau: try binary.map { formula in
        let tableau = try createTableau(formula, getTermKey)
        return Tableau(nodes: tableau.nodes, initialCount: tableau.initialCount)
      },
      promises: promises,
      stateChecks: stateChecks,
      actionChecks: actionChecks,
      actionKeys: actionChecks.map(getTermKey),
      models: models,
      isFulfilling: { particle, promise in
        !isMember(particle, .unary(promise), getTermKey)
          || isMember(particle, promise.body, getTermKey)
      }
    )
  }
}
