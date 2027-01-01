/// The steps that each loop goes through, by the one that starts a turn.
func findLoopSteps(
  _ labels: [String], _ next: [String: [String]], start: String?, in name: String
) throws -> [String: Set<String>] {
  var loops: [String: Set<String>] = [:]
  var pending = [Set(labels)]
  while let region = pending.popLast() {
    for loop in findCycles(labels, region, next) {
      let entries = labels.filter { label in
        loop.contains(label)
          && (label == start
            || next.contains { !loop.contains($0.key) && $0.value.contains(label) })
      }
      guard entries.count == 1 else {
        throw SilError(description: "a loop in \(name) can be entered in more than one place")
      }
      loops[entries[0]] = loop
      pending.append(loop.subtracting(entries))
    }
  }
  return loops
}

/// The groups of steps that can each reach all the others and themselves.
private func findCycles(
  _ labels: [String], _ region: Set<String>, _ next: [String: [String]]
) -> [Set<String>] {
  func reach(_ start: String) -> Set<String> {
    var found: Set<String> = []
    var pending = [start]
    while let label = pending.popLast() {
      for target in next[label] ?? [] where region.contains(target) {
        if found.insert(target).inserted { pending.append(target) }
      }
    }
    return found
  }
  let reached = Dictionary(uniqueKeysWithValues: region.map { ($0, reach($0)) })
  var done: Set<String> = []
  var cycles: [Set<String>] = []
  for label in labels where region.contains(label) && !done.contains(label) {
    guard let forward = reached[label], forward.contains(label) else { continue }
    let cycle = forward.filter { reached[$0]?.contains(label) == true }
    done.formUnion(cycle)
    cycles.append(cycle)
  }
  return cycles
}

/// The loops of a function and what the proof knows at the start of each turn.
extension SilFunction {
  /// The first block of each loop, in the order of the code.
  func findLoopHeads() throws -> [String] {
    let labels = blocks.map(\.label)
    let next = Dictionary(uniqueKeysWithValues: blocks.map { ($0.label, targets($0, in: blocks)) })
    let loops = try findLoopSteps(labels, next, start: labels.first, in: name)
    return labels.filter { loops[$0] != nil }
  }

  /// The variables that have a name in the source, with the name and type of each in the proof.
  func findNamedVariables() -> [(source: String, name: String, type: String)] {
    var found: [(source: String, name: String, type: String)] = []
    let parameters = blocks.first?.parameters ?? []
    for line in lines.prefix(while: { !$0.hasPrefix("bb") }) where line.hasPrefix("// %") {
      guard let source = silBetween(String(line), "\"", "\""),
        let id = Int(line.dropFirst(4).prefix { $0.isNumber }),
        let parameter = parameters.first(where: { $0.id == id })
      else { continue }
      let isAddress = parameter.type.hasPrefix("*")
      found.append(
        (source, (isAddress ? "c" : "v") + "\(id)", String(parameter.type.drop { $0 == "*" })))
    }
    for instruction in blocks.flatMap(\.instructions) where instruction.name == "alloc_stack" {
      let parts = silSplit(instruction.text)
      guard let id = instruction.results.first, let type = parts.first?.split(separator: "$").last,
        let source = parts.first(where: { $0.hasPrefix("name \"") })
      else { continue }
      found.append((String(source.dropFirst(6).dropLast()), "c\(id)", String(type)))
    }
    return found
  }
}

/// The variables that a stated condition takes, by the names of its parameters.
func matchVariables(
  _ condition: SilFunction, of function: SilFunction,
  _ known: [(source: String, name: String, type: String)]
) throws -> [String] {
  let wanted = condition.findNamedVariables().filter { $0.name.hasPrefix("v") }
  let types = SilTranslator.parameterTypes(condition.type).map { removeAttributes($0).type }
  var arguments: [String] = []
  for (index, type) in types.enumerated() {
    let id = condition.blocks.first?.parameters[index].id
    guard let source = wanted.first(where: { $0.name == "v\(id ?? -1)" })?.source else {
      throw SilError(description: "\(condition.name) needs a name for each parameter")
    }
    let own = known.filter { $0.source == source }
    let iterators = known.filter {
      $0.source == "$\(source)$generator" && isRangeIterator($0.type)
    }
    let me = known.filter { $0.source == "self" && $0.type == type }
    if own.count == 1, own[0].type == type {
      arguments.append(own[0].name)
    } else if own.isEmpty, iterators.count == 1, type == "Int" {
      arguments.append("\(iterators[0].name).at")
    } else if own.isEmpty, iterators.isEmpty, me.count == 1 {
      arguments.append(me[0].name)
    } else {
      throw SilError(
        description:
          "\(condition.name) names \(source), and \(function.name) has no single \(type) of that name there"
      )
    }
  }
  return arguments
}

/// The top-level function that a tag is above and that returns a condition.
func findCondition(_ name: String, in module: SilModule) throws -> SilFunction {
  let found = callableFunctions(module).filter {
    !$0.name.contains(".") && $0.type.contains("@convention(thin)")
      && SilTranslator.identifier($0.name) == name
  }
  guard found.count == 1, returnedType(found[0]) == "Bool", !isGeneric(found[0]),
    !found[0].isAsync, !found[0].type.contains("@error"), !found[0].type.contains("@inout")
  else {
    throw SilError(description: "\(name) must be one top-level function that returns Bool")
  }
  try requireReadOnly(found[0], in: module)
  if case .possible(let type) = findWrite(of: found[0], in: module) {
    throw SilError(description: "\(name) can change a \(type), and a condition may only read")
  }
  return found[0]
}

/// The function that a tag names, such as `sum` or `Cart.sum`.
func findNamedFunction(_ name: String, in module: SilModule) throws -> SilFunction {
  let found = module.order.compactMap { module.functions[$0] }.filter { function in
    !function.isLibrary && !function.name.contains(" #")
      && (SilTranslator.identifier(function.name) == name
        || function.name.prefix { $0 != "(" } == name)
  }
  guard found.count == 1 else {
    throw SilError(description: "\(found.count) functions are named \(name)")
  }
  return found[0]
}

/// The condition for each loop of a function, which needs one for every loop.
func matchLoops(
  _ function: SilFunction, _ stated: [SilFunction]
) throws -> [(head: String, invariant: SilFunction)] {
  let heads = try function.findLoopHeads()
  guard stated.count == heads.count else {
    throw SilError(
      description:
        "\(function.name) has \(heads.count) \(heads.count == 1 ? "loop" : "loops") and \(stated.count) of them have a @loopInvariant: state what holds at the start of each turn"
    )
  }
  return zip(heads, stated).map { ($0, $1) }
}

extension SilProofMaker {
  /// Gives each loop that a completed call runs the invariant that the rule file states for it.
  func addLoops(of functions: [SilFunction]) throws {
    for function in functions where !loopFunctions.contains(function.symbol) {
      let heads = try function.findLoopHeads()
      if heads.isEmpty { continue }
      let ending = Set(completedBlocks(function).map(\.label))
      guard ending.isSuperset(of: heads) else {
        throw SilError(description: "a loop in \(function.name) never ends")
      }
      let stated = loopInvariants.filter { $0.function === function }.map(\.invariant)
      if stated.isEmpty {
        loopFunctions.insert(function.symbol)
        for head in heads {
          plainLoops["\(translator.operatorName(function.symbol))_\(head)"] = function
        }
        continue
      }
      loopFunctions.insert(function.symbol)
      for (head, invariant) in try matchLoops(function, stated) {
        loops["\(translator.operatorName(function.symbol))_\(head)"] = (function, invariant)
      }
    }
  }

  /// Defines what holds at the start of each turn, once the parameters of the loops are known.
  func defineLoops() throws -> [String: String] {
    var names: [String: String] = [:]
    for definition in translator.definitions {
      let head = definition.components(separatedBy: " ==\n")[0]
      guard let loop = loops[String(head.prefix { $0 != "(" })] else { continue }
      let list = head.contains("(") ? silBetween(head, "(", ")") ?? "" : ""
      let parameters = list.isEmpty ? [] : list.components(separatedBy: ", ")
      let known = loop.function.findNamedVariables().filter { parameters.contains($0.name) }
      let condition = try makeCondition(loop.invariant, of: loop.function, known, parameters)
      let ranges = known.filter { isRangeIterator($0.type) }.map {
        "\($0.name).at <= \($0.name).end"
      }
      let name = "Turn\(names.count + 1)"
      definitions.append(
        "\(name)\(list.isEmpty ? "" : "(\(list))") == \((ranges + [condition]).joined(separator: " /\\ "))"
      )
      names[String(head.prefix { $0 != "(" })] = name
    }
    guard names.count == loops.count else {
      throw SilError(description: "a loop with a @loopInvariant can't be found in the translation")
    }
    return names
  }

  /// A loop without a @loopInvariant keeps the rules about the state, or the proof fails.
  func definePlainLoops(_ found: Set<String>) -> [String: String] {
    var names: [String: String] = [:]
    for definition in translator.definitions {
      let head = definition.components(separatedBy: " ==\n")[0]
      let own = String(head.prefix { $0 != "(" })
      guard found.contains(own), loops[own] == nil else { continue }
      let list = head.contains("(") ? silBetween(head, "(", ")") ?? "" : ""
      let parameters = list.isEmpty ? [] : list.components(separatedBy: ", ")
      let known = plainLoops[own]?.findNamedVariables().filter { parameters.contains($0.name) }
      var conditions = (known ?? []).filter { isRangeIterator($0.type) }.map {
        "\($0.name).at <= \($0.name).end"
      }
      if parameters.contains("g"), !globalRules.isEmpty { conditions.append("Inv(g)") }
      for item in known ?? [] where item.source == "self" {
        if let holds = holdsNames[item.type] {
          let isObject = module.nominals[item.type]?.kind == .object
          if isObject, !parameters.contains("h") { continue }
          conditions.append("\(holds)(\(isObject ? "h[1]" : item.name))")
        }
      }
      let name = "Plain\(names.count + 1)"
      let condition = conditions.isEmpty ? "TRUE" : conditions.joined(separator: " /\\ ")
      definitions.append("\(name)\(list.isEmpty ? "" : "(\(list))") == \(condition)")
      names[own] = name
    }
    return names
  }

  /// Adds what the rule file lets the proof take for granted at the start of a call.
  func assume(
    _ function: SilFunction,
    _ parameters: (arguments: [String], types: [(type: String, isInout: Bool)], domains: [String]),
    state: String, heap: String = "", bounds: [String], holding: String
  ) throws -> String {
    var conditions = holding.isEmpty ? [] : [holding]
    let named = function.findNamedVariables()
    let entry = function.blocks.first?.parameters ?? []
    let known = zip(entry, zip(parameters.arguments, parameters.types)).compactMap { block, given in
      named.first { $0.name.dropFirst() == "\(block.id)" }.map {
        (source: $0.source, name: given.0, type: given.1.type)
      }
    }
    for (index, item) in assumptions.enumerated() {
      let types = SilTranslator.parameterTypes(item.condition.type)
      if let wanted = item.function {
        guard wanted === function else { continue }
        notes.append("assumed: \(item.condition.name) holds at each call of \(function.name)")
      } else {
        guard types.isEmpty, !state.isEmpty else { continue }
        addNote("assumed: \(item.condition.name) holds before each call")
      }
      usedAssumptions.insert(index)
      let globals = state.isEmpty ? try readConstants(item.condition) : state
      conditions.append(
        try makeCondition(
          item.condition, of: function, known, heap.isEmpty ? ["g"] : ["g", "h"], state: globals,
          heap: heap))
    }
    let assumed = conditions.joined(separator: " /\\ ")
    if conditions.count > (holding.isEmpty ? 0 : 1) || holding.contains(" /\\ ") {
      let prefix = bounds.isEmpty ? "" : "\\A \(bounds.joined(separator: ", ")) : "
      examples.append((function.name, prefix + assumed))
    }
    return assumed
  }

  /// Adds what the rule file takes for granted about each value of the type before a call.
  func assumeState(
    _ nominal: SilNominal, _ value: String, holding: String
  ) throws -> String {
    var conditions = [holding]
    for (index, item) in assumptions.enumerated() where item.function == nil {
      let types = SilTranslator.parameterTypes(item.condition.type).map {
        removeAttributes($0).type
      }
      guard types == [nominal.name] else { continue }
      let isObject = nominal.kind == .object
      try checkBodies(of: item.condition, allowsObject: isObject)
      let result = call(
        item.condition, [isObject ? "1" : value], try readConstants(item.condition),
        heap: "<<\(value)>>")
      conditions.append("(\(result).k = \"ret\" /\\ \(result).r)")
      usedAssumptions.insert(index)
      addNote("assumed: \(item.condition.name) holds before each call")
    }
    return conditions.joined(separator: " /\\ ")
  }

  var hasStateAssumption: Bool { assumptions.contains { $0.function == nil } }

  /// The functions whose theorems hold only under an assumption.
  func assumingFunctions() -> Set<String> {
    if hasStateAssumption { return Set(coverage.functions.map(\.symbol)) }
    return Set(assumptions.compactMap { $0.function?.symbol })
  }

  /// For each loop, the variables that refer to an object. A turn must leave them as they are.
  func findObjectNames() throws -> [String: Set<String>] {
    loops.mapValues(\.function).merging(plainLoops) { first, _ in first }.mapValues { function in
      Set(
        (function.blocks.first?.parameters ?? []).filter {
          module.nominals[$0.type]?.kind == .object
        }.map { "v\($0.id)" })
    }
  }

  private func addNote(_ note: String) {
    if !notes.contains(note) { notes.append(note) }
  }

  /// Whether a stated condition holds, with its parameters taken from the variables of the same name.
  func makeCondition(
    _ condition: SilFunction, of function: SilFunction,
    _ known: [(source: String, name: String, type: String)], _ available: [String],
    state: String = "g", heap: String = "h"
  ) throws -> String {
    let arguments = try matchVariables(condition, of: function, known)
    try checkBodies(of: condition, allowsObject: true)
    // The bodies of some library functions use memory that the translation doesn't need.
    let readsObjects = try completedBodies(of: condition).contains {
      completedInstructions($0).contains { $0.name == "ref_element_addr" }
    }
    for (name, isUsed) in [
      ("g", translator.usesGlobals(condition.symbol)), ("h", readsObjects),
    ] where isUsed && !available.contains(name) {
      throw SilError(
        description: "\(condition.name) reads state that \(function.name) doesn't use there")
    }
    let result = call(
      condition, arguments, state, heap: available.contains("h") ? heap : "<<>>")
    return "(\(result).k = \"ret\" /\\ \(result).r)"
  }

  /// A loop that calls its own function again would start before it ended.
  func requireNoRecursion(_ functions: [SilFunction]) throws {
    let symbols = Set(functions.map(\.symbol))
    let calls = Dictionary(
      uniqueKeysWithValues: functions.map { function in
        (
          function.symbol,
          Set(calledFunctions(function)).intersection(symbols).subtracting(recursive)
        )
      })
    var remaining = functions.map(\.symbol)
    while !remaining.isEmpty {
      let count = remaining.count
      let waiting = Set(remaining)
      remaining.removeAll { calls[$0]?.isDisjoint(with: waiting) == true }
      guard remaining.count < count else {
        throw SilError(description: "recursive calls are not translated for proofs yet")
      }
    }
  }
}

private func isRangeIterator(_ type: String) -> Bool {
  ["IndexingIterator<Range<Int>>", "IndexingIterator<ClosedRange<Int>>"].contains(type)
}
