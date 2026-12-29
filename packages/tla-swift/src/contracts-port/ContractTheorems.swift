/// tla-ts src/contracts/theorems.ts
import Foundation

private func getStepName(_ action: ContractActionSpec) -> String {
  action.bounds.isEmpty ? action.call : "\(action.contract.definition.name)Step"
}

func getStepNames(_ specification: ContractSpecification) -> OrderedMap<ObjectIdentifier, String> {
  let map = OrderedMap<ObjectIdentifier, String>()
  for action in specification.actions {
    map.set(ObjectIdentifier(action.contract), getStepName(action))
  }
  return map
}

private func getPresentStep(_ specification: ContractSpecification, _ name: String) -> String {
  specification.actions
    .filter { $0.contract.definition.name == name }
    .map(getStepName)
    .joined()
}

private func createPrelude(
  _ contractModule: ContractModule,
  _ specification: ContractSpecification
) -> (text: String, steps: [ContractActionSpec]) {
  let generated = contractModule.generated
  let variables = contractModule.variables.map(\.name)
  let steps = specification.actions.filter { $0.contract.subject.isWriting }
  let fairNames = contractModule.fairness.map { fairness in
    "\(fairness.`operator`.rawValue)_\(generated.vars)(\(getPresentStep(specification, fairness.contract.definition.name)))"
  }
  var sections: [String] = ["EXTENDS Integers, Sequences, FiniteSets, TLAPS"]
  if !variables.isEmpty {
    sections.append(
      "VARIABLES \(variables.joined(separator: ", "))\n\n\(generated.vars) == <<\(variables.joined(separator: ", "))>>"
    )
  }
  sections.append(specification.definitions)
  for fairness in contractModule.fairness {
    if let action = specification.actions.first(where: {
      ObjectIdentifier($0.contract) == ObjectIdentifier(fairness.contract)
    }), !action.bounds.isEmpty {
      sections.append("\(getStepName(action)) ==\n  \(quantifyBounds(action.bounds, action.call))")
    }
  }
  if !variables.isEmpty {
    let initName = contractModule.`init`?.name ?? ""
    sections.append("\(generated.`init`) ==\(joinTerms("/\\", [generated.typeOk, initName]))")
    let nextBody: String
    if steps.isEmpty {
      nextBody = "\n  UNCHANGED \(generated.vars)"
    } else {
      let stepDisjunction = joinTerms(
        "\\/",
        steps.map { quantifyBounds($0.bounds, $0.call) }
      )
      nextBody = joinTerms("/\\", ["\(generated.typeOk)'", stepDisjunction])
    }
    sections.append("\(generated.next) ==\(nextBody)")
    let specTerms = [generated.`init`, "[][\(generated.next)]_\(generated.vars)"] + fairNames
    sections.append("\(generated.spec) ==\(joinTerms("/\\", specTerms))")
    let invTerms = [generated.typeOk] + contractModule.invariants.map(\.name)
    sections.append("\(generated.inv) ==\(joinTerms("/\\", invTerms))")
  }
  return (text: sections.filter { !$0.isEmpty }.joined(separator: "\n\n"), steps: steps)
}

private func getDefinitionNames(
  _ contractModule: ContractModule,
  _ specification: ContractSpecification
) -> [String] {
  var names = specification.names
  for fairness in contractModule.fairness {
    for action in specification.actions
    where ObjectIdentifier(action.contract) == ObjectIdentifier(fairness.contract)
      && !action.bounds.isEmpty
    {
      names.append(getStepName(action))
    }
  }
  if !contractModule.variables.isEmpty {
    names.append(contentsOf: [
      contractModule.generated.vars,
      contractModule.generated.`init`,
      contractModule.generated.inv,
    ])
  }
  return names
}

private func proveInvariance(
  _ contractModule: ContractModule,
  _ steps: [ContractActionSpec],
  _ definitionNames: [String]
) -> [ContractSection] {
  let definitions = "DEF \(definitionNames.joined(separator: ", "))"
  let invariants = contractModule.invariants
  let generated = contractModule.generated

  func proveInvariants(
    _ level: Int,
    _ facts: [String],
    _ prime: String,
    _ message: String,
    _ node: any ContractNode
  ) -> [ContractSection] {
    let indent = String(repeating: " ", count: max(0, level * 2 - 2))
    var result: [ContractSection] = []
    let byFacts = (["SMT"] + facts).joined(separator: ", ")
    for (index, invariant) in invariants.enumerated() {
      let text =
        "\(indent)<\(level)>\(index + 1). \(invariant.name)\(prime)\n\(indent)  BY \(byFacts) \(definitions)"
      let claim = Claim(
        owner: invariant.name,
        message: "\(message) \(invariant.name) false",
        node: node,
        assumptions: [],
        goal: simple(invariant.name)
      )
      result.append(ContractSection(text: text, claim: claim))
    }
    let stepRefs = facts + invariants.indices.map { "<\(level)>\($0 + 1)" }
    result.append(
      ContractSection(
        text:
          "\(indent)<\(level)>. QED BY \(stepRefs.joined(separator: ", ")) DEF \(generated.inv), \(generated.`init`)"
      )
    )
    return result
  }

  var sections: [ContractSection] = [
    ContractSection(
      text:
        "THEOREM \(generated.invariance) == \(generated.spec) => []\(generated.inv)\n<1>1. \(generated.`init`) => \(generated.inv)\n  <2> SUFFICES ASSUME \(generated.`init`) PROVE \(generated.inv) OBVIOUS"
    )
  ]
  let initLabel = contractModule.`init`?.name ?? "undefined"
  let initNode: any ContractNode = contractModule.`init`?.node ?? contractModule.main.file
  sections.append(
    contentsOf: proveInvariants(2, [], "", "\(initLabel) can start with", initNode)
  )
  sections.append(
    ContractSection(
      text:
        "<1>2. \(generated.inv) /\\ [\(generated.next)]_\(generated.vars) => \(generated.inv)'\n  <2> SUFFICES ASSUME \(generated.inv), [\(generated.next)]_\(generated.vars) PROVE \(generated.inv)' OBVIOUS"
    )
  )
  for (index, action) in steps.enumerated() {
    let assumeList = (["\(generated.typeOk)'"] + assumeBounds(action.bounds) + [action.call])
      .joined(separator: ", ")
    sections.append(
      ContractSection(
        text: "  <2>\(index + 1). ASSUME \(assumeList) PROVE \(generated.inv)'"
      )
    )
    sections.append(
      contentsOf: proveInvariants(
        3,
        ["<2>\(index + 1)"],
        "'",
        "\(action.contract.definition.name) can make",
        action.contract.definition.node
      )
    )
  }
  let qedRefs = (0..<(steps.count + 1)).map { "<2>\($0 + 1)" }.joined(separator: ", ")
  sections.append(
    ContractSection(
      text: [
        "  <2>\(steps.count + 1). CASE UNCHANGED \(generated.vars)\n    BY SMT, <2>\(steps.count + 1) \(definitions)",
        "  <2>. QED BY \(qedRefs) DEF \(generated.next)",
        "<1>. QED BY <1>1, <1>2, PTL DEF \(generated.spec)",
      ].joined(separator: "\n")
    )
  )
  return sections
}

func proveSafety(
  _ name: String,
  _ contractModule: ContractModule,
  _ specification: ContractSpecification,
  _ claims: [Claim]
) -> [ContractSection] {
  let prelude = createPrelude(contractModule, specification)
  let definitionNames = getDefinitionNames(contractModule, specification)
  let hasState = !contractModule.variables.isEmpty
  var sections: [ContractSection] = [
    ContractSection(text: "---- MODULE \(name) ----\n\(prelude.text)")
  ]
  for claim in claims {
    let assumePrefix: String
    if claim.assumptions.isEmpty {
      assumePrefix = ""
    } else {
      assumePrefix =
        "ASSUME \(claim.assumptions.joined(separator: ",\n               "))\n        PROVE  "
    }
    let proofLine: String
    if claim.isEnabledness == true {
      proofLine = "  BY SMT, ExpandENABLED DEF \(definitionNames.joined(separator: ", "))"
    } else if hasState {
      let invNames = ([contractModule.generated.typeOk] + contractModule.invariants.map(\.name))
        .joined(separator: ", ")
      proofLine = "  BY SMT DEF \(invNames)"
    } else {
      proofLine = "  BY SMT"
    }
    sections.append(
      ContractSection(
        text: "THEOREM \(assumePrefix)\(claim.goal.text)\n\(proofLine)",
        claim: claim
      )
    )
  }
  if hasState {
    sections.append(contentsOf: proveInvariance(contractModule, prelude.steps, definitionNames))
  }
  sections.append(ContractSection(text: "===="))
  return sections
}

private struct LivenessLemma {
  let name: String
  let theorem: String
  let cause: String
}

func proveLiveness(
  _ name: String,
  _ contractModule: ContractModule,
  _ lowering: Lowering,
  _ specification: ContractSpecification,
  _ index: Int,
  _ proved: OrderedSet<String>
) throws -> [[ContractSection]] {
  let prelude = createPrelude(contractModule, specification)
  let defNames = getDefinitionNames(contractModule, specification) + [contractModule.generated.next]
  let definitions = "DEF \(defNames.joined(separator: ", "))"
  let generated = contractModule.generated
  let formula = contractModule.liveness[index]
  let temporal = try readTemporal(contractModule, lowering, formula)
  var lemmas: [LivenessLemma] = []
  for earlier in contractModule.liveness.prefix(index) {
    let read = try readTemporal(contractModule, lowering, earlier)
    if read.kind == "leadsTo" && proved.has(earlier.name), read.terms.count >= 2 {
      lemmas.append(
        LivenessLemma(
          name: earlier.name,
          theorem:
            "THEOREM \(earlier.name) == \(generated.spec) => ((\(read.terms[0])) ~> (\(read.terms[1])))\n  PROOF OMITTED",
          cause: read.terms[0]
        )
      )
    }
  }
  let claim = Claim(
    owner: formula.name,
    message: "\(formula.name) doesn't follow from the fair actions and the properties before it",
    node: formula.node,
    assumptions: [],
    goal: simple(formula.name)
  )
  func wrap(_ theorem: String, _ proof: [String]) -> [ContractSection] {
    var headerParts = [
      "---- MODULE \(name) ----\n\(prelude.text)",
      "THEOREM \(generated.invariance) == \(generated.spec) => []\(generated.inv)\n  PROOF OMITTED",
    ]
    headerParts.append(contentsOf: lemmas.map(\.theorem))
    let theoremLines = (["THEOREM \(formula.name) == \(generated.spec) => \(theorem)"] + proof)
      .joined(separator: "\n")
    return [
      ContractSection(text: headerParts.joined(separator: "\n\n")),
      ContractSection(text: theoremLines, claim: claim),
      ContractSection(text: "===="),
    ]
  }
  let facts = ([generated.invariance] + lemmas.map(\.name)).joined(separator: ", ")
  let first = temporal.terms.indices.contains(0) ? temporal.terms[0] : ""
  let second = temporal.terms.indices.contains(1) ? temporal.terms[1] : ""
  if temporal.kind == "always" {
    return [
      wrap(
        "[](\(first))",
        [
          "<1>1. \(generated.inv) => (\(first))\n  BY SMT \(definitions)",
          "<1>. QED BY <1>1, \(generated.invariance), PTL",
        ])
    ]
  }
  if temporal.kind == "eventually" {
    let disjuncts = (lemmas.map { "(\($0.cause))" } + ["(\(first))"]).joined(separator: " \\/ ")
    return [
      wrap(
        "<>(\(first))",
        [
          "<1>1. \(generated.`init`) => \(disjuncts)\n  BY SMT \(definitions)",
          "<1>. QED BY <1>1, \(facts), PTL DEF \(generated.spec)",
        ])
    ]
  }
  let theorem = "((\(first)) ~> (\(second)))"
  var attempts: [[ContractSection]] = contractModule.fairness.map { fairness in
    let step = getPresentStep(specification, fairness.contract.definition.name)
    return wrap(
      theorem,
      [
        "<1>1. \(generated.inv) /\\ (\(first)) /\\ [\(generated.next)]_\(generated.vars) => (\(first))' \\/ (\(second))'\n  BY SMT \(definitions)",
        "<1>2. \(generated.inv) /\\ (\(first)) /\\ <<\(step)>>_\(generated.vars) => (\(second))'\n  BY SMT \(definitions)",
        "<1>3. \(generated.inv) /\\ (\(first)) => ENABLED <<\(step)>>_\(generated.vars)\n  BY SMT, ExpandENABLED \(definitions)",
        "<1>. QED BY <1>1, <1>2, <1>3, \(generated.invariance), PTL DEF \(generated.spec)",
      ])
  }
  if !lemmas.isEmpty {
    let disjuncts = (lemmas.map { "(\($0.cause))" } + ["(\(second))"]).joined(separator: " \\/ ")
    attempts.append(
      wrap(
        theorem,
        [
          "<1>1. \(generated.inv) /\\ (\(first)) => \(disjuncts)\n  BY SMT \(definitions)",
          "<1>. QED BY <1>1, \(facts), PTL DEF \(generated.spec)",
        ])
    )
  }
  return attempts
}
