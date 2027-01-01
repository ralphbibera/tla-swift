/// The theorems about contracts: one for every call of a function, with any arguments and state.
extension SilProofMaker {
  func proveContract(_ rule: SilFunction, _ contract: SilContract) throws {
    let name = SilTranslator.identifier(rule.name)
    let target = try findContractTarget(contract, of: rule, in: callableFunctions(module), rules)
    let types = silParameters(target)
    let owner = target.name.contains(".") ? types.last.flatMap { module.nominals[$0.type] } : nil
    guard owner != nil || !target.name.contains(".") else {
      throw SilError(
        description: "the contract \(name) for \(target.name) is not translated for proofs yet")
    }
    let isObject = owner?.kind == .object
    if isObject, let owner { try checkObjectContract(target, owner, types.map(\.type)) }
    let parameters = try readParameters(target, state: owner)
    var declared = try declaredParameters(rule, in: module)
    let previous = owner == nil ? try previousState(declared.last, globalFields, in: module) : nil
    if previous != nil { declared.removeLast() }
    let arguments = owner == nil ? types[...] : types.dropLast()
    let form = try SilContractForm(
      rule, of: target, arguments: arguments.map(\.type), outcome: outcomeTypes(target),
      states: owner.map { [$0.name, $0.name] } ?? previous?.types ?? [])

    try checkBodies(of: target, allowsObject: isObject, allowsLoops: true)
    try checkBodies(of: rule, allowsObject: isObject)
    var given = parameters
    var heap = "<<>>"
    var bothStates = heap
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
      var made = types.last?.isInout == true ? "done.c\(id)" : before
      if isObject {
        heap = "<<\(before)>>"
        if translator.usesHeap(target.symbol) { made = "done.h[1]" }
        // The rule sees the object before and after the call as two objects.
        try requireNoIdentity(rule)
        bothStates = "<<\(before), \(made)>>"
        given.arguments[given.arguments.count - 1] = "1"
      }
      if form.takesStates { values += isObject ? ["1", "2"] : [before, made] }
      changes = owner.fields.map { ($0.name, "\(made).\($0.name) = \(before).\($0.name)") }
    } else {
      // The rules about the state say nothing about a call that neither reads nor changes it.
      let isApart = try usedGlobals(of: [target, rule], previous?.values ?? []).isEmpty
      let globals =
        try isApart ? [] : usedGlobals(of: [target, rule] + globalRules, previous?.values ?? [])
      let read = try makeGlobalState(globals)
      if !globals.isEmpty { bounds.insert("state \\in \(read.domain)", at: 0) }
      holding += read.constants
      if !globalRules.isEmpty, !isApart { holding.append("Inv(state)") }
      state = "state"
      if translator.usesGlobals(target.symbol) { after = "done.g" }
      if form.takesStates { values += readPrevious(previous?.values ?? []) }
      changes = globals.filter { !$0.isConstant }.map { global in
        let field = translator.globalField(global.symbol)
        return (field, "\(after).\(field) = state.\(field)")
      }
    }
    let memory = owner == nil ? after : try readConstants(rule)
    var results = [ask(rule, values, memory, heap: bothStates)]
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
      target, given, state: owner == nil ? state : "", heap: isObject ? heap : "",
      bounds: bounds, holding: holding.joined(separator: " /\\ "))
    let result = enter(target, given.arguments, state, heap: heap)
    let ending = "done.k \\in {\"ret\", \"throw\"}"
    let guarded = condition.isEmpty ? "" : "(\(condition)) => "
    promise(
      target, given.arguments, "state",
      "\(guarded)(\(ending) => (\(results.joined(separator: " /\\ "))))")
    contractGoals.insert(goals.count)
    goals.append(makeTheorem(bounds, result, condition, ending, results))

    let copy = makeSpokenCopy(rule)
    let prefix = bounds.isEmpty ? "" : "\\A \(bounds.joined(separator: ", ")) : "
    let guards = condition.isEmpty ? "" : "(\(condition)) /\\ "
    // Only the copy's own answer counts here, so it needs no state of its own.
    silent.append(
      (
        name,
        "\(prefix)\(guards)(LET done == \(result) IN \(ending) /\\ \(ask(copy, values, memory, heap: bothStates)))"
      ))
  }

  /// Whether a rule holds for these values, with the global variables as they are in `memory`.
  func ask(
    _ rule: SilFunction, _ values: [String], _ memory: String, heap: String = "<<>>"
  ) -> String {
    "(LET said == \(call(rule, values, memory, heap: heap)) IN said.k = \"ret\" /\\ said.r)"
  }

  /// A rule that asks which object it has would learn that the call changed it.
  private func requireNoIdentity(_ rule: SilFunction) throws {
    let casts = ["init_existential_ref", "ref_to_raw_pointer", "ref_to_unmanaged", "upcast"]
    for body in try completedBodies(of: rule) {
      for instruction in completedInstructions(body) {
        guard !casts.contains(instruction.name), !instruction.name.hasPrefix("unchecked_"),
          !instruction.text.contains("ObjectIdentifier"), !instruction.text.contains("AnyObject")
        else {
          throw SilError(
            description:
              "\(rule.name) compares objects, and before and after are copies in a contract")
        }
      }
    }
  }

  /// The heap of the proof holds only the object of the method.
  private func checkObjectContract(
    _ target: SilFunction, _ owner: SilNominal, _ types: [String]
  ) throws {
    try checkClass(owner)
    guard types.filter({ $0 == owner.name }).count == 1 else {
      throw SilError(
        description:
          "\(target.name) must take one object of \(owner.name): proofs can't tell whether two are the same"
      )
    }
    try checkErrors(target, owner.name)
    for type in resultTypes(target).map({ removeAttributes($0).type })
    where module.nominals.canHoldObjects(type) {
      throw SilError(
        description:
          "\(target.name) returns a \(type), which can be an object that the call changed")
    }
  }

  /// The values of a `before` parameter, taken from the state before the call.
  func readPrevious(_ values: [String]) -> [String] {
    values.map { $0.replacingOccurrences(of: "G.", with: "state.") }
  }

  var globalFields: [(name: String, type: String)] {
    module.globals.map { (translator.globalField($0.symbol), $0.type) }
  }
}
