extension SilModule {
  /// Gives each async rule a body without awaits. A rule looks at one state, in which nothing else
  /// can run, so what it awaits answers at once there.
  mutating func settleRules(_ rules: [SilFunction]) throws {
    let awaiting = rules.filter(\.isAsync)
    guard !awaiting.isEmpty else { return }
    let known = Set(rules.map(\.symbol))
    let own = order.compactMap { functions[$0] }.filter {
      !$0.isLibrary && !$0.isThunk && !known.contains($0.symbol)
    }
    for rule in awaiting {
      if let caller = own.first(where: { references($0).contains(rule.symbol) }) {
        throw SilError(
          description:
            "\(rule.name) is an async rule that \(caller.name) calls. Put the rule in a function of its own"
        )
      }
    }
    var settled: [String: SilFunction] = [:]
    for rule in awaiting {
      let symbol = rule.symbol
      settled[symbol] = try settle(rule, as: symbol, for: rule, &settled)
    }
    functions.merge(settled) { _, new in new }
    for rule in awaiting {
      for symbol in references(rule) + [rule.symbol] {
        guard let function = functions[symbol], changesState(function) else { continue }
        throw SilError(
          description: symbol == rule.symbol
            ? "\(rule.name) changes state, which a rule can't do"
            : "\(rule.name) awaits \(function.name), which changes state")
      }
    }
  }

  private mutating func settle(
    _ function: SilFunction, as symbol: String, for rule: SilFunction,
    _ settled: inout [String: SilFunction]
  ) throws -> SilFunction {
    func refuse(_ reason: String) -> SilError {
      let start =
        function.symbol == rule.symbol
        ? "\(rule.name)" : "\(rule.name) awaits \(function.name), which"
      return SilError(description: "\(start) \(reason). A rule looks at one moment and can't wait")
    }
    guard !function.startsChildren else { throw refuse("starts a task") }
    var called: Set<Int> = []
    var blocks: [SilBlock] = []
    for block in function.blocks {
      var part = SilBlock(label: block.label, parameters: block.parameters)
      for instruction in block.instructions where instruction.name != "hop_to_executor" {
        var text = instruction.text
        if instruction.name == "function_ref", isAsyncReference(instruction) {
          let target = String(text.prefix { $0 != " " })
          guard let callee = functions[target], !callee.isLibrary || isSilCopy(target),
            !isSilConcurrency(libraryName(target))
          else {
            let name = externalNames[target] ?? functions[target]?.name ?? target
            throw refuse("waits at \(name.replacingOccurrences(of: "specialized ", with: ""))")
          }
          let copy = "@settled" + target
          if settled[copy] == nil {
            settled[copy] = callee
            settled[copy] = try settle(callee, as: copy, for: rule, &settled)
            copies[copy] = copies[target]
          }
          called.formUnion(instruction.results)
          text = copy + text.dropFirst(target.count)
        } else if function.isAsyncCall(instruction),
          instruction.operands.first.map(called.contains) != true
        {
          throw refuse("awaits a closure or a function of a protocol, which can wait")
        }
        part.instructions.append(
          SilInstruction(
            results: instruction.results, name: instruction.name,
            text: text.replacingOccurrences(of: "@async ", with: ""),
            isTupleResult: instruction.isTupleResult))
      }
      blocks.append(part)
    }
    let copy = SilFunction(
      symbol: symbol, name: function.name, isPrivate: function.isPrivate,
      isHidden: function.isHidden, isLibrary: function.isLibrary, isGlobalAccessor: false,
      type: function.type.replacingOccurrences(of: "@async ", with: ""))
    copy.isolationNote = function.isolationNote
    copy.isThunk = function.isThunk
    copy.blocks = blocks
    return copy
  }

  private func isAsyncReference(_ instruction: SilInstruction) -> Bool {
    instruction.text.components(separatedBy: " : $").last.map(isAsyncType) == true
  }

  /// Whether a call sets a property of an object that it didn't make, or a global variable.
  private func changesState(_ root: SilFunction) -> Bool {
    findReachable([root.symbol], in: self).contains { function in
      let fresh = function.name.components(separatedBy: ".init(").first ?? ""
      var shared: Set<Int> = []
      for instruction in function.blocks.flatMap(\.instructions) {
        switch instruction.name {
        case "ref_element_addr" where !instruction.text.contains("#\(fresh)."),
          "global_addr", "pointer_to_address":
          shared.formUnion(instruction.results)
        case "begin_access" where instruction.text.contains("[modify]"):
          if !shared.isDisjoint(with: instruction.operands) { return true }
        default: break
        }
      }
      return false
    }
  }
}
