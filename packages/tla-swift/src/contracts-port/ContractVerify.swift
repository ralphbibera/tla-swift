/// tla-ts src/contracts/verify.ts
import Foundation

struct ContractFailure: Equatable, Sendable {
  let message: String
  let path: String
  let line: Int
}

enum ContractResultKind: String, Equatable, Sendable {
  case `init`
  case action
  case invariant
  case liveness
}

enum ContractResultStatus: String, Equatable, Sendable {
  case proved
  case failed
  case blocked
}

struct ContractResult: Equatable, Sendable {
  let name: String
  let kind: ContractResultKind
  let status: ContractResultStatus
  let failures: [ContractFailure]
  let blockers: [String]
}

struct ContractVerificationReport: Equatable, Sendable {
  let results: [ContractResult]
  let assumptions: [String]
  let replay: ContractReplay
}

struct VerifyOptions {
  let contractModule: ContractModule
  var workers: Int?
  var replayBackend: ContractReplayBackend?
}

private let contractModuleName = "Contract"

private func isObligationProved(_ obligation: ProofObligation) -> Bool {
  obligation.status == .proved || obligation.status == .trivial
}

private func getSectionsText(_ sections: [ContractSection]) -> String {
  "\(sections.map(\.text).joined(separator: "\n"))\n"
}

private func proveSections(
  _ sections: [ContractSection],
  _ workers: Int?
) async throws -> [Claim] {
  let lines = sections.map {
    $0.text.split(separator: "\n", omittingEmptySubsequences: false).count
  }
  var proveOptions = ProveOptions(source: getSectionsText(sections))
  proveOptions.workers = workers
  let proof = try await prove(proveOptions)
  if proof.missingProofCount > 0 {
    throw TlaInvariantError("The generated proof leaves out a step")
  }
  var failed: [Claim] = []
  let seen = OrderedSet<Int>()
  for obligation in proof.obligations {
    if isObligationProved(obligation) { continue }
    let lineText =
      obligation.location.split(separator: ":", omittingEmptySubsequences: false)
      .first.map(String.init) ?? ""
    let lineNumber = Int(lineText)
    var end = 0
    var matchIndex: Int?
    if let lineNumber {
      for (index, count) in lines.enumerated() {
        end += count
        if lineNumber <= end {
          matchIndex = index
          break
        }
      }
    }
    guard let matchIndex, sections.indices.contains(matchIndex),
      let claim = sections[matchIndex].claim
    else {
      throw TlaInvariantError(
        "The generated proof doesn't compose at \(obligation.location): \(obligation.text)"
      )
    }
    if !seen.has(matchIndex) {
      seen.add(matchIndex)
      failed.append(claim)
    }
  }
  return failed
}

private func getFailureAt(_ message: String, _ node: any ContractNode) -> ContractFailure {
  let file = node.getSourceFile()
  let start = (node as? any ContractLocationNode)?.start ?? 0
  let line = (file as? any ContractTextSourceFile)?.lineAndCharacter(of: start).line ?? 0
  return ContractFailure(
    message: contractCollapseWhitespace(message),
    path: file.fileName,
    line: line + 1
  )
}

private func getAssumptions(
  _ contractModule: ContractModule,
  _ formulas: ContractFormulas
) -> [String] {
  var list = ["Numbers are integers, and no result passes 2^53"]
  if contractModule.variables.contains(where: { $0.source != nil }) {
    list.append("Only this module's exported functions change its state")
  }
  for entry in contractModule.contracts.entries {
    let contract = entry.value
    for node in formulas.get(contract).preconditions {
      list.append(
        "Every caller of \(contract.subject.name) establishes \(describePrecondition(node))"
      )
    }
  }
  for fairness in contractModule.fairness {
    let condition =
      fairness.`operator` == .sf
      ? "if it can change the state again and again"
      : "while it can change the state"
    list.append("Something keeps calling \(fairness.contract.subject.name) \(condition)")
  }
  return list
}

private struct ProofEntry {
  let contract: ContractEntry
  let proof: ContractProof
}

func verifyContracts(_ options: VerifyOptions) async throws -> ContractVerificationReport {
  let contractModule = options.contractModule
  let lowering = createLowering(contractModule.specProgram)
  let formulas = try createContractFormulas(contractModule, lowering)
  let specification = try createSpecification(contractModule, formulas)
  let stepNames = getStepNames(specification)
  let contracts = contractModule.contracts.entries.map(\.value)
  let droppedGuesses = OrderedMap<String, OrderedSet<String>>()
  for contract in contracts {
    droppedGuesses.set(contract.subject.name, OrderedSet<String>())
  }

  func createProofs() throws -> [ProofEntry] {
    try contracts.map { contract in
      let stepName = stepNames.get(ObjectIdentifier(contract)) ?? ""
      let dropped = droppedGuesses.get(contract.subject.name) ?? OrderedSet<String>()
      let proof = try proveContract(
        ContractProofOptions(
          contractModule: contractModule,
          lowering: lowering,
          formulas: formulas,
          contract: contract,
          stepName: stepName,
          droppedGuesses: dropped
        )
      )
      return ProofEntry(contract: contract, proof: proof)
    }
  }

  func inferInvariants(_ first: [ProofEntry]) async throws
    -> (proofs: [ProofEntry], failed: [Claim])
  {
    var proofs = first
    while true {
      var allClaims = try claimInitialState(contractModule, lowering, formulas)
      for entry in proofs {
        allClaims.append(contentsOf: entry.proof.claims)
      }
      let safetySections = proveSafety(
        contractModuleName,
        contractModule,
        specification,
        allClaims
      )
      let failed = try await proveSections(safetySections, options.workers)
      let wrong = failed.filter { $0.guess != nil }
      if wrong.isEmpty {
        return (proofs: proofs, failed: failed)
      }
      for claim in wrong {
        if let guess = claim.guess {
          droppedGuesses.get(claim.owner)?.add(guess)
        }
      }
      proofs = try createProofs()
    }
  }

  let attempt = try await inferInvariants(try createProofs())
  let replay = try await replayContracts(contractModule, formulas, backend: options.replayBackend)
  let proofs = attempt.proofs
  let failures = OrderedMap<String, [ContractFailure]>()

  func addFailure(_ owner: String, _ failure: ContractFailure) {
    let found = failures.get(owner) ?? []
    let isRepeated = found.contains {
      $0.message == failure.message && $0.line == failure.line
    }
    if !isRepeated {
      failures.set(owner, found + [failure])
    }
  }

  for claim in attempt.failed {
    addFailure(claim.owner, getFailureAt(claim.message, claim.node))
  }
  for entry in proofs {
    let name = entry.contract.subject.name
    guard let guesses = entry.proof.guesses, failures.has(name) else { continue }
    let summary = guesses.size == 0 ? "nothing" : Array(guesses).joined(separator: ", ")
    addFailure(
      name,
      getFailureAt(
        "tla-ts knows only this about the loop: \(summary). Add what is missing with TLA.loopInvariant(\(name), …)",
        entry.contract.subject.node
      )
    )
  }
  if let initDef = contractModule.`init`, let initBody = initDef.lambda.body {
    let open = formulas.getOpenVariables(
      [initBody],
      try formulas.getStateSymbols(initDef)
    )
    for variable in open {
      addFailure(
        "init",
        getFailureAt(
          "\(initDef.name) doesn't say what \(variable.field) starts at",
          initDef.node
        )
      )
    }
  }
  for contract in contracts where contract.subject.isWriting {
    let formula = formulas.get(contract)
    for variable in formulas.getOpenVariables(formula.promises, formula.post) {
      addFailure(
        contract.subject.name,
        getFailureAt(
          "\(contract.definition.name) doesn't say what \(variable.field) becomes in every case: say what post.\(variable.field) is",
          contract.definition.node
        )
      )
    }
  }
  if let counterexample = replay.counterexample {
    let broken = contracts.first { $0.subject.name == counterexample.owner }
    let brokenName = broken?.definition.name ?? contractModule.`init`?.name ?? "undefined"
    let brokenNode: any ContractNode = broken?.subject.node ?? contractModule.subjectFile
    addFailure(
      counterexample.owner,
      getFailureAt(
        "A run of the module breaks \(brokenName): \(counterexample.text)",
        brokenNode
      )
    )
  }
  let uncovered = contractModule.functions.entries.compactMap { entry -> ModuleFunction? in
    let moduleFunction = entry.value
    guard moduleFunction.isExported && moduleFunction.isWriting,
      !contractModule.contracts.has(ObjectIdentifier(moduleFunction.symbol))
    else {
      return nil
    }
    return moduleFunction
  }
  for moduleFunction in uncovered {
    addFailure(
      moduleFunction.name,
      getFailureAt(
        "\(moduleFunction.name) changes the state and has no contract: export const … = TLA.contract(\(moduleFunction.name), …)",
        moduleFunction.node
      )
    )
  }
  let results = OrderedMap<String, ContractResult>()

  func addResult(_ name: String, _ kind: ContractResultKind, _ needed: [String]) {
    let found = failures.get(name) ?? []
    let blockers = needed.filter { results.get($0)?.status != .proved }
    let status: ContractResultStatus
    if !found.isEmpty {
      status = .failed
    } else if !blockers.isEmpty {
      status = .blocked
    } else {
      status = .proved
    }
    results.set(
      name,
      ContractResult(
        name: name,
        kind: kind,
        status: status,
        failures: found,
        blockers: blockers
      )
    )
  }

  if contractModule.`init` != nil { addResult("init", .`init`, []) }
  for moduleFunction in uncovered { addResult(moduleFunction.name, .action, []) }
  var pending = proofs
  while !pending.isEmpty {
    let ready = pending.filter { entry in
      entry.proof.dependencyFunctions.allSatisfy { results.has($0.name) }
    }
    let batch = ready.isEmpty ? pending : ready
    let batchIds = OrderedSet(batch.map { ObjectIdentifier($0.contract) })
    pending = pending.filter { !batchIds.has(ObjectIdentifier($0.contract)) }
    for entry in batch {
      let dependencyNames = entry.proof.dependencyFunctions.map(\.name)
      addResult(entry.contract.subject.name, .action, dependencyNames)
    }
  }
  let established = results.entries.map(\.key)
  for invariant in contractModule.invariants {
    addResult(invariant.name, .invariant, established)
  }
  let reachable = results.entries.map(\.key)
  for (index, property) in contractModule.liveness.enumerated() {
    let proved = OrderedSet<String>()
    for entry in results.entries
    where entry.value.kind == .liveness && entry.value.status == .proved {
      proved.add(entry.value.name)
    }
    let attempts = try proveLiveness(
      contractModuleName,
      contractModule,
      lowering,
      specification,
      index,
      proved
    )
    var claim: Claim?
    for sections in attempts {
      let failed = try await proveSections(sections, options.workers)
      claim = failed.first
      if claim == nil { break }
    }
    if claim != nil || attempts.isEmpty {
      let message =
        claim?.message
        ?? "\(property.name) needs fairness: without it, the module may never take another step"
      addFailure(property.name, getFailureAt(message, property.node))
    }
    addResult(property.name, .liveness, reachable)
  }
  return ContractVerificationReport(
    results: results.entries.map(\.value),
    assumptions: getAssumptions(contractModule, formulas),
    replay: replay
  )
}
