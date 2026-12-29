/// tla-ts src/typescript/same/induction.ts
import Foundation

private struct SamePortInvariant {
  let same: OrderedMap<SamePortTerm, SamePortTerm>
  let facts: [SamePortTerm]
}

struct SamePortInduction {
  let isProved: (SamePortTerm) async throws -> Bool
  let isStepProved: (String, SamePortTerm) async throws -> Bool
}

private let mostInductionRounds = 3

private func joinPairs(
  _ pairs: [(SamePortTerm, SamePortTerm)]
) -> OrderedMap<SamePortTerm, SamePortTerm> {
  let parents = OrderedMap<SamePortTerm, SamePortTerm>()
  func find(_ term: SamePortTerm) -> SamePortTerm {
    var found = term
    while let next = parents.get(found) { found = next }
    return found
  }
  for (left, right) in pairs {
    let from = find(right)
    let into = find(left)
    if from !== into { parents.set(from, into) }
  }
  let result = OrderedMap<SamePortTerm, SamePortTerm>()
  for (term, _) in parents.entries {
    result.set(term, find(term))
  }
  return result
}

private func filterProved<Candidate>(
  _ candidates: [Candidate],
  _ isProved: (Candidate) async throws -> Bool
) async throws -> [Candidate] {
  var proved: [Candidate] = []
  for candidate in candidates {
    if try await isProved(candidate) { proved.append(candidate) }
  }
  return proved
}

func samePortCreateInduction(
  _ terms: SamePortTerms,
  _ loops: [SamePortLoopRecord],
  _ input: SamePortInput,
  _ roots: [SamePortTerm],
  _ solve: @escaping SamePortSolve
) async throws -> SamePortInduction {
  let paths = OrderedSet<String>(loops.map(\.path)).items
  let samples = try samePortSampleLoops(loops, input, roots)
  let zero = terms.literal(.num, .number(0))
  func implies(_ test: SamePortTerm, _ claim: SamePortTerm) -> SamePortTerm {
    terms.not(terms.and(test, terms.not(claim)))
  }

  func isImpossible(_ claims: [SamePortTerm]) async throws -> Bool {
    if claims.contains(where: { $0 === terms.falseTerm }) { return true }
    let answer = try await solve(claims.filter { $0 !== terms.trueTerm })
    if case .impossible = answer { return true }
    return false
  }

  func keepSampled<Candidate>(
    _ path: String,
    _ candidates: [Candidate],
    _ getClaim: (Candidate) throws -> SamePortTerm
  ) throws -> [Candidate] {
    let claims = try candidates.map(getClaim)
    let ordered = samePortGetSubterms(claims)
    let broken = OrderedSet<SamePortTerm>()
    for sample in samples {
      guard let steps = sample.steps.get(path) else {
        throw TlaInvariantError("Missing loop steps for \(path)")
      }
      for step in steps {
        let values = try samePortEvaluateTerms(ordered, step)
        for claim in claims where values.get(claim)?.isTrue != true {
          broken.add(claim)
        }
      }
    }
    var kept: [Candidate] = []
    for (index, candidate) in candidates.enumerated() where !broken.has(claims[index]) {
      kept.append(candidate)
    }
    return kept
  }

  func getPairs(_ variables: [SamePortLoopVariable]) -> [(
    SamePortLoopVariable, SamePortLoopVariable
  )] {
    var result: [(SamePortLoopVariable, SamePortLoopVariable)] = []
    for index in 0..<variables.count {
      let left = variables[index]
      if index + 1 >= variables.count { break }
      for right in variables[(index + 1)...] where right.current.sort == left.current.sort {
        result.append((left, right))
      }
    }
    return result
  }

  func guessFacts(_ variables: [SamePortLoopVariable]) throws -> [SamePortTerm] {
    let pairs = getPairs(variables)
    let flags = variables.filter { $0.current.sort == .bool }
    let numbers = variables.filter { $0.current.sort == .num }
    var tests: [SamePortTerm] = []
    for flag in flags {
      tests.append(flag.current)
      tests.append(terms.not(flag.current))
    }
    for variable in numbers {
      tests.append(try terms.apply(.equal, variable.current, zero))
    }
    var facts: [SamePortTerm] = []
    for variable in numbers {
      facts.append(try terms.apply(.isAtMost, zero, variable.current))
    }
    for pair in getPairs(flags) {
      facts.append(try terms.apply(.equal, pair.0.current, terms.not(pair.1.current)))
    }
    for test in tests {
      for variable in variables {
        facts.append(implies(test, try terms.apply(.equal, variable.current, variable.initial)))
      }
      for pair in pairs {
        facts.append(implies(test, try terms.apply(.equal, pair.0.current, pair.1.current)))
      }
    }
    return facts
  }

  var finalSame = OrderedMap<SamePortTerm, SamePortTerm>()
  var finalFacts: [SamePortTerm] = []

  func findInvariant(_ path: String) async throws -> SamePortInvariant {
    var variables: [SamePortLoopVariable] = []
    for loop in loops where loop.path == path {
      for variable in loop.variables {
        variables.append(
          SamePortLoopVariable(
            current: variable.current,
            next: try terms.substitute(variable.next, finalSame),
            initial: try terms.substitute(variable.initial, finalSame),
            final: variable.final))
      }
    }
    let outer = input.conditions + finalFacts
    let toInitial = OrderedMap<SamePortTerm, SamePortTerm>()
    let toNext = OrderedMap<SamePortTerm, SamePortTerm>()
    for entry in variables {
      toInitial.set(entry.current, entry.initial)
      toNext.set(entry.current, entry.next)
    }
    func isTrueAtStart(_ claim: SamePortTerm) async throws -> Bool {
      try await isImpossible(outer + [terms.not(try terms.substitute(claim, toInitial))])
    }
    func getEquality(_ pair: (SamePortLoopVariable, SamePortLoopVariable)) throws -> SamePortTerm {
      try terms.apply(.equal, pair.0.current, pair.1.current)
    }
    let initialPairs = try keepSampled(path, getPairs(variables), getEquality)
    var pairs = try await filterProved(initialPairs) { pair in
      try await isTrueAtStart(try getEquality(pair))
    }
    let guesses = OrderedSet<SamePortTerm>(try guessFacts(variables))
    guesses.delete(terms.trueTerm)
    let initialFacts = try keepSampled(path, guesses.items) { $0 }
    var facts = try await filterProved(initialFacts, isTrueAtStart)
    while true {
      let same = joinPairs(pairs.map { ($0.0.current, $0.1.current) })
      let keptSet = OrderedSet<SamePortTerm>()
      for fact in facts { keptSet.add(try terms.substitute(fact, same)) }
      let kept = keptSet.items
      let held = outer + kept
      func getGoal(_ claim: SamePortTerm) throws -> SamePortTerm {
        try terms.substitute(try terms.substitute(claim, toNext), same)
      }
      let pairGoals = try pairs.map { try getGoal(try getEquality($0)) }
      let factGoals = try facts.map(getGoal)
      let goalSet = OrderedSet<SamePortTerm>(pairGoals + factGoals)
      goalSet.delete(terms.trueTerm)
      let goals = goalSet.items
      let answer: SamePortAnswer =
        goals.isEmpty
        ? .impossible : try await solve(held + [terms.not(terms.and(goals))])
      let broken = OrderedSet<SamePortTerm>()
      if case .possible(let assignment) = answer {
        for item in try samePortFindBroken(held, goals, assignment) { broken.add(item) }
      }
      if case .impossible = answer {
      } else if broken.size == 0 {
        for goal in goals {
          if !(try await isImpossible(held + [terms.not(goal)])) { broken.add(goal) }
        }
      }
      if broken.size == 0 { return SamePortInvariant(same: same, facts: kept) }
      var nextPairs: [(SamePortLoopVariable, SamePortLoopVariable)] = []
      for (index, pair) in pairs.enumerated() where !broken.has(pairGoals[index]) {
        nextPairs.append(pair)
      }
      pairs = nextPairs
      var nextFacts: [SamePortTerm] = []
      for (index, fact) in facts.enumerated() where !broken.has(factGoals[index]) {
        nextFacts.append(fact)
      }
      facts = nextFacts
    }
  }

  let invariants = OrderedMap<String, SamePortInvariant>()
  let toFinal = OrderedMap<SamePortTerm, SamePortTerm>()
  for loop in loops {
    for variable in loop.variables {
      toFinal.set(variable.current, variable.final)
    }
  }
  for _ in 0..<mostInductionRounds {
    let known = finalSame.size + finalFacts.count
    for path in paths {
      invariants.set(path, try await findInvariant(path))
      let nextFinalSame = OrderedMap<SamePortTerm, SamePortTerm>()
      for (_, invariant) in invariants.entries {
        for (left, right) in invariant.same.entries {
          guard let finalLeft = toFinal.get(left), let finalRight = toFinal.get(right) else {
            throw TlaInvariantError("Missing final variable mapping")
          }
          nextFinalSame.set(finalLeft, finalRight)
        }
      }
      finalSame = nextFinalSame
      var nextFinalFacts: [SamePortTerm] = []
      for (_, invariant) in invariants.entries {
        for fact in invariant.facts {
          let substituted = try terms.substitute(
            try terms.substitute(fact, toFinal), finalSame)
          if substituted !== terms.trueTerm { nextFinalFacts.append(substituted) }
        }
      }
      finalFacts = nextFinalFacts
    }
    if finalSame.size + finalFacts.count == known { break }
  }

  return SamePortInduction(
    isProved: { claim in
      try await isImpossible(
        input.conditions + finalFacts + [terms.not(try terms.substitute(claim, finalSame))])
    },
    isStepProved: { path, claim in
      guard let invariant = invariants.get(path) else {
        throw TlaInvariantError("Missing invariant for \(path)")
      }
      let known = try terms.substitute(try terms.substitute(claim, finalSame), invariant.same)
      return try await isImpossible(
        input.conditions + finalFacts + invariant.facts + [terms.not(known)])
    })
}
