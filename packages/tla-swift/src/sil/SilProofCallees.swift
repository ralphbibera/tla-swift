/// A contract that can stand for the code of a call. Its own theorem proves it from the code.
struct SilCalleeContract {
  let target: SilFunction
  let rule: SilFunction
  /// Every result that a call can have, as far as the types say.
  let result: String
  /// The global variables that the call can change, and those that the promises read.
  let changed: [String]
  let needed: [String]
  /// What the calls promise, in terms of the inputs of the theorem and of `done`.
  var promises: [(inputs: [String], text: String)] = []
}

/// The same for the unfolder, with the operators that say it.
struct UnfoldedContract {
  let function: String
  let result: Definition
  let promises: [(inputs: [String], promise: Definition)]
  let changed: Set<String>
  let needed: [String]
}

extension SilProofMaker {
  /// The contracts that can stand for a call, by function.
  func findCalleeContracts(
    _ contracts: [(rule: SilFunction, contract: SilContract)]
  ) throws -> [String: SilCalleeContract] {
    var found: [String: SilCalleeContract] = [:]
    for item in contracts {
      let target = try findContractTarget(
        item.contract, of: item.rule, in: callableFunctions(module), rules)
      guard found[target.symbol] == nil, let result = try describeResult(target) else { continue }
      let previous = try previousValues(of: item.rule, for: target)
      let isApart = try usedGlobals(of: [target, item.rule], previous).isEmpty
      let read = try isApart ? [] : usedGlobals(of: [target, item.rule] + globalRules, previous)
      found[target.symbol] = SilCalleeContract(
        target: target, rule: item.rule, result: result,
        changed: try usedGlobals(of: [target], []).filter { !$0.isConstant }.map {
          translator.globalField($0.symbol)
        }, needed: read.map { translator.globalField($0.symbol) })
    }
    return found
  }

  private func previousValues(of rule: SilFunction, for target: SilFunction) throws -> [String] {
    guard !target.name.contains(".") else { return [] }
    return try previousState(
      declaredParameters(rule, in: module).last, globalFields, in: module)?.values ?? []
  }

  /// Every way in which a call can end, or nil when the types don't say it.
  private func describeResult(_ target: SilFunction) throws -> String? {
    let bodies = try completedBodies(of: target)
    let objects = ["ref_element_addr", "alloc_ref"]
    guard !target.type.contains("@out "),
      !bodies.flatMap(completedInstructions).contains(where: { objects.contains($0.name) }),
      !silParameters(target).contains(where: { module.nominals.canHoldObjects($0.type) })
    else { return nil }
    var kept: [String] = []
    for (parameter, type) in zip(target.blocks.first?.parameters ?? [], silParameters(target))
    where type.isInout {
      guard let domain = try findDomain(type.type) else { return nil }
      kept.append("c\(parameter.id): \(domain)")
    }
    let globals = try usedGlobals(of: [target], []).filter { !$0.isConstant }
    var fields: [String] = []
    for global in globals {
      guard let domain = try findDomain(global.type) else { return nil }
      fields.append("\(translator.globalField(global.symbol)): \(domain)")
    }
    if !fields.isEmpty { kept.append("g: [\(fields.joined(separator: ", "))]") }
    func end(_ kind: String, _ value: String) -> String {
      "[\((["k: {\"\(kind)\"}", "r: \(value)"] + kept).joined(separator: ", "))]"
    }
    let returned = returnedType(target)
    guard let value = returned == "()" ? "{0}" : try findDomain(returned) else { return nil }
    var ends = [end("ret", value)]
    if let error = errorType(target) {
      var types = [error]
      if error == "any Error" {
        types = Set(
          bodies.flatMap(completedInstructions).filter { $0.name == "alloc_existential_box" }
            .compactMap { silSplit($0.text).last.map { String($0.dropFirst()) } }
        ).sorted()
      }
      for type in types {
        guard let domain = try findDomain(type) else { return nil }
        ends.append(
          end("throw", error == "any Error" ? "[t: {\"\(type)\"}, v: \(domain)]" : domain))
      }
    }
    return ends.count == 1 ? ends[0] : "Either(\(ends.joined(separator: ", ")))"
  }

  private func findDomain(_ type: String) throws -> String? {
    do { return try proofDomain(type, in: module) } catch is SilError { return nil }
  }

  /// The operator that runs the code of a function, even where a contract stands for its calls.
  /// A theorem uses it, so that no contract is proved from itself.
  func enter(
    _ function: SilFunction, _ arguments: [String], _ state: String, heap: String = "<<>>"
  ) -> String {
    let text = call(function, arguments, state, heap: heap)
    guard callees[function.symbol] != nil else { return text }
    let name = translator.operatorName(function.symbol)
    return "\(name)_code" + text.dropFirst(name.count)
  }

  func promise(_ function: SilFunction, _ arguments: [String], _ state: String, _ text: String) {
    let inputs =
      arguments + (translator.usesGlobals(function.symbol) ? [state] : [])
      + (translator.usesHeap(function.symbol) ? ["heap"] : [])
    callees[function.symbol]?.promises.append((inputs, text))
  }

  /// The operators for the calls that a contract can stand for.
  func defineCallees() throws -> [String] {
    var made: [String] = []
    for (index, callee) in sortedCallees().enumerated() {
      let name = translator.operatorName(callee.target.symbol)
      guard
        let code = translator.definitions.first(where: {
          $0.hasPrefix(name + "(") || $0.hasPrefix(name + " ==")
        })
      else { throw SilError(description: "\(callee.target.name) has no translation") }
      made.append("\(name)_code" + code.dropFirst(name.count))
      made.append("Result\(index) == \(callee.result)")
      for (number, promise) in callee.promises.enumerated() {
        let names = promise.inputs.filter(isInputName) + ["done"]
        made.append(
          "Promise\(index)_\(number)(\(names.joined(separator: ", "))) == \(promise.text)")
      }
    }
    return made
  }

  func readCallees(_ definitions: [Definition]) throws -> [String: UnfoldedContract] {
    let known = Dictionary(definitions.map { ($0.name, $0) }) { first, _ in first }
    var made: [String: UnfoldedContract] = [:]
    for (index, callee) in sortedCallees().enumerated() {
      guard let result = known["Result\(index)"] else { continue }
      made[translator.operatorName(callee.target.symbol)] = UnfoldedContract(
        function: callee.target.name, result: result,
        promises: callee.promises.enumerated().compactMap { number, promise in
          known["Promise\(index)_\(number)"].map { (promise.inputs, $0) }
        }, changed: Set(callee.changed), needed: callee.needed)
    }
    return made
  }

  private func sortedCallees() -> [SilCalleeContract] {
    callees.values.sorted { $0.target.symbol < $1.target.symbol }
  }

  /// The functions that call themselves, directly or through others.
  func findRecursive(_ functions: [SilFunction]) -> Set<String> {
    let calls = Dictionary(
      functions.map { ($0.symbol, calledFunctions($0)) }, uniquingKeysWith: { first, _ in first })
    return Set(
      calls.keys.filter { start in
        var seen: Set<String> = []
        var pending = calls[start] ?? []
        while let next = pending.popLast() {
          if next == start { return true }
          if seen.insert(next).inserted { pending += calls[next] ?? [] }
        }
        return false
      })
  }

  /// Refuses a function that can't return without calling itself, about which any contract is true.
  func requireBase(_ function: SilFunction, _ bodies: [SilFunction]) throws {
    let recursive = findRecursive(bodies)
    let blocks = function.blocks
    var pending = blocks.first.map { [$0] } ?? []
    var seen: Set<String> = []
    while let block = pending.popLast() {
      let called = Set(
        block.instructions.filter { $0.name == "function_ref" }.map {
          String($0.text.prefix { $0 != " " })
        })
      guard seen.insert(block.label).inserted, called.isDisjoint(with: recursive) else { continue }
      if ["return", "throw", "throw_addr"].contains(block.instructions.last?.name ?? "") { return }
      let next = function.targets(block, in: blocks)
      pending += blocks.filter { next.contains($0.label) }
    }
    throw SilError(description: "\(function.name) never ends, because each call calls itself")
  }
}

/// Whether the text is the name of a value and not a value that is written out.
private func isInputName(_ text: String) -> Bool {
  text.first?.isLetter == true && text.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" }
}

extension SilProofUnfolder {
  /// Any result that the types allow and for which the contract holds. A call that crashes has no
  /// contract, so that end stays too.
  func runContract(
    _ contract: UnfoldedContract, _ definition: Definition, _ given: Values, _ path: UnfoldedPath
  ) throws -> [Outcome] {
    usedContracts.insert(contract.function)
    var before: [(name: String, value: UnfoldedValue)] = []
    if case .record(let fields)? = given["g"] { before = fields }
    if let missing = contract.needed.first(where: { name in !before.contains { $0.name == name } })
    {
      throw SilError(
        description: "the contract of \(contract.function) reads \(missing), which isn't known here"
      )
    }
    var found: [Outcome] = [(.record([("k", .atom("\"trap\"", isInteger: false))]), path)]
    for (made, path) in try makeAny("called", of: contract.result.body, path) {
      guard case .record(var fields) = made else { throw refuseArray() }
      if !before.isEmpty {
        var after = before
        if let index = fields.firstIndex(where: { $0.name == "g" }),
          case .record(let changes) = fields[index].value
        {
          fields.remove(at: index)
          for change in changes {
            guard let place = after.firstIndex(where: { $0.name == change.name }) else {
              throw refuseArray()
            }
            after[place].value = change.value
          }
        }
        fields.append(("g", .record(after)))
      }
      for parameter in definition.params.map(\.name)
      where !parameter.hasPrefix("v") && !fields.contains(where: { $0.name == parameter }) {
        if let value = given[parameter] { fields.append((parameter, value)) }
      }
      let done = UnfoldedValue.record(fields)
      var paths = [path]
      for (inputs, promise) in contract.promises {
        guard inputs.count == definition.params.count else { throw refuseArray() }
        var values: Values = ["done": done]
        for (input, parameter) in zip(inputs, definition.params) {
          values[input] = given[parameter.name]
        }
        paths = try paths.flatMap { path in
          try evaluate(promise.body, values, path).flatMap(split).filter(\.0).map(\.1)
        }
      }
      found += paths.map { (done, $0) }
    }
    return found
  }
}
