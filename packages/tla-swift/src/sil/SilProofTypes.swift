/// The theorems about rules that take a struct.
extension SilProofMaker {
  func proveType(_ nominal: SilNominal, _ rules: [SilFunction], number: Int) throws {
    let type = nominal.name
    guard nominal.generics.isEmpty, !type.contains("<") else {
      throw SilError(description: "the generic type \(type) is not translated for proofs yet")
    }
    let domain = try proofRecord(nominal, in: module)
    let holds = "Holds\(number)"
    try defineRules(rules, nominal, holds: holds)
    let open = coverage.openFields(of: nominal)
    let functions = try findFunctions(nominal, open: open)
      .filter { function in !rules.contains { $0 === function } }
    try checkInits(nominal, functions)
    var made: [String] = []
    for function in functions {
      let goal = try makeValueGoal(function, nominal, holds)
      if let goal { made.append(goal) }
    }
    for field in open {
      let set = try fieldDomain(field, of: nominal)
      let after = "[before EXCEPT !.\(field) = new]"
      made.append(
        "\\A before \\in \(domain), new \\in \(set) : \(holds)(before) => \(holds)(\(after))"
      )
    }
    guard !made.isEmpty else {
      throw SilError(description: "found no call that makes or changes a \(type)")
    }
    goals += made
    if !open.isEmpty {
      notes.append(
        "Note: other code can set \(open.joined(separator: ", ")) of \(type) directly, so the rules must hold after any value"
      )
    }
    if !nominal.constantFields.isEmpty {
      notes.append(
        "NOT COVERED by this result: an init that another file adds to \(type), which can set \(nominal.constantFields.sorted().joined(separator: ", "))"
      )
    }
  }

  private func fieldDomain(_ field: String, of nominal: SilNominal) throws -> String {
    guard let found = nominal.fields.first(where: { $0.name == field }) else {
      throw SilError(description: "unknown field \(field)")
    }
    return try proofDomain(found.type, in: module)
  }

  private func defineRules(
    _ rules: [SilFunction], _ nominal: SilNominal, holds: String
  ) throws {
    var conditions: [String] = []
    for rule in rules {
      let constants = try readConstants(rule)
      if try checkBodies(of: rule).contains(where: {
        coverage.writesType(nominal, except: [], $0)
      }) {
        throw SilError(description: "the rule \(rule.name) makes or changes a \(nominal.name)")
      }
      let result = call(rule, ["value"], constants)
      conditions.append("(\(result).k = \"ret\" /\\ \(result).r)")
    }
    definitions.append("\(holds)(value) == \(conditions.joined(separator: " /\\ "))")
  }

  /// The inits, the members that change the value, and whatever else can break the rules.
  private func findFunctions(_ nominal: SilNominal, open: [String]) throws
    -> [SilFunction]
  {
    let type = nominal.name
    let needed = Set(
      coverage.functionsToCover { coverage.writesType(nominal, except: open, $0) }.map(\.symbol))
    let plain = open.filter { !coverage.isObserved($0, of: nominal) }.map { "\(type).\($0).setter" }
    return try coverage.functions.filter { function in
      if needed.contains(function.symbol) { return true }
      guard coverage.isCallable(function), !function.isLibrary, function.name.hasPrefix("\(type).")
      else { return false }
      if function.name.hasPrefix("\(type).init(") || function.name.hasPrefix("\(type).init<") {
        return true
      }
      return !function.name.hasSuffix(".modify") && !plain.contains(function.name)
        && SilTranslator.parameterTypes(function.type).map(removeAttributes).contains {
          $0.isInout && $0.type == type
        }
    }
  }

  /// Every init that the declaration shows must have a theorem.
  private func checkInits(_ nominal: SilNominal, _ covered: [SilFunction]) throws {
    let type = nominal.name
    let names = Set(covered.map(\.name))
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
    _ function: SilFunction, _ nominal: SilNominal, _ holds: String
  ) throws -> String? {
    let type = nominal.name
    let parameters = try readParameters(function, state: nominal)
    let constants = try readConstants(function)
    try checkBodies(of: function)
    try checkErrors(function, type)
    var results: [String] = []
    var assumed: [String] = []
    for (index, parameter) in parameters.types.enumerated() where parameter.type == type {
      let argument = parameters.arguments[index]
      assumed.append("\(holds)(\(argument))")
      guard parameter.isInout, let id = function.blocks.first?.parameters[index].id else {
        continue
      }
      results.append("\(holds)(done.c\(id))")
    }
    let returned = returnedType(function)
    if returned == type {
      results.append("(done.k = \"ret\" => \(holds)(done.r))")
    } else if returned == "Optional<\(type)>" {
      results.append("((done.k = \"ret\" /\\ done.r.t = \"some\") => \(holds)(done.r.v))")
    } else if canHold(returned, type) {
      throw SilError(
        description: "\(function.name) returns a \(returned), where proofs don't look for a \(type)"
      )
    }
    guard !results.isEmpty else { return nil }
    let conditions = assumed + ["done.k \\in {\"ret\", \"throw\"}"]
    let result = call(function, parameters.arguments, constants)
    return makeTheorem(parameters.domains, result, conditions, results)
  }

  private func makeTheorem(
    _ domains: [String], _ result: String, _ conditions: [String], _ results: [String]
  ) -> String {
    let bounds = domains.isEmpty ? "" : "\\A \(domains.joined(separator: ", ")) : "
    let assumed = conditions.joined(separator: " /\\ ")
    let concluded = results.joined(separator: " /\\ ")
    return "\(bounds)LET done == \(result) IN (\(assumed)) => (\(concluded))"
  }

  /// A broken value inside a thrown error would reach the caller.
  private func checkErrors(_ function: SilFunction, _ type: String) throws {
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
    if type.hasPrefix("Optional<"), type.hasSuffix(">") { return anyHolds(silArguments(type)) }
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
