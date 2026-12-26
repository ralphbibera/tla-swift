import Foundation

final class LiveExpr {
  enum Kind {
    case boolean(Bool)
    case state(Expression, Context?)
    case enabled(Expression, Context?)
    case action(Expression, Expression?, [Int]?, Context?, LiveExpr?)
    case not(LiveExpr)
    case always(LiveExpr)
    case eventually(LiveExpr)
    case next(LiveExpr)
    case and([LiveExpr])
    case or([LiveExpr])
  }

  var kind: Kind

  init(_ kind: Kind) {
    self.kind = kind
  }
}

private let liveTrue = LiveExpr(.boolean(true))
private let liveFalse = LiveExpr(.boolean(false))

func createLiveBoolean(_ value: Bool) -> LiveExpr { value ? liveTrue : liveFalse }
func createLiveUnary(_ kind: Int, _ body: LiveExpr) -> LiveExpr {
  switch kind {
  case 0: return LiveExpr(.not(body))
  case 1: return LiveExpr(.always(body))
  case 2: return LiveExpr(.eventually(body))
  default: return LiveExpr(.next(body))
  }
}
func createLiveNot(_ body: LiveExpr) -> LiveExpr { LiveExpr(.not(body)) }
func createLiveAlways(_ body: LiveExpr) -> LiveExpr { LiveExpr(.always(body)) }
func createLiveEventually(_ body: LiveExpr) -> LiveExpr { LiveExpr(.eventually(body)) }
func createLiveNext(_ body: LiveExpr) -> LiveExpr { LiveExpr(.next(body)) }
func createLivePair(_ kind: Int, _ left: LiveExpr, _ right: LiveExpr) -> LiveExpr {
  kind == 0 ? LiveExpr(.and([left, right])) : LiveExpr(.or([left, right]))
}
func createLiveJunction(_ kind: Int, _ operands: [LiveExpr]) -> LiveExpr {
  var flat: [LiveExpr] = []
  for operand in operands {
    switch (kind, operand.kind) {
    case (0, .and(let inner)): flat.append(contentsOf: inner)
    case (1, .or(let inner)): flat.append(contentsOf: inner)
    default: flat.append(operand)
    }
  }
  return kind == 0 ? LiveExpr(.and(flat)) : LiveExpr(.or(flat))
}

func liveLevel(_ expression: LiveExpr) -> Level {
  switch expression.kind {
  case .boolean: return .constant
  case .state, .enabled: return .state
  case .action, .next: return .action
  case .not(let body): return liveLevel(body)
  case .always, .eventually: return .temporal
  case .and(let operands), .or(let operands):
    return operands.reduce(.constant) { max($0, liveLevel($1)) }
  }
}

private func isLiveAtom(_ expression: LiveExpr) -> Bool {
  switch expression.kind {
  case .state, .enabled, .action: return true
  default: return false
  }
}

private func isStateAtom(_ expression: LiveExpr) -> Bool {
  switch expression.kind {
  case .state, .enabled, .boolean: return true
  default: return false
  }
}

private func containsLiveAction(_ expression: LiveExpr) -> Bool {
  switch expression.kind {
  case .action: return true
  case .boolean, .state, .enabled: return false
  case .not(let body), .always(let body), .eventually(let body), .next(let body):
    return containsLiveAction(body)
  case .and(let operands), .or(let operands):
    return operands.contains(where: containsLiveAction)
  }
}

final class LiveTermKeys {
  private var keys: [ObjectIdentifier: String] = [:]
  private var atomCount = 0

  func key(_ expression: LiveExpr) -> String {
    let id = ObjectIdentifier(expression)
    if let cached = keys[id] { return cached }
    let value: String
    switch expression.kind {
    case .boolean(let b): value = String(b)
    case .state, .enabled, .action:
      value = "#\(atomCount)"
      atomCount += 1
    case .and(let operands): value = "And(\(operands.map { key($0) }.joined(separator: ",")))"
    case .or(let operands): value = "Or(\(operands.map { key($0) }.joined(separator: ",")))"
    case .not(let body): value = "Not(\(key(body)))"
    case .always(let body): value = "Always(\(key(body)))"
    case .eventually(let body): value = "Eventually(\(key(body)))"
    case .next(let body): value = "Next(\(key(body)))"
    }
    keys[id] = value
    return value
  }
}

final class TermKeyBox {
  var keys = LiveTermKeys()
}

private func isLiveEqual(_ left: LiveExpr, _ right: LiveExpr, _ keys: TermKeyBox) -> Bool {
  left === right || keys.keys.key(left) == keys.keys.key(right)
}

private func isLiveMember(_ items: [LiveExpr], _ expression: LiveExpr, _ keys: TermKeyBox) -> Bool {
  let key = keys.keys.key(expression)
  return items.contains { $0 === expression || keys.keys.key($0) == key }
}

private func pushLiveNegation(_ expression: LiveExpr, _ isNegated: Bool) -> LiveExpr {
  switch expression.kind {
  case .boolean(let value):
    return createLiveBoolean(isNegated ? !value : value)
  case .state, .enabled, .action, .next:
    return isNegated ? createLiveNot(expression) : expression
  case .not(let body):
    return pushLiveNegation(body, !isNegated)
  case .and(let operands):
    let kind = isNegated ? 1 : 0
    return createLiveJunction(kind, operands.map { pushLiveNegation($0, isNegated) })
  case .or(let operands):
    let kind = isNegated ? 0 : 1
    return createLiveJunction(kind, operands.map { pushLiveNegation($0, isNegated) })
  case .always, .eventually:
    let isAlways: Bool
    if case .always = expression.kind { isAlways = true } else { isAlways = false }
    let body: LiveExpr
    if case .always(let b) = expression.kind { body = b } else if case .eventually(let b) = expression.kind { body = b } else { fatalError() }
    let kind = isNegated == isAlways ? 1 : 2
    return kind == 1
      ? createLiveEventually(pushLiveNegation(body, isNegated))
      : createLiveAlways(pushLiveNegation(body, isNegated))
  }
}

private func negateLive(_ expression: LiveExpr) -> LiveExpr {
  switch expression.kind {
  case .boolean(let value): return createLiveBoolean(!value)
  case .not(let body): return body
  case .and(let operands): return createLiveJunction(1, operands.map(negateLive))
  case .or(let operands): return createLiveJunction(0, operands.map(negateLive))
  case .always(let body): return createLiveEventually(negateLive(body))
  case .eventually(let body): return createLiveAlways(negateLive(body))
  default: return createLiveNot(expression)
  }
}

private func simplifyLive(_ expression: LiveExpr) -> LiveExpr {
  switch expression.kind {
  case .and(let operands), .or(let operands):
    let isOr: Bool
    if case .or = expression.kind { isOr = true } else { isOr = false }
    var result: [LiveExpr] = []
    for operand in operands {
      let simplified = simplifyLive(operand)
      if case .boolean(let value) = simplified.kind {
        if value == isOr { return createLiveBoolean(isOr) }
      } else {
        result.append(simplified)
      }
    }
    if result.isEmpty { return createLiveBoolean(!isOr) }
    return result.count == 1 ? result[0] : createLiveJunction(isOr ? 1 : 0, result)
  case .not(let body):
    let simplified = simplifyLive(body)
    if case .boolean(let value) = simplified.kind { return createLiveBoolean(!value) }
    return createLiveNot(simplified)
  case .always(let body):
    let simplified = simplifyLive(body)
    if case .always(let inner) = simplified.kind { return createLiveAlways(inner) }
    return createLiveAlways(simplified)
  case .eventually(let body):
    let simplified = simplifyLive(body)
    if case .eventually(let inner) = simplified.kind { return createLiveEventually(inner) }
    return createLiveEventually(simplified)
  default:
    return expression
  }
}

private func infinitelyOftenBody(_ expression: LiveExpr) -> LiveExpr? {
  if case .always(let body) = expression.kind, case .eventually(let inner) = body.kind {
    return inner
  }
  return nil
}

private let maximumDisjuncts = 2_147_483_647

private func toLiveDNF(_ expression: LiveExpr) throws -> LiveExpr {
  switch expression.kind {
  case .and(let operands):
    var items: [LiveExpr] = []
    var total = 1
    for operand in operands {
      let normal = try toLiveDNF(operand)
      if case .and(let inner) = normal.kind {
        items.append(contentsOf: inner)
        continue
      }
      if case .or(let inner) = normal.kind {
        total *= inner.count
        if total > maximumDisjuncts {
          throw EvaluationError("TLC cannot handle the temporal formula because it exceeds the maximum supported size in disjunctive normal form.")
        }
      }
      items.append(normal)
    }
    if total == 1 { return LiveExpr(.and(items)) }
    var conjunctions = [[LiveExpr]](repeating: [], count: total)
    var groups = 1
    var repeatCount = total
    for item in items {
      if case .or(let operands) = item.kind {
        repeatCount /= operands.count
        var position = 0
        for _ in 0..<groups {
          for operand in operands {
            for _ in 0..<repeatCount {
              conjunctions[position].append(operand)
              position += 1
            }
          }
        }
        groups *= operands.count
      } else {
        for index in conjunctions.indices { conjunctions[index].append(item) }
      }
    }
    return LiveExpr(.or(conjunctions.map { createLiveJunction(0, $0) }))
  case .or(let operands):
    var infinitelyOften: [LiveExpr] = []
    var disjuncts: [LiveExpr] = []
    for operand in operands {
      let normal = try toLiveDNF(operand)
      let parts: [LiveExpr]
      if case .or(let inner) = normal.kind { parts = inner } else { parts = [normal] }
      for item in parts {
        if let body = infinitelyOftenBody(item) { infinitelyOften.append(body) } else { disjuncts.append(item) }
      }
    }
    if !infinitelyOften.isEmpty {
      let body = infinitelyOften.count == 1
        ? infinitelyOften[0] : createLiveJunction(1, infinitelyOften)
      disjuncts.append(createLiveAlways(createLiveEventually(body)))
    }
    return createLiveJunction(1, disjuncts)
  case .not(let body):
    return isLiveAtom(body) ? expression : try toLiveDNF(negateLive(body))
  default:
    return expression
  }
}

private func flattenLiveJunctions(_ expression: LiveExpr) -> LiveExpr {
  switch expression.kind {
  case .and(let operands), .or(let operands):
    let kind: Int
    if case .and = expression.kind { kind = 0 } else { kind = 1 }
    if operands.count == 1 { return flattenLiveJunctions(operands[0]) }
    return createLiveJunction(kind, operands.map(flattenLiveJunctions))
  case .not(let body):
    if case .not(let inner) = body.kind { return flattenLiveJunctions(inner) }
    return createLiveNot(flattenLiveJunctions(body))
  case .always(let body): return createLiveAlways(flattenLiveJunctions(body))
  case .eventually(let body): return createLiveEventually(flattenLiveJunctions(body))
  case .next(let body): return createLiveNext(flattenLiveJunctions(body))
  default: return expression
  }
}

private func makeLiveBinary(_ expression: LiveExpr) -> LiveExpr {
  switch expression.kind {
  case .and(let operands), .or(let operands):
    let kind: Int
    if case .and = expression.kind { kind = 0 } else { kind = 1 }
    if operands.count == 1 { return makeLiveBinary(operands[0]) }
    let middle = operands.count / 2
    return createLivePair(kind,
      makeLiveBinary(createLiveJunction(kind, Array(operands[..<middle]))),
      makeLiveBinary(createLiveJunction(kind, Array(operands[middle...]))))
  case .not(let body): return createLiveNot(makeLiveBinary(body))
  case .always(let body): return createLiveAlways(makeLiveBinary(body))
  case .eventually(let body): return createLiveEventually(makeLiveBinary(body))
  case .next(let body): return createLiveNext(makeLiveBinary(body))
  default: return expression
  }
}

private func extractLivePromises(
  _ expression: LiveExpr, _ promises: inout [LiveExpr], _ keys: TermKeyBox
) {
  if case .eventually = expression.kind, !isLiveMember(promises, expression, keys) {
    promises.append(expression)
  }
  switch expression.kind {
  case .not(let body), .always(let body), .eventually(let body), .next(let body):
    extractLivePromises(body, &promises, keys)
  case .and(let operands), .or(let operands):
    for operand in operands { extractLivePromises(operand, &promises, keys) }
  default: break
  }
}

private func getLivePositiveClosure(_ terms: [LiveExpr]) throws -> [LiveExpr] {
  var pending = terms
  var closure: [LiveExpr] = []
  while !pending.isEmpty {
    let term = pending.removeLast()
    switch term.kind {
    case .not(let body):
      pending.append(body)
    case .next(let body):
      closure.append(term)
      pending.append(body)
    case .always(let body):
      closure.append(term)
      closure.append(createLiveNext(term))
      pending.append(body)
    case .eventually(let body):
      closure.append(term)
      closure.append(createLiveNext(term))
      pending.append(body)
    case .and(let operands), .or(let operands):
      pending.append(contentsOf: operands)
      closure.append(term)
    case .action:
      throw EvaluationError(Code.liveEncounteredActions, [])
    default:
      closure.append(term)
    }
  }
  return closure
}

private struct LiveTriple {
  let whole: LiveExpr
  let first: LiveExpr
  let second: LiveExpr
}

private func liveExpansion(
  _ term: LiveExpr, _ repeated: Int, _ junction: Int
) -> (LiveExpr, LiveExpr)? {
  switch (repeated, junction, term.kind) {
  case (1, _, .always(let body)): return (body, createLiveNext(term))
  case (2, _, .eventually(let body)): return (body, createLiveNext(term))
  case (_, 0, .and(let operands)) where operands.count >= 2:
    return (operands[0], operands[1])
  case (_, 1, .or(let operands)) where operands.count >= 2:
    return (operands[0], operands[1])
  default: return nil
  }
}

private func liveTriples(
  _ closure: [LiveExpr], _ repeated: Int, _ junction: Int
) -> [LiveTriple] {
  closure.compactMap { term in
    guard let parts = liveExpansion(term, repeated, junction) else { return nil }
    return LiveTriple(whole: term, first: parts.0, second: parts.1)
  }
}

private final class LiveParticle {
  var terms: [LiveExpr]
  var bits: [UInt32]

  init(_ terms: [LiveExpr], _ bits: [UInt32]) {
    self.terms = terms
    self.bits = bits
  }
}

private func liveTermId(_ keys: TermKeyBox) -> (LiveExpr) -> Int {
  var ids: [String: Int] = [:]
  return { term in
    let key = keys.keys.key(term)
    if let existing = ids[key] { return existing }
    let id = ids.count
    ids[key] = id
    return id
  }
}

private func hasLiveBit(_ bits: [UInt32], _ id: Int) -> Bool {
  let word = id >> 5
  guard word < bits.count else { return false }
  return ((bits[word] >> UInt32(id & 31)) & 1) == 1
}

private func setLiveBit(_ bits: inout [UInt32], _ id: Int) {
  while bits.count <= id >> 5 { bits.append(0) }
  bits[id >> 5] |= 1 << UInt32(id & 31)
}

private func liveParticleKey(_ particle: LiveParticle) -> String {
  var end = particle.bits.count
  while end > 0 && particle.bits[end - 1] == 0 { end -= 1 }
  return particle.bits[..<end].map(String.init).joined(separator: ",")
}

private func unionLiveParticles(_ left: [LiveParticle], _ right: [LiveParticle]) -> [LiveParticle] {
  let rightKeys = Set(right.map(liveParticleKey))
  return left.filter { !rightKeys.contains(liveParticleKey($0)) } + right
}

private func getLiveParticleClosure(
  _ terms: [LiveExpr], _ getId: (LiveExpr) -> Int
) throws -> [LiveParticle] {
  let closure = try getLivePositiveClosure(terms)
  func ids(_ triples: [LiveTriple]) -> [(LiveTriple, Int, Int, Int)] {
    triples.map { ($0, getId($0.whole), getId($0.first), getId($0.second)) }
  }
  let alphas = ids(liveTriples(closure, 1, 0))
  let betas = ids(liveTriples(closure, 2, 1))
  var alphaOf: [Int: (LiveTriple, Int, Int, Int)] = [:]
  for triple in alphas { alphaOf[triple.1] = triple }
  var betaOf: [Int: (LiveTriple, Int, Int, Int)] = [:]
  for triple in betas { betaOf[triple.1] = triple }

  func isInnerMember(_ particle: LiveParticle, _ term: LiveExpr) -> Bool {
    hasLiveBit(particle.bits, getId(term))
  }
  func extend(_ particle: LiveParticle, _ term: LiveExpr) -> LiveParticle {
    var bits = particle.bits
    setLiveBit(&bits, getId(term))
    return LiveParticle(particle.terms + [term], bits)
  }
  func isLocallyConsistent(_ particle: LiveParticle) -> Bool {
    !particle.terms.contains { term in
      if case .not(let body) = term.kind, isStateAtom(body), isInnerMember(particle, body) {
        return true
      }
      return false
    }
  }
  func expandBeta(_ particle: LiveParticle) throws -> [LiveParticle] {
    for term in particle.terms {
      guard let parts = betaOf[getId(term)] else { continue }
      if hasLiveBit(particle.bits, parts.2) || hasLiveBit(particle.bits, parts.3) { continue }
      return unionLiveParticles(
        try expand(extend(particle, parts.0.first)),
        try expand(extend(particle, parts.0.second)))
    }
    if let beta = betas.first(where: {
      (hasLiveBit(particle.bits, $0.2) || hasLiveBit(particle.bits, $0.3))
        && !hasLiveBit(particle.bits, $0.1)
    }) {
      return try expand(extend(particle, beta.0.whole))
    }
    return [particle]
  }
  func expand(_ particle: LiveParticle) throws -> [LiveParticle] {
    if !isLocallyConsistent(particle) { return [] }
    let expanded = LiveParticle(particle.terms, particle.bits)
    func push(_ term: LiveExpr) {
      expanded.terms.append(term)
      setLiveBit(&expanded.bits, getId(term))
    }
    var index = 0
    while index < expanded.terms.count {
      if let parts = alphaOf[getId(expanded.terms[index])] {
        if !hasLiveBit(expanded.bits, parts.2) { push(parts.0.first) }
        if !hasLiveBit(expanded.bits, parts.3) { push(parts.0.second) }
      }
      index += 1
    }
    var changed = true
    while changed {
      changed = false
      for alpha in alphas {
        if hasLiveBit(expanded.bits, alpha.2) && hasLiveBit(expanded.bits, alpha.3)
          && !hasLiveBit(expanded.bits, alpha.1)
        {
          push(alpha.0.whole)
          changed = true
        }
      }
    }
    if expanded.terms.count > particle.terms.count && !isLocallyConsistent(expanded) { return [] }
    return try expandBeta(expanded)
  }
  let initial = LiveParticle(terms, [])
  for term in terms { setLiveBit(&initial.bits, getId(term)) }
  return try expand(initial)
}

final class LiveTableauNode {
  var particle: [LiveExpr]
  var successors: [Int] = []
  var statePredicates: [LiveExpr]

  init(_ particle: [LiveExpr]) {
    self.particle = particle
    self.statePredicates = particle.filter { liveLevel($0) <= .state }
  }
}

final class LiveTableau {
  var nodes: [LiveTableauNode]
  var initialCount: Int

  init(_ nodes: [LiveTableauNode], _ initialCount: Int) {
    self.nodes = nodes
    self.initialCount = initialCount
  }
}

struct LiveErrorModel {
  var eventuallyAlways: [Int]
  var infinitelyOftenStates: [Int]
  var infinitelyOftenActions: [Int]
}

final class LiveSolution {
  var tableau: LiveTableau?
  var promises: [LiveExpr]
  var stateChecks: [LiveExpr]
  var actionChecks: [LiveExpr]
  var actionKeys: [String]
  var models: [LiveErrorModel]
  private let keys: TermKeyBox

  init(
    tableau: LiveTableau?, promises: [LiveExpr], stateChecks: [LiveExpr],
    actionChecks: [LiveExpr], actionKeys: [String], models: [LiveErrorModel],
    keys: TermKeyBox
  ) {
    self.tableau = tableau
    self.promises = promises
    self.stateChecks = stateChecks
    self.actionChecks = actionChecks
    self.actionKeys = actionKeys
    self.models = models
    self.keys = keys
  }

  func isFulfilling(_ particle: [LiveExpr], _ promise: LiveExpr) -> Bool {
    !isLiveMember(particle, promise, keys)
      || isLiveMember(particle, promise.kind.body!, keys)
  }
}

private extension LiveExpr.Kind {
  var body: LiveExpr? {
    switch self {
    case .not(let body), .always(let body), .eventually(let body), .next(let body):
      return body
    default:
      return nil
    }
  }
}

private func createLiveTableau(
  _ formula: LiveExpr, _ keys: TermKeyBox
) throws -> LiveTableau {
  let getId = liveTermId(keys)
  let particles = try getLiveParticleClosure([formula], getId)
  var nodes = particles.map { LiveTableauNode($0.terms) }
  let initialCount = nodes.count
  var indices: [String: Int] = [:]
  for (index, particle) in particles.enumerated() {
    let key = liveParticleKey(particle)
    if indices[key] == nil { indices[key] = index }
  }
  var index = 0
  while index < nodes.count {
    var implied: [LiveExpr] = []
    for term in nodes[index].particle {
      if case .next(let body) = term.kind { implied.append(body) }
    }
    for particle in try getLiveParticleClosure(implied, getId) {
      let key = liveParticleKey(particle)
      let existing = indices[key]
      if existing == nil {
        indices[key] = nodes.count
        nodes.append(LiveTableauNode(particle.terms))
      }
      nodes[index].successors.append(existing ?? nodes.count - 1)
    }
    index += 1
  }
  return LiveTableau(nodes, initialCount)
}

private struct LiveClassification {
  var eventuallyAlways: [LiveExpr] = []
  var infinitelyOftenStates: [LiveExpr] = []
  var infinitelyOftenActions: [LiveExpr] = []
  var formulas: [LiveExpr] = []
}

private func classifyLive(_ expression: LiveExpr, _ classification: inout LiveClassification) throws {
  if case .eventually(let body) = expression.kind,
    case .always(let inner) = body.kind, liveLevel(inner) < .temporal
  {
    classification.eventuallyAlways.append(inner)
    return
  }
  if let infinitelyOften = infinitelyOftenBody(expression) {
    let level = liveLevel(infinitelyOften)
    if level <= .state {
      classification.infinitelyOftenStates.append(infinitelyOften)
      return
    }
    if level == .action {
      classification.infinitelyOftenActions.append(infinitelyOften)
      return
    }
  }
  if containsLiveAction(expression) {
    throw EvaluationError(Code.liveWrongFormulaFormat, [])
  }
  classification.formulas.append(expression)
}

private func addLiveToBin(
  _ bin: inout [LiveExpr], _ expression: LiveExpr, _ keys: TermKeyBox
) -> Int {
  if let index = bin.firstIndex(where: { isLiveEqual($0, expression, keys) }) { return index }
  bin.append(expression)
  return bin.count - 1
}

func getLiveSolutions(_ formula: LiveExpr) throws -> [LiveSolution] {
  let normal = try toLiveDNF(simplifyLive(pushLiveNegation(formula, false)))
  if case .boolean(let value) = normal.kind, !value { return [] }
  let keys = TermKeyBox()
  var groups: [(formula: LiveExpr?, classifications: [LiveClassification])] = []
  let disjuncts: [LiveExpr]
  if case .or(let operands) = normal.kind { disjuncts = operands } else { disjuncts = [normal] }
  for disjunct in disjuncts {
    let flattened = flattenLiveJunctions(disjunct)
    var classification = LiveClassification()
    let conjuncts: [LiveExpr]
    if case .and(let operands) = flattened.kind { conjuncts = operands } else { conjuncts = [flattened] }
    for conjunct in conjuncts { try classifyLive(conjunct, &classification) }
    let formulas = classification.formulas
    let temporal: LiveExpr?
    if formulas.isEmpty { temporal = nil }
    else if formulas.count == 1 { temporal = formulas[0] }
    else { temporal = createLiveJunction(0, formulas) }
    let groupIndex = groups.firstIndex { candidate in
      if candidate.formula == nil || temporal == nil { return candidate.formula == nil && temporal == nil }
      return isLiveEqual(candidate.formula!, temporal!, keys)
    }
    if let index = groupIndex { groups[index].classifications.append(classification) }
    else { groups.append((temporal, [classification])) }
  }
  return try groups.map { group in
    let binary = group.formula.map(makeLiveBinary)
    var promises: [LiveExpr] = []
    if let binary { extractLivePromises(binary, &promises, keys) }
    var stateChecks: [LiveExpr] = []
    var actionChecks: [LiveExpr] = []
    let models = group.classifications.map { classification in
      LiveErrorModel(
        eventuallyAlways: classification.eventuallyAlways.map {
          addLiveToBin(&actionChecks, $0, keys)
        },
        infinitelyOftenStates: classification.infinitelyOftenStates.map {
          addLiveToBin(&stateChecks, $0, keys)
        },
        infinitelyOftenActions: classification.infinitelyOftenActions.map {
          addLiveToBin(&actionChecks, $0, keys)
        })
    }
    return LiveSolution(
      tableau: try binary.map { try createLiveTableau($0, keys) },
      promises: promises,
      stateChecks: stateChecks,
      actionChecks: actionChecks,
      actionKeys: actionChecks.map { keys.keys.key($0) },
      models: models,
      keys: keys)
  }
}
