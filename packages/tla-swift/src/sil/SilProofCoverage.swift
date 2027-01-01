/// Finds the functions that can change the state, for proofs and for searches.
struct SilProofCoverage {
  private let module: SilModule
  let functions: [SilFunction]
  /// The global variable whose address each accessor returns.
  private let accessors: [String: String]
  private let calls: [String: [String]]
  /// Functions that something other than a direct call can run.
  private let detached: Set<String>

  init(_ module: SilModule) {
    self.module = module
    functions =
      module.order.compactMap { module.functions[$0] }
      + module.globals.compactMap { module.functions[staticStart($0)] }
    var accessors: [String: String] = [:]
    var calls: [String: [String]] = [:]
    var detached: Set<String> = Set(module.dispatch.methods.values.joined().map(\.symbol))
    for (_, nominal) in module.nominals.declared where !nominal.isFinalClass {
      detached.formUnion(nominal.methods.values)
    }
    for function in functions {
      let instructions = function.blocks.flatMap(\.instructions)
      if function.isGlobalAccessor {
        accessors[function.symbol] =
          instructions.last { $0.name == "global_addr" }.map(globalSymbol)
      }
      var called: [String] = []
      var names: [Int: String] = [:]
      for instruction in instructions {
        if instruction.name.hasSuffix("function_ref") {
          let symbol = globalSymbol(instruction)
          called.append(symbol)
          if let id = instruction.results.first {
            names[id] = symbol
          } else {
            detached.insert(symbol)
          }
        } else if let method = silLookedUpMethod(instruction) {
          called += module.possibleImplementations(method)
        } else {
          called += module.dispatch.targets(instruction).map(\.symbol)
        }
      }
      calls[function.symbol] = called
      for instruction in instructions where !instruction.name.hasSuffix("function_ref") {
        // Swift runs these only while the function that makes them does.
        let isInner =
          (instruction.name == "partial_apply" && instruction.text.contains("[on_stack]"))
          || (instruction.name == "thin_to_thick_function"
            && instruction.text.contains("$@noescape "))
        if isInner { continue }
        let isCall = ["apply", "try_apply", "begin_apply"].contains(instruction.name)
        for (index, id) in instruction.operands.enumerated() where !isCall || index > 0 {
          if let symbol = names[id] { detached.insert(symbol) }
        }
      }
    }
    self.accessors = accessors
    self.calls = calls
    self.detached = detached
  }

  /// Whether code that the proof doesn't see can run the function.
  func isCallable(_ function: SilFunction) -> Bool {
    let isMade = ["protocol witness ", "key path ", "@objc ", "one-time ", "initial "]
      .contains(where: function.name.hasPrefix)
    let isEnding = function.name.hasSuffix("deinit") && !function.name.contains(" in ")
    return isMade || isEnding || detached.contains(function.symbol)
      || !(function.isPrivate || function.isLibrary)
  }

  /// The functions that can be called and that write, themselves or through functions that can't.
  /// Calls of the `uncovered` functions count as writes of their callers, and so do calls of those
  /// whose theorems assume something that the caller may not keep.
  /// The `covered` functions are checked, also when they are copies that only the compiler calls.
  func functionsToCover(
    uncovered: Set<String> = [], covered: Set<String> = [], assuming: Set<String>,
    _ isWriter: (SilFunction) -> Bool
  ) -> [SilFunction] {
    let inner = Set(
      functions.filter { !isCallable($0) || uncovered.contains($0.name) }.map(\.symbol)
    ).subtracting(covered)
    let writers = spread(isWriter) { inner.contains($0) || assuming.contains($0) }
    return functions.filter { writers.contains($0.symbol) && !inner.contains($0.symbol) }
  }

  /// The functions that can be called and that write, themselves or through any other function. A
  /// search tries only some arguments, so a function that calls another with its own can do more.
  func functionsToCall(_ isWriter: (SilFunction) -> Bool) -> [SilFunction] {
    let writers = spread(isWriter) { _ in true }
    return functions.filter { writers.contains($0.symbol) && isCallable($0) }
  }

  /// The functions that write, or that call one of them which `passesOn` its writes.
  private func spread(
    _ isWriter: (SilFunction) -> Bool, _ passesOn: (String) -> Bool
  ) -> Set<String> {
    var writers = Set(functions.filter(isWriter).map(\.symbol))
    var isChanged = true
    while isChanged {
      isChanged = false
      for function in functions where !writers.contains(function.symbol) {
        let called = calls[function.symbol] ?? []
        if called.contains(where: {
          writers.contains($0) && passesOn($0)
        }) {
          writers.insert(function.symbol)
          isChanged = true
        }
      }
    }
    return writers
  }

  /// The function and whatever it can call, without the code that gives a global its first value.
  func reached(from function: SilFunction) -> [SilFunction] {
    var seen: Set<String> = []
    var pending = [function.symbol]
    while let symbol = pending.popLast() {
      if seen.insert(symbol).inserted, accessors[symbol] == nil { pending += calls[symbol] ?? [] }
    }
    return functions.filter { seen.contains($0.symbol) }
  }

  /// Whether the function does more than read one of the global variables.
  func writesGlobal(_ globals: Set<String>, _ function: SilFunction) -> Bool {
    if function.isGlobalAccessor { return false }
    let instructions = function.blocks.flatMap(\.instructions)
    let own = Set(instructions.filter { $0.name == "alloc_global" }.map(globalSymbol))
    let uses = findUses(instructions)
    var getters: Set<Int> = []
    for instruction in instructions {
      if instruction.name == "global_addr" {
        let symbol = globalSymbol(instruction)
        if globals.contains(symbol), !own.contains(symbol), !isOnlyRead(instruction, uses) {
          return true
        }
      } else if instruction.name.hasSuffix("function_ref"),
        let global = accessors[globalSymbol(instruction)], globals.contains(global)
      {
        getters.formUnion(instruction.results)
      }
    }
    return instructions.contains { instruction in
      instruction.operands.contains(where: getters.contains)
        && (instruction.name != "apply" || !isOnlyRead(instruction, uses))
    }
  }

  func findUses(_ instructions: [SilInstruction]) -> [Int: [SilInstruction]] {
    var uses: [Int: [SilInstruction]] = [:]
    for instruction in instructions {
      for id in Set(instruction.operands) { uses[id, default: []].append(instruction) }
    }
    return uses
  }

  /// Whether nothing is written to the address that the instruction makes.
  func isOnlyRead(_ instruction: SilInstruction, _ uses: [Int: [SilInstruction]]) -> Bool {
    instruction.results.allSatisfy { id in
      (uses[id] ?? []).allSatisfy { use in
        switch use.name {
        case "load", "end_access", "debug_value", "fix_lifetime", "switch_enum_addr",
          "select_enum_addr":
          return true
        case "copy_addr": return use.operands.last != id && !use.text.hasPrefix("[take]")
        case "begin_access": return use.text.hasPrefix("[read]") && isOnlyRead(use, uses)
        case "struct_element_addr", "tuple_element_addr", "pointer_to_address":
          return isOnlyRead(use, uses)
        default: return false
        }
      }
    }
  }
}

private func globalSymbol(_ instruction: SilInstruction) -> String {
  String(instruction.text.prefix { $0 != " " })
}
