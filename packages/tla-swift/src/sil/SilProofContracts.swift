/// The theorems about contracts: one for every call of a function, with any arguments and state.
extension SilProofMaker {
  func proveContract(_ rule: SilFunction, _ contract: SilContract) throws {
    let name = SilTranslator.identifier(rule.name)
    let target = try findContractTarget(contract, of: rule, in: callableFunctions(module), rules)
    let types = silParameters(target)
    let owner = target.name.contains(".") ? types.last.flatMap { module.nominals[$0.type] } : nil
    guard owner != nil || !target.name.contains("."), owner?.kind != .object else {
      throw SilError(
        description: "the contract \(name) for \(target.name) is not translated for proofs yet")
    }
    let parameters = try readParameters(target, state: owner)
    var declared = try declaredParameters(rule, in: module)
    let previous = owner == nil ? try previousState(declared.last, globalFields, in: module) : nil
    if previous != nil { declared.removeLast() }
    let arguments = owner == nil ? types[...] : types.dropLast()
    let form = try SilContractForm(
      rule, of: target, arguments: arguments.map(\.type), outcome: outcomeTypes(target),
      states: owner.map { [$0.name, $0.name] } ?? previous?.types ?? [])

    try checkBodies(of: target, allowsLoops: true)
    try checkBodies(of: rule)
    var bounds = parameters.domains
    var holding: [String] = []
    var state = ""
    var changes: [(name: String, change: String)] = []
    var values = Array(parameters.arguments.prefix(arguments.count))
    if form.takesOutcome { values += outcomeValues(target, "done") }
    var after = "state"
    if let owner, let before = parameters.arguments.last {
      state = try readConstants(target)
      if let holds = holdsNames[owner.name] { holding.append("\(holds)(\(before))") }
      let id = target.blocks.first?.parameters.last?.id ?? -1
      let made = types.last?.isInout == true ? "done.c\(id)" : before
      if form.takesStates { values += [before, made] }
      changes = owner.fields.map { ($0.name, "\(made).\($0.name) = \(before).\($0.name)") }
    } else {
      let globals = try usedGlobals(of: [target, rule] + globalRules, previous?.values ?? [])
      let read = try makeGlobalState(globals)
      if !globals.isEmpty { bounds.insert("state \\in \(read.domain)", at: 0) }
      holding += read.constants
      if !globalRules.isEmpty { holding.append("Inv(state)") }
      state = "state"
      if translator.usesGlobals(target.symbol) { after = "done.g" }
      if form.takesStates { values += readPrevious(previous?.values ?? []) }
      changes = globals.filter { !$0.isConstant }.map { global in
        let field = translator.globalField(global.symbol)
        return (field, "\(after).\(field) = state.\(field)")
      }
    }
    let memory = owner == nil ? after : try readConstants(rule)
    var results = [ask(rule, values, memory)]
    if let modified = contract.modified {
      let known = Set(
        changes.map(\.name) + module.globals.map { translator.globalField($0.symbol) })
      if let unknown = modified.first(where: { !known.contains($0) }) {
        throw SilError(
          description:
            "the contract \(name) says that \(unknown) changes, and there is no such name")
      }
      results += changes.filter { !modified.contains($0.name) }.map(\.change)
    }
    let condition = try assume(
      target, parameters, state: owner == nil ? state : "", bounds: bounds,
      holding: holding.joined(separator: " /\\ "))
    let result = call(target, parameters.arguments, state)
    let ending = "done.k \\in {\"ret\", \"throw\"}"
    contractGoals.insert(goals.count)
    goals.append(makeTheorem(bounds, result, condition, ending, results))

    let copy = makeSpokenCopy(rule)
    let prefix = bounds.isEmpty ? "" : "\\A \(bounds.joined(separator: ", ")) : "
    let guards = condition.isEmpty ? "" : "(\(condition)) /\\ "
    // Only the copy's own answer counts here, so it needs no state of its own.
    silent.append(
      (
        name,
        "\(prefix)\(guards)(LET done == \(result) IN \(ending) /\\ \(ask(copy, values, memory)))"
      ))
  }

  /// Whether a rule holds for these values, with the global variables as they are in `memory`.
  func ask(_ rule: SilFunction, _ values: [String], _ memory: String) -> String {
    "(LET said == \(call(rule, values, memory)) IN said.k = \"ret\" /\\ said.r)"
  }

  /// The values of a `before` parameter, taken from the state before the call.
  func readPrevious(_ values: [String]) -> [String] {
    values.map { $0.replacingOccurrences(of: "G.", with: "state.") }
  }

  var globalFields: [(name: String, type: String)] {
    module.globals.map { (translator.globalField($0.symbol), $0.type) }
  }
}
