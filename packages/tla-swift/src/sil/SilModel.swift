import Foundation

struct SilModel {
  let module: String
  let config: String
  let notes: [String]
}

/// The compiler leaves out an init that it makes itself and that nothing calls.
struct SilMissingInit: Error {
  let type: String
}

private struct SilAction {
  let function: SilFunction
  let parameters: [String]
}

/// The names of the functions whose doc comment has the tag.
func functionsTagged(_ tag: String, in source: String) -> [String] {
  var names: [String] = []
  var isTagged = false
  for raw in source.split(separator: "\n", omittingEmptySubsequences: true) {
    let line = raw.trimmingCharacters(in: .whitespaces)
    if line.hasPrefix("///") {
      if line.split(separator: " ").contains("@\(tag)") { isTagged = true }
      continue
    }
    if isTagged, let range = line.range(of: "func ") {
      names.append(String(line[range.upperBound...].prefix { $0.isLetter || $0.isNumber || $0 == "_" }))
    }
    isTagged = false
  }
  return names
}

func makeSilModel(_ parsed: SilModule, rules ruleNames: [String], calls: Int) throws -> SilModel {
  var module = parsed
  let own = module.order.compactMap { module.functions[$0] }.filter { function in
    !function.isPrivate && !function.isLibrary && !function.isGlobalAccessor
      && ["closure", "getter", "setter", "modify", "read", "globalinit", "witness", "default argument",
        "__derived", "deinit", "variable initialization", "ivar"].allSatisfy { !function.name.contains($0) }
  }
  func shortName(_ function: SilFunction) -> String { SilTranslator.identifier(function.name) }
  let rules = try ruleNames.map { name -> SilFunction in
    guard let rule = own.first(where: { shortName($0) == name && !$0.name.contains(".") }) else {
      throw SilError(description: "the rule \(name) must be a top-level function that is not private")
    }
    return rule
  }
  guard let firstRule = rules.first else {
    throw SilError(description: "no rule to check: put /// @always above a function that returns Bool")
  }

  func plain(_ type: String) -> (type: String, isInout: Bool) {
    var text = type
    var isInout = false
    while text.hasPrefix("@"), let space = text.firstIndex(of: " ") {
      if text.hasPrefix("@inout") { isInout = true }
      text = String(text[text.index(after: space)...])
    }
    return (text, isInout)
  }
  let stateType = SilTranslator.parameterTypes(firstRule.type).first.map { plain($0).type }
  for rule in rules
  where SilTranslator.parameterTypes(rule.type).first.map({ plain($0).type }) != stateType {
    throw SilError(description: "every rule must take the same state, but \(rule.name) differs")
  }

  var initializers: [(field: String, symbol: String, isStatic: Bool)] = []
  if stateType == nil {
    for global in module.globals where !global.name.contains("token") {
      let field = SilTranslator.identifier(global.name)
      if !global.initializer.isEmpty {
        let symbol = "@init \(global.symbol)"
        var block = SilBlock(label: "bb0", parameters: [])
        block.instructions = global.initializer
        block.instructions.append(
          SilInstruction(results: [], name: "return", text: "%999999", isTupleResult: false))
        let start = SilFunction(
          symbol: symbol, name: "initial \(field)", isPrivate: true, isLibrary: false,
          isGlobalAccessor: false, type: "() -> \(global.type)")
        start.blocks = [block]
        module.functions[symbol] = start
        initializers.append((field, symbol, true))
      } else if let once = module.functions.values.first(where: { function in
        function.lines.contains { $0.hasPrefix("  alloc_global \(global.symbol) ") }
      }) {
        initializers.append((field, once.symbol, false))
      } else {
        throw SilError(description: "no initial value found for \(global.name)")
      }
    }
  }

  let translator = SilTranslator(module)
  var actions: [SilAction] = []
  for function in own where !ruleNames.contains(shortName(function)) {
    let types = SilTranslator.parameterTypes(function.type).map(plain)
    if let stateType {
      guard function.name.hasPrefix(stateType + "."), let last = types.last, last.isInout,
        last.type == stateType
      else { continue }
      actions.append(SilAction(function: function, parameters: types.dropLast().map(\.type)))
    } else {
      guard function.type.contains("@convention(thin)"), !function.name.contains(".") else { continue }
      if types.contains(where: \.isInout) {
        throw SilError(description: "\(function.name) takes an inout parameter; make it private or a rule can't call it")
      }
      actions.append(SilAction(function: function, parameters: types.map(\.type)))
    }
  }
  guard !actions.isEmpty else { throw SilError(description: "found no function that changes the state") }

  func returnedType(_ function: SilFunction) -> String {
    let text = function.type.components(separatedBy: " -> ").last ?? ""
    return plain(text.hasPrefix("(") ? String(text.dropFirst()) : text).type
  }
  var pools: [String: String] = [:]
  var samples: [String: String] = [:]
  var sampleDefinitions: [String] = []
  var depth = 0
  func domain(_ type: String, _ function: SilFunction) throws -> String {
    switch type {
    case "Int", "Int8", "Int16", "Int32", "Int64": return "-3..3"
    case "UInt", "UInt8", "UInt16", "UInt32", "UInt64": return "0..3"
    case "Bool": return "BOOLEAN"
    case "String": return "SilStrings"
    case "UUID": return "{\"uuid 1\", \"uuid 2\"}"
    default: break
    }
    if type.hasPrefix("Optional<") {
      let inner = try domain(String(type.dropFirst(9).dropLast()), function)
      return "({[t |-> \"none\"]} \\cup {[t |-> \"some\", v |-> silItem] : silItem \\in \(inner)})"
    }
    if let nominal = module.nominals[type] {
      if nominal.kind == .enumeration, nominal.cases.allSatisfy({ $0.payload == nil }) {
        return "{" + nominal.cases.map { "[t |-> \"\($0.name)\"]" }.joined(separator: ", ") + "}"
      }
      if actions.contains(where: { returnedType($0.function) == type }) {
        let pool = pools[type] ?? "made\(pools.count + 1)"
        pools[type] = pool
        return pool
      }
      if let known = samples[type] { return known }
      if nominal.kind == .structure, depth < 4 {
        depth += 1
        defer { depth -= 1 }
        for start in own where start.name.hasPrefix(type + ".init(") && returnedType(start) == type {
          let types = SilTranslator.parameterTypes(start.type).map { plain($0).type }.dropLast()
          guard types.count <= 6, let sets = try? types.map({ try domain($0, function) }) else { continue }
          let names = sets.indices.map { "q\($0 + 1)" }
          let sample = "SilSample\(samples.count + 1)"
          samples[type] = sample
          let made = "\(translator.operatorName(start.symbol))(\((names + ["0"]).joined(separator: ", "))).r"
          let few = zip(names, sets).map { "\($0) \\in SilFew(\($1))" }.joined(separator: ", ")
          sampleDefinitions.append(
            "\(sample) == SilFew(" + (few.isEmpty ? "{\(made)}" : "{\(made) : \(few)}") + ")")
          return sample
        }
      }
    }
    throw SilError(
      description:
        "\(function.name) takes a \(type), and tla-swift doesn't know which values to try")
  }

  let stateVariable = stateType == nil ? "G" : "state"
  var domains: [[String]] = []
  for action in actions {
    domains.append(try action.parameters.map { try domain($0, action.function) })
  }
  var usesHeap = false
  for function in actions.map(\.function) + rules {
    _ = translator.operatorName(function.symbol)
    usesHeap = usesHeap || translator.usesHeap(function.symbol)
  }
  var starts: [SilFunction] = []
  if let stateType {
    starts = own.filter {
      $0.name.hasPrefix(stateType + ".init(") && returnedType($0) == stateType
    }
    guard !starts.isEmpty else { throw SilMissingInit(type: stateType) }
  }
  for start in starts { usesHeap = usesHeap || translator.usesHeap(start.symbol) }
  for start in initializers { usesHeap = usesHeap || translator.usesHeap(start.symbol) }

  let poolNames = pools.values.sorted()
  let variables = [stateVariable] + (usesHeap ? ["H"] : []) + poolNames
  func call(_ function: SilFunction, _ arguments: [String], _ state: String?) -> String {
    var values = arguments
    if let state { values.append(state) }
    if translator.usesGlobals(function.symbol) { values.append("G") }
    if translator.usesHeap(function.symbol) { values.append("H") }
    let name = translator.operatorName(function.symbol)
    return values.isEmpty ? name : "\(name)(\(values.joined(separator: ", ")))"
  }

  var body: [String] = []
  var initial: [String] = []
  if stateType != nil {
    for start in starts {
      let types = SilTranslator.parameterTypes(start.type).map { plain($0).type }.dropLast()
      let names = types.indices.map { "p\($0 + 1)" }
      let binders = try zip(names, types).map { "\($0) \\in \(try domain($1, start))" }
      let prefix = binders.isEmpty ? "" : "\\E \(binders.joined(separator: ", ")) : "
      let made = call(start, names + ["0"], nil)
      let applied = translator.usesHeap(start.symbol)
        ? made.replacingOccurrences(of: ", H)", with: ", <<>>)") : made
      let heap = usesHeap ? " /\\ H = \(translator.usesHeap(start.symbol) ? "made.h" : "<<>>")" : ""
      initial.append("(\(prefix)LET made == \(applied) IN made.k = \"ret\" /\\ state = made.r\(heap))")
    }
    body.append(
      "Init == (\(initial.joined(separator: " \\/ ")))"
        + poolNames.map { " /\\ \($0) = {}" }.joined())
  } else {
    var globals = "[" + initializers.map { "\($0.field) |-> 0" }.joined(separator: ", ") + "]"
    var heap = "<<>>"
    var text = ""
    for (index, start) in initializers.enumerated() {
      let name = translator.operatorName(start.symbol)
      var arguments: [String] = start.isStatic ? [] : ["0"]
      if translator.usesGlobals(start.symbol) { arguments.append(globals) }
      if translator.usesHeap(start.symbol) { arguments.append(heap) }
      text += "LET s\(index) == \(arguments.isEmpty ? name : "\(name)(\(arguments.joined(separator: ", ")))") IN\n  "
      if start.isStatic {
        text += "LET g\(index) == [\(globals) EXCEPT !.\(start.field) = s\(index).r] IN\n  "
        globals = "g\(index)"
      } else {
        globals = "s\(index).g"
        if translator.usesHeap(start.symbol) { heap = "s\(index).h" }
      }
    }
    body.append("Init ==\n  \(text)G = \(globals)" + (usesHeap ? " /\\ H = \(heap)" : ""))
  }

  var steps: [String] = []
  for (action, parameterDomains) in zip(actions, domains) {
    let names = parameterDomains.indices.map { "p\($0 + 1)" }
    let function = action.function
    let entry = function.blocks[0].parameters
    let name = "\(shortName(function))"
    let head = names.isEmpty ? name : "\(name)(\(names.joined(separator: ", ")))"
    var updates = ["done.k \\in {\"ret\", \"throw\"}"]
    if stateType != nil, let last = entry.last {
      updates.append("state' = done.c\(last.id)")
    } else {
      updates.append(translator.usesGlobals(function.symbol) ? "G' = done.g" : "G' = G")
    }
    if usesHeap { updates.append(translator.usesHeap(function.symbol) ? "H' = done.h" : "H' = H") }
    for (type, pool) in pools.sorted(by: { $0.value < $1.value }) {
      updates.append(
        returnedType(function) == type
          ? "\(pool)' = IF done.k = \"ret\" THEN \(pool) \\cup {done.r} ELSE \(pool)" : "\(pool)' = \(pool)")
    }
    body.append(
      "\(head) ==\n  LET done == \(call(function, names, stateType == nil ? nil : "state")) IN\n  /\\ "
        + updates.joined(separator: "\n  /\\ "))
    let binders = zip(names, parameterDomains).map { "\($0) \\in \($1)" }
    steps.append((binders.isEmpty ? "" : "\\E \(binders.joined(separator: ", ")) : ") + head)
  }
  body.append("Next ==\n  \\/ " + steps.joined(separator: "\n  \\/ "))
  for rule in rules {
    body.append(
      "\(shortName(rule)) == \(call(rule, stateType == nil ? [] : ["state"], nil)).r")
  }
  body.append("SilWithinCalls == TLCGet(\"level\") <= \(calls)")

  try translator.translateReachable()
  let skipped = actions.map(\.function).filter { translator.guarded.contains($0.symbol) }.map(\.name)
  let strings = translator.literals.union(["\"\"", "\"a\""]).filter { $0.count <= 40 }.sorted()
  let text =
    "---- MODULE Program ----\nEXTENDS Integers, Sequences, FiniteSets, TLC\n\nVARIABLES \(variables.joined(separator: ", "))\n\n"
    + "SilStrings == {\(strings.joined(separator: ", "))}\n" + silRuntimeModule + "\n\n"
    + translator.declarations.joined(separator: "\n") + "\n\n"
    + translator.definitions.joined(separator: "\n\n") + "\n\n"
    + sampleDefinitions.joined(separator: "\n\n") + "\n\n" + body.joined(separator: "\n\n")
    + "\n\n====\n"
  let config =
    "INIT Init\nNEXT Next\nCONSTRAINT SilWithinCalls\nCHECK_DEADLOCK FALSE\n"
    + rules.map { "INVARIANT \(shortName($0))\n" }.joined()
  return SilModel(
    module: text, config: config,
    notes: [
      "state: \(stateType ?? initializers.map(\.field).joined(separator: ", "))",
      "actions: \(actions.map { $0.function.name }.joined(separator: ", "))",
      "rules: \(ruleNames.joined(separator: ", "))",
    ] + (skipped.isEmpty ? [] : ["not called when a precondition forbids it: \(skipped.joined(separator: ", "))"]) + [
      "search: every order of up to \(calls) calls",
    ])
}
