/// tla-ts src/typescript/proof-module.ts
import Foundation

struct ProofModuleParameter {
  let name: String
  let domain: String
}

struct ProofModuleDefinition {
  let name: String
  let text: String
}

struct ProofModuleOperator {
  let name: String
  let parameters: [ProofModuleParameter]
}

struct ProofModuleAction {
  let name: String
  let parameters: [ProofModuleParameter]
  let text: String

  var asOperator: ProofModuleOperator {
    ProofModuleOperator(name: name, parameters: parameters)
  }
}

struct ProofModuleVariable {
  let name: String
  let domain: String
  let `init`: String
}

struct ProofModuleParts {
  let name: String
  let variables: [ProofModuleVariable]
  let definitions: [ProofModuleDefinition]
  let actions: [ProofModuleAction]
  let invariantDefinitions: [ProofModuleDefinition]
  let invariants: [ProofModuleOperator]
  let isEachInvariantProved: Bool
}

private let proofHelpersList: [ProofModuleDefinition] = [
  ProofModuleDefinition(name: "Abs", text: "Abs(a) == IF a >= 0 THEN a ELSE -a"),
  ProofModuleDefinition(name: "Max", text: "Max(a, b) == IF a >= b THEN a ELSE b"),
  ProofModuleDefinition(name: "Min", text: "Min(a, b) == IF a <= b THEN a ELSE b"),
  ProofModuleDefinition(
    name: "Remainder",
    text: "Remainder(a, b) == IF a >= 0 THEN a % Abs(b) ELSE -((-a) % Abs(b))"),
  ProofModuleDefinition(
    name: "TruncDiv", text: "TruncDiv(a, b) == IF a >= 0 THEN a \\div b ELSE -((-a) \\div b)"),
  ProofModuleDefinition(
    name: "FloorDiv", text: "FloorDiv(a, b) == IF b > 0 THEN a \\div b ELSE (-a) \\div (-b)"),
  ProofModuleDefinition(name: "CeilDiv", text: "CeilDiv(a, b) == -((-a) \\div b)"),
]

let proofModuleNames: Set<String> = Set(
  ["TypeOK", "Inv", "Invariance"] + proofHelpersList.map(\.name))

private func isWordUnit(_ unit: UInt16) -> Bool {
  (unit >= 65 && unit <= 90) || (unit >= 97 && unit <= 122) || (unit >= 48 && unit <= 57)
    || unit == 95
}

private func getCalledNames(_ text: String) -> [String] {
  let units = Array(text.utf16)
  var names: [String] = []
  var index = 0
  while index < units.count {
    if isWordUnit(units[index]) {
      let start = index
      while index < units.count && isWordUnit(units[index]) { index += 1 }
      if index < units.count && units[index] == 40 {
        names.append(String(decoding: units[start..<index], as: UTF16.self))
      }
      continue
    }
    index += 1
  }
  return names
}

private func getHelpers(_ texts: [String]) -> [ProofModuleDefinition] {
  let called = OrderedSet<String>()
  for text in texts {
    for name in getCalledNames(text) { called.add(name) }
  }
  for helper in proofHelpersList.reversed() {
    if called.has(helper.name) {
      for name in getCalledNames(helper.text) { called.add(name) }
    }
  }
  return proofHelpersList.filter { called.has($0.name) }
}

private func formatList(_ name: String, _ bullet: String, _ items: [String]) -> String {
  if items.count == 1 { return "\(name) == \(items[0])" }
  let indent = String(repeating: " ", count: name.utf16.count + 4)
  return "\(name) == \(items.map { "\(bullet) \($0)" }.joined(separator: "\n\(indent)"))"
}

private func formatBounds(_ op: ProofModuleOperator) -> String {
  op.parameters.map { "\($0.name) \\in \($0.domain)" }.joined(separator: ", ")
}

func proofModuleFormatCall(_ op: ProofModuleOperator) -> String {
  if op.parameters.isEmpty { return op.name }
  return "\(op.name)(\(op.parameters.map(\.name).joined(separator: ", ")))"
}

func proofModuleFormat(_ parts: ProofModuleParts) -> String {
  let actions = parts.actions
  let helperTexts =
    parts.definitions.map(\.text) + actions.map(\.text) + parts.invariantDefinitions.map(\.text)
    + parts.variables.map(\.`init`)
  let definitions = getHelpers(helperTexts) + parts.definitions
  let definitionNames = definitions.map(\.name) + parts.invariantDefinitions.map(\.name)
  let variableNames = parts.variables.map(\.name)
  func formatDefs(_ names: String...) -> String {
    "DEF \((names + definitionNames).joined(separator: ", "))"
  }
  let invariantTexts = parts.invariants.map { invariant in
    invariant.parameters.isEmpty
      ? invariant.name
      : "\\A \(formatBounds(invariant)) : \(proofModuleFormatCall(invariant))"
  }
  let goals = ["TypeOK"] + invariantTexts
  let goalSteps = goals.indices.map { "<3>\($0 + 1)" }
  func proveGoals(_ step: String, _ facts: String) -> String {
    if !parts.isEachInvariantProved { return "    BY \(step) \(facts)" }
    var lines: [String] = []
    for (index, goal) in goals.enumerated() {
      let deps = ([step] + Array(goalSteps[..<index])).joined(separator: ", ")
      lines.append("    \(goalSteps[index]). (\(goal))'\n      BY \(deps) \(facts)")
    }
    lines.append("    <3>. QED BY \(goalSteps.joined(separator: ", ")) DEF Inv")
    return lines.joined(separator: "\n")
  }
  var steps: [String] = []
  for (index, action) in actions.enumerated() {
    let assumed =
      action.parameters.isEmpty
      ? action.name
      : "NEW \(action.parameters.map { "\($0.name) \\in \($0.domain)" }.joined(separator: ", NEW ")), \(proofModuleFormatCall(action.asOperator))"
    steps.append(
      "  <2>\(index + 1). ASSUME \(assumed) PROVE Inv'\n\(proveGoals("<2>\(index + 1)", formatDefs("Inv", "TypeOK", action.name, "vars")))"
    )
  }
  steps.append(
    "  <2>\(actions.count + 1). CASE UNCHANGED vars\n    BY <2>\(actions.count + 1) \(formatDefs("Inv", "TypeOK", "vars"))"
  )
  let stepLabels = steps.indices.map { "<2>\($0 + 1)" }.joined(separator: ", ")
  var sections: [String] = [
    "---- MODULE \(parts.name) ----\nEXTENDS Integers, Sequences, FiniteSets, TLAPS",
    "VARIABLE\(variableNames.count == 1 ? "" : "S") \(variableNames.joined(separator: ", "))",
    "vars == <<\(variableNames.joined(separator: ", "))>>",
  ]
  sections.append(contentsOf: definitions.map(\.text))
  sections.append(
    formatList("TypeOK", "/\\", parts.variables.map { "\($0.name) \\in \($0.domain)" }))
  sections.append(formatList("Init", "/\\", parts.variables.map(\.`init`)))
  sections.append(contentsOf: actions.map(\.text))
  let nextItems =
    actions.isEmpty
    ? ["UNCHANGED vars"]
    : actions.map { action in
      action.parameters.isEmpty
        ? action.name
        : "\\E \(formatBounds(action.asOperator)) : \(proofModuleFormatCall(action.asOperator))"
    }
  sections.append(formatList("Next", "\\/", nextItems))
  sections.append("Spec == Init /\\ [][Next]_vars")
  sections.append(contentsOf: parts.invariantDefinitions.map(\.text))
  sections.append(formatList("Inv", "/\\", goals))
  sections.append(
    ([
      "THEOREM Invariance == Spec => []Inv",
      "<1>1. Init => Inv\n  BY \(formatDefs("Init", "Inv", "TypeOK"))",
      "<1>2. Inv /\\ [Next]_vars => Inv'",
      "  <2> SUFFICES ASSUME Inv, [Next]_vars PROVE Inv' OBVIOUS",
    ] + steps + [
      "  <2>. QED BY \(stepLabels) DEF Next",
      "<1>. QED BY <1>1, <1>2, PTL DEF Spec",
    ]).joined(separator: "\n"))
  for invariant in invariantTexts {
    let wrapped = invariant.hasPrefix("\\A") ? "(\(invariant))" : invariant
    sections.append("THEOREM Spec => []\(wrapped) BY Invariance, PTL DEF Inv")
  }
  sections.append("====")
  return "\(sections.joined(separator: "\n\n"))\n"
}
