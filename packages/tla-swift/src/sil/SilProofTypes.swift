/// The theorems about rules that take a struct or an object of a final class.
extension SilProofMaker {
  func proveType(_ nominal: SilNominal, _ rules: [SilFunction], number: Int) throws {
    let type = nominal.name
    let isObject = nominal.kind == .object
    guard nominal.generics.isEmpty, !type.contains("<") else {
      throw SilError(description: "the generic type \(type) is not translated for proofs yet")
    }
    if isObject { try checkClass(nominal) }
    let domain = try proofRecord(nominal, in: module)
    let holds = "Holds\(number)"
    let step = "Step\(number)"
    holdsNames[type] = holds
    try defineRules(rules, nominal, holds: holds, step: step, isObject: isObject)
    let hasStep = rules.contains { SilTranslator.parameterTypes($0.type).count == 2 }
    guard !hasStep || !isObject else {
      throw SilError(
        description: "a rule that compares two objects of \(type) is not translated for proofs yet")
    }

    let open = coverage.openFields(of: nominal)
    // A step rule covers the calls that the checker compares, wherever they are written.
    let paths =
      hasStep
      ? findOtherPaths(
        callableFunctions(module), in: module, stateType: type, stateName: type, excluding: [],
        isPublicOnly: false) : SilOtherPaths()
    notes += paths.leftOut.map {
      "NOT COVERED by this result: \($0.function.name) \($0.reason)"
    }
    let compared = Set(paths.actions.map(\.function.symbol))
    let returning = Set(paths.actions.filter(\.isReturningState).map(\.function.symbol))
    let needed = Set(
      try findFunctions(nominal, open: open, hasStep: hasStep).map(\.symbol)
    ).union(compared)
    let functions = coverage.functions.filter { function in
      needed.contains(function.symbol) && !rules.contains { $0 === function }
    }
    try checkInits(nominal, functions)
    var made: [String] = []
    var steps = 0
    for function in functions {
      let goal =
        isObject
        ? try makeObjectGoal(function, nominal, domain, holds)
        : try makeValueGoal(
          function, nominal, domain, holds, step: hasStep ? step : nil,
          comparesResult: returning.contains(function.symbol))
      if let goal { made.append(goal.text) }
      if goal?.hasStep == true { steps += 1 }
    }
    for field in open {
      let set = try fieldDomain(field, of: nominal)
      let assumed = try assumeState(nominal, "before", holding: "\(holds)(before)")
      if assumed != "\(holds)(before)" {
        examples.append(
          ("\(type).\(field)", "\\A before \\in \(domain) : \(assumed)"))
      }
      let after = "[before EXCEPT !.\(field) = new]"
      let compared = hasStep ? " /\\ \(step)(before, \(after))" : ""
      made.append(
        "\\A before \\in \(domain), new \\in \(set) : (\(assumed)) => (\(holds)(\(after))\(compared))"
      )
      steps += 1
    }
    guard !made.isEmpty, !hasStep || steps > 0 else {
      throw SilError(description: "found no call that makes or changes a \(type)")
    }
    goals += made
    if !open.isEmpty {
      notes.append(
        "Note: other code can set \(open.joined(separator: ", ")) of \(type) directly, so the rules must hold after any value"
      )
    }
    if !isObject, !nominal.constantFields.isEmpty {
      notes.append(
        "NOT COVERED by this result: an init that another file adds to \(type), which can set \(nominal.constantFields.sorted().joined(separator: ", "))"
      )
    }
    for rule in rules where SilTranslator.parameterTypes(rule.type).count == 2 {
      notes.append(
        "Note: \(rule.name) compares \(type) before and after each call that changes it, and not any two values"
      )
    }
  }

  private func fieldDomain(_ field: String, of nominal: SilNominal) throws -> String {
    guard let found = nominal.fields.first(where: { $0.name == field }) else {
      throw SilError(description: "unknown field \(field)")
    }
    return try proofDomain(found.type, in: module)
  }

  func checkClass(_ nominal: SilNominal) throws {
    let protocols = [
      "Equatable", "Hashable", "Identifiable", "Sendable", "@unchecked", "CustomStringConvertible",
    ]
    guard nominal.isFinalClass, !nominal.isActor, !nominal.fields.isEmpty else {
      throw SilError(
        description: "a proof about \(nominal.name) needs a final class with stored properties")
    }
    if let parent = nominal.superclass, !protocols.contains(parent) {
      throw SilError(
        description: "\(nominal.name) inherits from \(parent), which proofs can't look into yet")
    }
  }

  private func defineRules(
    _ rules: [SilFunction], _ nominal: SilNominal, holds: String, step: String, isObject: Bool
  ) throws {
    var single: [String] = []
    var double: [String] = []
    for rule in rules {
      let constants = try readConstants(rule)
      if try checkBodies(of: rule, allowsObject: isObject).contains(where: {
        coverage.writesType(nominal, except: [], $0)
      }) {
        throw SilError(description: "the rule \(rule.name) makes or changes a \(nominal.name)")
      }
      let isStep = SilTranslator.parameterTypes(rule.type).count == 2
      let arguments = isObject ? ["1"] : isStep ? ["before", "after"] : ["value"]
      let result = call(rule, arguments, constants, heap: "<<value>>")
      let condition = "(\(result).k = \"ret\" /\\ \(result).r)"
      if isStep { double.append(condition) } else { single.append(condition) }
    }
    definitions.append(
      "\(holds)(value) == \(single.isEmpty ? "TRUE" : single.joined(separator: " /\\ "))")
    if !double.isEmpty {
      definitions.append(
        "\(step)(before, after) == after = before \\/ (\(double.joined(separator: " /\\ ")))")
    }
  }

  /// The inits, the members that change the value, and whatever else can break the rules.
  private func findFunctions(_ nominal: SilNominal, open: [String], hasStep: Bool) throws
    -> [SilFunction]
  {
    let type = nominal.name
    let needed = Set(
      coverage.functionsToCover(assuming: assumingFunctions()) {
        coverage.writesType(nominal, except: hasStateAssumption ? [] : open, $0)
      }.map(\.symbol))
    let plain = open.filter { !coverage.isObserved($0, of: nominal) }.map { "\(type).\($0).setter" }
    return try coverage.functions.filter { function in
      if needed.contains(function.symbol) { return true }
      guard coverage.isCallable(function), !function.isLibrary, function.name.hasPrefix("\(type).")
      else { return false }
      if function.name.hasPrefix("\(type).init(") || function.name.hasPrefix("\(type).init<") {
        return true
      }
      if function.name.hasSuffix(".modify") {
        // One that isn't written out sets the property as its setter does.
        let isStored = nominal.fields.contains { "\(type).\($0.name).modify" == function.name }
        guard hasStep, !isStored, coverage.writesType(nominal, except: [], function) else {
          return false
        }
        throw SilError(description: "\(function.name) is not translated for proofs yet")
      }
      return !plain.contains(function.name)
        && SilTranslator.parameterTypes(function.type).map(removeAttributes).contains {
          $0.isInout && $0.type == type
        }
    }
  }

  /// Every init that the declaration shows must have a theorem.
  private func checkInits(_ nominal: SilNominal, _ covered: [SilFunction]) throws {
    let type = nominal.name
    // The declaration doesn't say that a memberwise init is private. Its callers are covered.
    var names = Set((covered + coverage.functions.filter { !coverage.isCallable($0) }).map(\.name))
    if nominal.kind == .object {
      // It makes the object and leaves the rest to one of the inits above.
      names.formUnion(
        coverage.functions.map(\.name).filter { $0.hasPrefix("\(type).__allocating_init(") }.map {
          $0.replacingOccurrences(of: ".__allocating_init(", with: ".init(")
        })
    }
    for declaration in module.declarations
    where declaration.owner == type && !declaration.isPrivate
      && declaration.text.split(separator: " ").contains(where: { word in
        ["init(", "init<", "init?", "init!"].contains(where: word.hasPrefix)
      })
    {
      let name = declaredName(declaration.text)
      guard let name, names.contains("\(type).\(name)") else {
        throw SilError(
          description: "\(type).\(name ?? declaration.text) is not translated for proofs yet")
      }
    }
  }

  private func makeValueGoal(
    _ function: SilFunction, _ nominal: SilNominal, _ domain: String, _ holds: String,
    step: String?,
    comparesResult: Bool
  ) throws -> (text: String, hasStep: Bool)? {
    let type = nominal.name
    let parameters = try readParameters(function, state: nominal)
    let constants = try readConstants(function)
    try checkBodies(of: function, allowsLoops: true)
    try checkErrors(function, type)
    var results: [String] = []
    var assumed: [String] = []
    var hasStep = false
    for (index, parameter) in parameters.types.enumerated() where parameter.type == type {
      let argument = parameters.arguments[index]
      assumed.append("\(holds)(\(argument))")
      guard parameter.isInout, let id = function.blocks.first?.parameters[index].id else {
        continue
      }
      results.append("\(holds)(done.c\(id))")
      if let step {
        results.append("\(step)(\(argument), done.c\(id))")
        hasStep = true
      }
    }
    let returned = returnedType(function)
    if returned == type || returned == "Optional<\(type)>" {
      let isOptional = returned != type
      let value = isOptional ? "done.r.v" : "done.r"
      var checks = ["\(holds)(\(value))"]
      if let step, comparesResult {
        for (index, parameter) in parameters.types.enumerated() where parameter.type == type {
          checks.append("\(step)(\(parameters.arguments[index]), \(value))")
          hasStep = true
        }
      }
      let some = isOptional ? " /\\ done.r.t = \"some\"" : ""
      results.append("((done.k = \"ret\"\(some)) => (\(checks.joined(separator: " /\\ "))))")
    } else if canHold(returned, type) {
      throw SilError(
        description: "\(function.name) returns a \(returned), where proofs don't look for a \(type)"
      )
    }
    guard !results.isEmpty else { return nil }
    var holding: [String] = assumed
    for (argument, parameter) in zip(parameters.arguments, parameters.types)
    where parameter.type == type && parameter.isInout {
      holding = [
        try assumeState(nominal, argument, holding: holding.joined(separator: " /\\ "))
      ]
    }
    let condition = try assume(
      function, parameters, state: "", bounds: parameters.domains,
      holding: holding.joined(separator: " /\\ "))
    let result = enter(function, parameters.arguments, constants)
    let text = makeTheorem(
      parameters.domains, result, condition, "done.k \\in {\"ret\", \"throw\"}", results)
    return (text, hasStep)
  }

  /// The heap holds one object. No other reference to it can be used during the call.
  private func makeObjectGoal(
    _ function: SilFunction, _ nominal: SilNominal, _ domain: String, _ holds: String
  ) throws -> (text: String, hasStep: Bool)? {
    let type = nominal.name
    let isInit = function.name.hasPrefix("\(type).init(")
    let parameters = try readParameters(function, state: nominal)
    let constants = try readConstants(function)
    try checkBodies(of: function, allowsObject: true, allowsLoops: true)
    try checkErrors(function, type)
    let objects = parameters.types.indices.filter { parameters.types[$0].type == type }
    guard objects.count == 1, let index = objects.first, !parameters.types[index].isInout else {
      throw SilError(
        description:
          "\(function.name) must take one object of \(type): proofs can't tell whether two are the same"
      )
    }
    let returned = returnedType(function)
    guard isInit ? returned == type : !canHold(returned, type) else {
      throw SilError(
        description: "\(function.name) returns a \(returned), where proofs don't look for a \(type)"
      )
    }
    guard translator.usesHeap(function.symbol) else { return nil }
    let object = parameters.arguments[index]
    var arguments = parameters.arguments
    arguments[index] = "1"
    let empty = nominal.fields.map { "\($0.name) |-> \(translator.initialValue($0.type))" }
    let heap = isInit ? "<<[\(empty.joined(separator: ", "))]>>" : "<<\(object)>>"
    let result = enter(function, arguments, constants, heap: heap)
    let domains = parameters.domains.filter { !isInit || !$0.hasPrefix("\(object) ") }
    var known = parameters
    known.arguments[index] = "1"
    let holding =
      isInit ? "" : try assumeState(nominal, object, holding: "\(holds)(\(object))")
    let condition = try assume(
      function, known, state: "", heap: heap, bounds: domains, holding: holding)
    let ending = isInit ? "done.k = \"ret\"" : "done.k \\in {\"ret\", \"throw\"}"
    let results = (isInit ? ["done.r = 1"] : []) + ["\(holds)(done.h[1])"]
    return (makeTheorem(domains, result, condition, ending, results), false)
  }

  func makeTheorem(
    _ domains: [String], _ result: String, _ condition: String, _ ending: String,
    _ results: [String]
  ) -> String {
    let bounds = domains.isEmpty ? "" : "\\A \(domains.joined(separator: ", ")) : "
    let concluded = results.joined(separator: " /\\ ")
    let assumed = condition.isEmpty ? "" : "(\(condition)) => "
    return "\(bounds)\(assumed)(LET done == \(result) IN \(ending) => (\(concluded)))"
  }

  /// A broken value inside a thrown error would reach the caller.
  func checkErrors(_ function: SilFunction, _ type: String) throws {
    for body in try completedBodies(of: function) {
      var thrown = completedInstructions(body).filter { $0.name == "alloc_existential_box" }
        .compactMap { silSplit($0.text).last.map { String($0.dropFirst()) } }
      if let typed = silBetween(body.type + ")", "@error ", ")"), typed != "any Error" {
        thrown.append(silSplit(typed)[0])
      }
      if let found = thrown.first(where: { canHold($0, type) }) {
        throw SilError(
          description: "\(body.name) throws \(found), where proofs don't look for a \(type)")
      }
    }
  }

  /// Whether a value of `type` can lead to one of `state`. True when that isn't known.
  private func canHold(_ type: String, _ state: String, within: Set<String> = []) -> Bool {
    if type != state,
      SilTranslator.isScalar(type) || ["String", "()", "Never"].contains(type)
        || within.contains(type)
    {
      return false
    }
    func anyHolds(_ types: [String]) -> Bool {
      types.contains { canHold($0, state, within: within.union([type])) }
    }
    if ["Optional<", "Array<"].contains(where: type.hasPrefix), type.hasSuffix(">") {
      return anyHolds(silArguments(type))
    }
    guard type != state, let nominal = module.nominals[type], nominal.generics.isEmpty,
      nominal.kind != .object
    else { return true }
    return anyHolds(nominal.fields.map(\.type) + nominal.cases.compactMap(\.payload))
  }
}

extension SilProofCoverage {
  func isObserved(_ field: String, of nominal: SilNominal) -> Bool {
    functions.contains { function in
      ["didset", "willset"].contains { "\(nominal.name).\(field).\($0)" == function.name }
    }
  }

  /// The fields that code outside can set to any value.
  func openFields(of nominal: SilNominal) -> [String] {
    nominal.fields.map(\.name).filter { field in
      if nominal.protectedFields.contains(field) { return false }
      guard isObserved(field, of: nominal) else { return true }
      // An error thrown while the property is lent out leaves it as it is, without its observers.
      let modify = functions.first { $0.name == "\(nominal.name).\(field).modify" }
      let hasSetter = functions.contains { $0.name == "\(nominal.name).\(field).setter" }
      let others = nominal.fields.map(\.name).filter { $0 != field }
      return !hasSetter
        || modify.map { writesType(nominal, except: others, $0) } ?? true
    }
  }

  /// A property of an object that the function itself writes. A lazy property that keeps its first
  /// value is the same for every reader.
  func writtenField(
    of nominal: SilNominal, _ function: SilFunction, besides open: [String] = []
  ) -> String? {
    let instructions = function.blocks.flatMap(\.instructions)
    let uses = findUses(instructions)
    for instruction in instructions where instruction.name == "ref_element_addr" {
      guard let mark = instruction.text.range(of: "#", options: .backwards) else { continue }
      let path = instruction.text[mark.upperBound...].prefix { !" ,:".contains($0) }
      guard let dot = path.lastIndex(of: "."), path[..<dot] == nominal.name,
        !isOnlyRead(instruction, uses)
      else { continue }
      let field = path[path.index(after: dot)...]
      if !field.hasPrefix("lazy_storage_"), !open.contains(String(field)) { return String(field) }
    }
    return nil
  }

  /// Whether the function itself makes a value of the type or writes a field that isn't in `open`.
  func writesType(_ nominal: SilNominal, except open: [String], _ function: SilFunction) -> Bool {
    let type = nominal.name
    let instructions = function.blocks.flatMap(\.instructions)
    let uses = findUses(instructions)
    let mentions = function.lines.contains { mentionsType(type, $0) }
    if mentions, function.lines.contains(where: { $0.contains("Unsafe") }) { return true }
    func isClosed(_ path: Substring) -> Bool {
      guard let dot = path.lastIndex(of: "."), path[..<dot] == type else { return false }
      return !open.contains(String(path[path.index(after: dot)...]))
    }
    return instructions.contains { instruction in
      let text = instruction.text
      switch instruction.name {
      case "struct": return text.hasPrefix("$\(type) (")
      case "struct_element_addr", "ref_element_addr":
        guard let mark = text.range(of: "#", options: .backwards) else { return true }
        return isClosed(text[mark.upperBound...].prefix { !" ,:".contains($0) })
          && !isOnlyRead(instruction, uses)
      case "keypath":
        return text.components(separatedBy: "stored_property #").dropFirst().contains {
          isClosed($0.prefix { !" ,:".contains($0) })
        }
      case "unchecked_addr_cast", "unchecked_bitwise_cast", "unchecked_trivial_bit_cast":
        return mentionsType(type, text[...])
      default: return false
      }
    }
  }

  private func mentionsType(_ type: String, _ line: Substring) -> Bool {
    guard line.contains(type) else { return false }
    return line.split { !($0.isLetter || $0.isNumber || $0 == "_" || $0 == ".") }.contains {
      $0 == type[...] || $0.hasPrefix(type + ".")
    }
  }
}
