import Foundation

/// Writes the TLA+ proof module for a Swift source program.
///
/// The module states that every invariant holds in every reachable state, proved by
/// induction over the program's actions. It mirrors the proof module tla-ts writes for a
/// TypeScript source file, with the same shape and the same helpers.
public enum SwiftProofModule {
  /// Writes the proof module for a `.swift` file, named after the file.
  public static func module(file: URL) throws -> String {
    let source: String
    do {
      source = try String(contentsOf: file, encoding: .utf8)
    } catch {
      throw SwiftSourceError(
        "cannot read \(file.path): \(error.localizedDescription)", line: 1, column: 1)
    }
    let stem = file.deletingPathExtension().lastPathComponent
    let moduleName = stem.hasSuffix(".tla") ? String(stem.dropLast(4)) : stem
    return try module(source: source, moduleName: moduleName)
  }

  private static func functionHasWhile(_ statements: [SwiftSourceStatement]) -> Bool {
    for statement in statements {
      switch statement {
      case .whileLoop, .repeatWhile:
        return true
      case .branch(_, let then, let otherwise, _, _),
        .optionalBranch(_, _, let then, let otherwise, _, _),
        .caseBranch(_, _, let then, let otherwise, _, _):
        if functionHasWhile(then) || functionHasWhile(otherwise) { return true }
      case .switchStatement(_, let cases, _, _):
        if cases.contains(where: { functionHasWhile($0.body) }) { return true }
      case .block(let body), .forLoop(_, _, _, _, let body, _, _),
        .forEachLoop(_, _, let body, _, _), .tupleForEachLoop(_, _, let body, _, _),
        .forEachCollection(_, _, let body, _, _):
        if functionHasWhile(body) { return true }
      case .tryCatch(let tryBody, let catchBody, _, _):
        if functionHasWhile(tryBody) || functionHasWhile(catchBody) { return true }
      case .labeledStatement(_, let statement, _, _):
        if functionHasWhile([statement]) { return true }
      default:
        break
      }
    }
    return false
  }

  /// Writes the proof module for Swift source text.
  public static func module(source: String, moduleName: String) throws -> String {
    let program = try SwiftSourceParser.parse(source)
    if let loop = program.functions.first(where: { functionHasWhile($0.body) }) {
      throw SwiftSourceError(
        "tla-swift can't prove a while loop yet (in '\(loop.name)')", line: loop.line,
        column: loop.column)
    }
    guard !program.variables.isEmpty else {
      throw SwiftSourceError(
        "tla-swift finds no state to prove: declare the state with a top-level var", line: 1,
        column: 1)
    }
    let contract = try SwiftSourceCompiler.compile(
      source: source, moduleName: moduleName, validate: false, proofLoops: true, forProof: true)
    let stateNames = Set(program.variables.map(\.name))
    let helperMap = Dictionary(uniqueKeysWithValues: program.functions.map { ($0.name, $0) })
    if let skipped = contract.skippedFunctions.first {
      let location = program.functions.first(where: { $0.name == skipped.name })
      throw SwiftSourceError(
        "tla-swift can't prove '\(skipped.name)': \(skipped.reason)",
        line: location?.line ?? 1, column: location?.column ?? 1)
    }

    var variables: [ProofVariable] = []
    var optionalSources: [SwiftSourceType] = []
    for variable in program.variables {
      let type: SwiftSourceType
      if let declared = variable.declaredType {
        type = declared
      } else if let initial = variable.initial, let inferred = inferType(initial) {
        type = inferred
      } else {
        throw SwiftSourceError(
          "tla-swift can't prove the type of state variable '\(variable.name)' without a type annotation",
          line: variable.line, column: variable.column)
      }
      guard let domain = domain(of: type, in: program) else {
        throw SwiftSourceError(
          "tla-swift can't prove a state variable of type \(type.name) yet", line: variable.line,
          column: variable.column)
      }
      let initial: String
      if let value = contract.initial[variable.name] {
        initial = "\(variable.name) = \(value.tlaText)"
      } else {
        initial = "\(variable.name) \\in \(domain)"
      }
      let typeOK: String
      if case .dictionary(let keyType, let valueType) = type,
        let keyDomain = Self.domain(of: keyType, in: program),
        let valueDomain = Self.domain(of: valueType, in: program)
      {
        typeOK =
          "(DOMAIN \(variable.name) \\subseteq \(keyDomain) /\\ \(variable.name) \\in [DOMAIN \(variable.name) -> \(valueDomain)])"
      } else {
        typeOK = "\(variable.name) \\in \(domain)"
      }
      variables.append(
        ProofVariable(name: variable.name, domain: domain, initial: initial, typeOK: typeOK))
      optionalSources.append(type)
    }

    var actions: [ProofAction] = []
    var invariantDefinitions: [ProofDefinition] = []
    var invariants: [ProofOperator] = []
    for function in program.functions where !function.isPrivate {
      if function.returnType == .bool {
        guard function.parameters.isEmpty else {
          throw SwiftSourceError(
            "tla-swift can't prove the invariant '\(function.name)' with parameters yet",
            line: function.line, column: function.column)
        }
        guard let expression = contract.invariants[function.name] else {
          throw SwiftSourceError(
            "tla-swift can't prove the temporal property '\(function.name)' yet",
            line: function.line, column: function.column)
        }
        invariantDefinitions.append(
          ProofDefinition(name: function.name, text: "\(function.name) == \(expression.tlaText)"))
        invariants.append(ProofOperator(name: function.name, parameters: []))
        continue
      }
      let compiledAction = contract.actions.first(where: { $0.name == function.name })
      let isMutating = SwiftSourceCompiler.containsStateMutation(
        function.body, stateNames: stateNames, helpers: helperMap,
        locals: Set(function.parameters.map(\.name)))
      if compiledAction == nil, function.returnType == nil || isMutating {
        throw SwiftSourceError(
          "tla-swift can't prove the action '\(function.name)'", line: function.line,
          column: function.column)
      }
      guard let compiled = compiledAction else { continue }
      var parameters: [ProofParameter] = []
      for parameter in function.parameters {
        guard let domain = domain(of: parameter.type, in: program) else {
          throw SwiftSourceError(
            "tla-swift can't prove the parameter '\(parameter.name)' of type \(parameter.type.name) yet",
            line: function.line, column: function.column)
        }
        parameters.append(ProofParameter(name: parameter.name, domain: domain))
        optionalSources.append(parameter.type)
      }
      let signature =
        parameters.isEmpty
        ? function.name
        : "\(function.name)(\(parameters.map(\.name).joined(separator: ", ")))"
      var terms: [String] = []
      if compiled.condition.tlaText != "TRUE" { terms.append(compiled.condition.tlaText) }
      for variable in variables {
        if let update = compiled.updates[variable.name] {
          terms.append("\(variable.name)' = \(update.tlaText)")
        } else {
          terms.append("UNCHANGED \(variable.name)")
        }
      }
      actions.append(
        ProofAction(
          name: function.name, parameters: parameters,
          text: "\(signature) == \(terms.joined(separator: " /\\ "))"))
    }

    var definitions: [ProofDefinition] = []
    for definition in contract.definitions {
      let name =
        definition.split(separator: " ").dropFirst().first?.split(separator: "(").first.map(
          String.init) ?? "SwiftLoop"
      definitions.append(ProofDefinition(name: name, text: definition))
    }
    let usesNull =
      contract.initial.values.contains { $0.tlaText.contains("Null") }
      || contract.actions.contains { action in
        action.condition.tlaText.contains("Null")
          || action.updates.values.contains { $0.tlaText.contains("Null") }
      }
      || contract.invariants.values.contains { $0.tlaText.contains("Null") }
      || contract.definitions.contains { $0.contains("Null") }
    var nullDomains = Set<String>()
    for type in optionalSources {
      collectOptionalDomains(type, in: program, into: &nullDomains)
    }
    if usesNull {
      for type in optionalSources { collectBaseDomains(type, in: program, into: &nullDomains) }
    }
    var assumptions: [String] = []
    var assumptionNames: [String] = []
    if usesNull || !nullDomains.isEmpty {
      assumptions.append("CONSTANT Null")
      for (index, domain) in nullDomains.sorted().enumerated() {
        let name = "NullNotIn\(index)"
        assumptions.append("ASSUME \(name) == Null \\notin \(domain)")
        assumptionNames.append(name)
      }
    }
    return formatProofModule(
      ModuleParts(
        name: moduleName, variables: variables, definitions: definitions, actions: actions,
        invariantDefinitions: invariantDefinitions, invariants: invariants,
        assumptions: assumptions, assumptionNames: assumptionNames,
        isEachInvariantProved: false))
  }

  private static func collectOptionalDomains(
    _ type: SwiftSourceType, in program: SwiftSourceProgram, into domains: inout Set<String>
  ) {
    switch type {
    case .optional(let inner):
      if case .optional = inner {
        collectOptionalDomains(inner, in: program, into: &domains)
      } else if let innerDomain = domain(of: inner, in: program) {
        domains.insert(innerDomain)
      }
      collectOptionalDomains(inner, in: program, into: &domains)
    case .array(let element), .set(let element):
      collectOptionalDomains(element, in: program, into: &domains)
    case .dictionary(let key, let value):
      collectOptionalDomains(key, in: program, into: &domains)
      collectOptionalDomains(value, in: program, into: &domains)
    case .tuple(let elements):
      for element in elements { collectOptionalDomains(element, in: program, into: &domains) }
    case .labeledTuple(let fields):
      for field in fields { collectOptionalDomains(field.type, in: program, into: &domains) }
    case .named(let name):
      if let declaration = genericStructDeclaration(named: name, in: program.structs) {
        for field in declaration.fields {
          collectOptionalDomains(field.type, in: program, into: &domains)
        }
      } else if let declaration = program.classes.first(where: { $0.name == name }) {
        for field in declaration.fields {
          if let declared = field.declaredType {
            collectOptionalDomains(declared, in: program, into: &domains)
          } else if let initial = field.initial, let inferred = inferType(initial) {
            collectOptionalDomains(inferred, in: program, into: &domains)
          }
        }
      }
    default:
      break
    }
  }

  private static func collectBaseDomains(
    _ type: SwiftSourceType, in program: SwiftSourceProgram, into domains: inout Set<String>
  ) {
    switch type {
    case .optional(let inner):
      collectBaseDomains(inner, in: program, into: &domains)
    case .array(let element), .set(let element):
      collectBaseDomains(element, in: program, into: &domains)
    case .dictionary(let key, let value):
      collectBaseDomains(key, in: program, into: &domains)
      collectBaseDomains(value, in: program, into: &domains)
    case .tuple(let elements):
      for element in elements { collectBaseDomains(element, in: program, into: &domains) }
    case .labeledTuple(let fields):
      for field in fields { collectBaseDomains(field.type, in: program, into: &domains) }
    case .named(let name):
      if let declaration = genericStructDeclaration(named: name, in: program.structs) {
        for field in declaration.fields { collectBaseDomains(field.type, in: program, into: &domains) }
      } else if let declaration = program.classes.first(where: { $0.name == name }) {
        for field in declaration.fields {
          if let declared = field.declaredType {
            collectBaseDomains(declared, in: program, into: &domains)
          } else if let initial = field.initial, let inferred = inferType(initial) {
            collectBaseDomains(inferred, in: program, into: &domains)
          }
        }
      }
      if let domain = domain(of: type, in: program) { domains.insert(domain) }
    default:
      if let domain = domain(of: type, in: program) { domains.insert(domain) }
    }
  }

  private static func genericStructDeclaration(
    named name: String, in structs: [SwiftSourceStruct]
  ) -> SwiftSourceStruct? {
    if let declaration = structs.first(where: { $0.name == name }) { return declaration }
    guard let (base, arguments) = parseGenericName(name),
      let declaration = structs.first(where: { $0.name == base }),
      declaration.genericParameters.count == arguments.count
    else { return nil }
    let mapping = Dictionary(uniqueKeysWithValues: zip(declaration.genericParameters, arguments))
    let fields = declaration.fields.map {
      SwiftSourceField(
        name: $0.name, type: substituteGenericType($0.type, mapping), line: $0.line,
        column: $0.column, initial: $0.initial)
    }
    return SwiftSourceStruct(
      name: name, genericParameters: [], genericConstraints: [:],
      conformances: declaration.conformances, fields: fields, line: declaration.line,
      column: declaration.column)
  }

  private static func parseGenericName(_ name: String) -> (String, [SwiftSourceType])? {
    guard let start = name.firstIndex(of: "<"), name.hasSuffix(">") else { return nil }
    let base = String(name[..<start])
    let inner = String(name[name.index(after: start)..<name.index(before: name.endIndex)])
    var parts: [String] = []
    var current = ""
    var depth = 0
    for character in inner {
      if character == "<" || character == "[" || character == "(" { depth += 1 }
      if character == ">" || character == "]" || character == ")" { depth -= 1 }
      if character == "," && depth == 0 {
        parts.append(current)
        current = ""
      } else {
        current.append(character)
      }
    }
    parts.append(current)
    let nonEmpty = parts.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    guard !nonEmpty.isEmpty else { return nil }
    return (base, nonEmpty.map(parseGenericTypeText))
  }

  private static func parseGenericTypeText(_ text: String) -> SwiftSourceType {
    let value = text.trimmingCharacters(in: .whitespaces)
    if value.hasSuffix("?") {
      return .optional(parseGenericTypeText(String(value.dropLast())))
    }
    if value.hasPrefix("[") && value.hasSuffix("]") {
      let inner = String(value.dropFirst().dropLast())
      var depth = 0
      for (index, character) in inner.enumerated() {
        if character == "<" || character == "[" || character == "(" { depth += 1 }
        if character == ">" || character == "]" || character == ")" { depth -= 1 }
        if character == ":" && depth == 0 {
          let split = inner.index(inner.startIndex, offsetBy: index)
          let key = String(inner[..<split])
          let rest = inner[inner.index(after: split)...]
          return .dictionary(parseGenericTypeText(key), parseGenericTypeText(String(rest)))
        }
      }
      return .array(parseGenericTypeText(inner))
    }
    if let (base, arguments) = parseGenericName(value) {
      switch base {
      case "Set": if arguments.count == 1 { return .set(arguments[0]) }
      case "Optional": if arguments.count == 1 { return .optional(arguments[0]) }
      case "Array": if arguments.count == 1 { return .array(arguments[0]) }
      case "Dictionary": if arguments.count == 2 { return .dictionary(arguments[0], arguments[1]) }
      default: return .named(value)
      }
    }
    switch value {
    case "Int": return .int
    case "Bool": return .bool
    case "String": return .string
    default: return .named(value)
    }
  }

  private static func substituteGenericType(
    _ type: SwiftSourceType, _ mapping: [String: SwiftSourceType]
  ) -> SwiftSourceType {
    switch type {
    case .named(let name):
      if let replacement = mapping[name] { return replacement }
      if let (base, arguments) = parseGenericName(name) {
        let encoded = "\(base)<\(arguments.map { substituteGenericType($0, mapping).name }.joined(separator: ","))>"
        return .named(encoded)
      }
      return type
    case .optional(let inner): return .optional(substituteGenericType(inner, mapping))
    case .array(let inner): return .array(substituteGenericType(inner, mapping))
    case .set(let inner): return .set(substituteGenericType(inner, mapping))
    case .dictionary(let key, let value):
      return .dictionary(substituteGenericType(key, mapping), substituteGenericType(value, mapping))
    case .tuple(let elements):
      return .tuple(elements.map { substituteGenericType($0, mapping) })
    case .labeledTuple(let fields):
      return .labeledTuple(
        fields.map {
          SwiftSourceTupleField(name: $0.name, type: substituteGenericType($0.type, mapping))
        })
    case .function(let parameters, let result):
      return .function(
        parameters.map { substituteGenericType($0, mapping) },
        substituteGenericType(result, mapping))
    case .int, .uint, .bool, .string:
      return type
    }
  }

  private static func inferType(_ expression: SwiftSourceExpr) -> SwiftSourceType? {
    switch expression {
    case .integer: return .int
    case .boolean: return .bool
    case .string: return .string
    default: return nil
    }
  }

  private static func domain(of type: SwiftSourceType, in program: SwiftSourceProgram) -> String? {
    switch type {
    case .int: return "Int"
    case .uint: return "UInt"
    case .bool: return "BOOLEAN"
    case .string: return "STRING"
    case .named(let name):
      if ["Int", "Int8", "Int16", "Int32", "Int64"].contains(name) { return "Int" }
      if ["UInt", "UInt8", "UInt16", "UInt32", "UInt64"].contains(name) { return "UInt" }
      if let declaration = program.enums.first(where: { $0.name == name }) {
        if declaration.associated.values.contains(where: { !$0.isEmpty }) {
          var caseTypes: [String] = []
          for caseName in declaration.cases {
            let fields = declaration.associated[caseName] ?? []
            var parts = ["tag: {\"\(caseName)\"}"]
            for (index, field) in fields.enumerated() {
              guard let fieldDomain = domain(of: field.type, in: program) else { return nil }
              parts.append("\(field.label ?? "value\(index)"): \(fieldDomain)")
            }
            caseTypes.append("[\(parts.joined(separator: ", "))]")
          }
          return "(\(caseTypes.joined(separator: " \\cup ")))"
        }
        if declaration.isSymmetric {
          return "{\(declaration.cases.joined(separator: ", "))}"
        }
        return "{\(declaration.cases.map { "\"\($0)\"" }.joined(separator: ", "))}"
      }
      if let declaration = genericStructDeclaration(named: name, in: program.structs) {
        var fields: [String] = []
        for field in declaration.fields {
          guard let fieldDomain = domain(of: field.type, in: program) else { return nil }
          fields.append("\(field.name): \(fieldDomain)")
        }
        return "[\(fields.joined(separator: ", "))]"
      }
      if let declaration = program.classes.first(where: { $0.name == name }) {
        var fields: [String] = []
        for field in declaration.fields {
          let fieldType: SwiftSourceType
          if let declared = field.declaredType {
            fieldType = declared
          } else if let initial = field.initial, let inferred = inferType(initial) {
            fieldType = inferred
          } else {
            return nil
          }
          guard let fieldDomain = domain(of: fieldType, in: program) else { return nil }
          fields.append("\(field.name): \(fieldDomain)")
        }
        return "[\(fields.joined(separator: ", "))]"
      }
      return nil
    case .array(let element):
      guard let elementDomain = domain(of: element, in: program) else { return nil }
      return "Seq(\(elementDomain))"
    case .set(let element):
      guard let elementDomain = domain(of: element, in: program) else { return nil }
      return "SUBSET \(elementDomain)"
    case .dictionary(let key, let value):
      guard let keyDomain = domain(of: key, in: program),
        let valueDomain = domain(of: value, in: program)
      else { return nil }
      return "[\(keyDomain) -> \(valueDomain)]"
    case .tuple(let elements):
      if elements.isEmpty { return "{<<>>}" }
      var domains: [String] = []
      for element in elements {
        guard let elementDomain = domain(of: element, in: program) else { return nil }
        domains.append(elementDomain)
      }
      return domains.joined(separator: " \\X ")
    case .labeledTuple(let fields):
      var entries: [String] = []
      for field in fields {
        guard let fieldDomain = domain(of: field.type, in: program) else { return nil }
        entries.append("\(field.name): \(fieldDomain)")
      }
      return "[\(entries.joined(separator: ", "))]"
    case .optional(let inner):
      guard let innerDomain = domain(of: inner, in: program) else { return nil }
      return "(\(innerDomain) \\cup {Null})"
    default:
      return nil
    }
  }
}

private struct ProofParameter {
  let name: String
  let domain: String
}

private struct ProofDefinition {
  let name: String
  let text: String
}

private struct ProofOperator {
  let name: String
  let parameters: [ProofParameter]
}

private struct ProofAction {
  let name: String
  let parameters: [ProofParameter]
  let text: String
}

private struct ProofVariable {
  let name: String
  let domain: String
  let initial: String
  let typeOK: String
}

private struct ModuleParts {
  let name: String
  let variables: [ProofVariable]
  let definitions: [ProofDefinition]
  let actions: [ProofAction]
  let invariantDefinitions: [ProofDefinition]
  let invariants: [ProofOperator]
  let assumptions: [String]
  let assumptionNames: [String]
  let isEachInvariantProved: Bool
}

private let helperDefinitions: [ProofDefinition] = [
  ProofDefinition(name: "Abs", text: "Abs(a) == IF a >= 0 THEN a ELSE -a"),
  ProofDefinition(name: "Max", text: "Max(a, b) == IF a >= b THEN a ELSE b"),
  ProofDefinition(name: "Min", text: "Min(a, b) == IF a <= b THEN a ELSE b"),
  ProofDefinition(
    name: "Remainder",
    text: "Remainder(a, b) == IF a >= 0 THEN a % Abs(b) ELSE -((-a) % Abs(b))"),
  ProofDefinition(
    name: "TruncDiv", text: "TruncDiv(a, b) == IF a >= 0 THEN a \\div b ELSE -((-a) \\div b)"),
  ProofDefinition(
    name: "FloorDiv", text: "FloorDiv(a, b) == IF b > 0 THEN a \\div b ELSE (-a) \\div (-b)"),
  ProofDefinition(name: "CeilDiv", text: "CeilDiv(a, b) == -((-a) \\div b)"),
]

private func calledNames(_ text: String) -> [String] {
  guard let regex = try? NSRegularExpression(pattern: "\\w+(?=\\(") else { return [] }
  let string = text as NSString
  return regex.matches(in: text, range: NSRange(location: 0, length: string.length)).map {
    string.substring(with: $0.range)
  }
}

private func proofHelpers(_ texts: [String]) -> [ProofDefinition] {
  var called = Set(texts.flatMap(calledNames))
  for helper in helperDefinitions.reversed() where called.contains(helper.name) {
    for name in calledNames(helper.text) { called.insert(name) }
  }
  return helperDefinitions.filter { called.contains($0.name) }
}

private func formatList(_ name: String, _ bullet: String, _ items: [String]) -> String {
  if items.count == 1 { return "\(name) == \(items[0])" }
  let pad = String(repeating: " ", count: name.count + 4)
  return "\(name) == "
    + items.map { "\(bullet) \($0)" }.joined(separator: "\n" + pad)
}

private func formatBounds(_ operatorValue: ProofOperator) -> String {
  operatorValue.parameters.map { "\($0.name) \\in \($0.domain)" }.joined(separator: ", ")
}

private func formatCall(_ operatorValue: ProofOperator) -> String {
  operatorValue.parameters.isEmpty
    ? operatorValue.name
    : "\(operatorValue.name)(\(operatorValue.parameters.map(\.name).joined(separator: ", ")))"
}

private func formatProofModule(_ parts: ModuleParts) -> String {
  let actions = parts.actions
  let helperTexts: [String] =
    parts.definitions.map(\.text) + actions.map(\.text)
    + parts.invariantDefinitions.map(\.text) + parts.variables.map(\.initial)
  let definitions = proofHelpers(helperTexts) + parts.definitions
  let definitionNames = (definitions + parts.invariantDefinitions).map(\.name)
  let variableNames = parts.variables.map(\.name)
  func formatDefs(_ names: String..., afterStep: Bool = false) -> String {
    let definitions = "DEF " + (names + definitionNames).joined(separator: ", ")
    if parts.assumptionNames.isEmpty { return definitions }
    let facts = parts.assumptionNames.joined(separator: ", ")
    return (afterStep ? ", " : "") + facts + " " + definitions
  }
  let invariantTexts = parts.invariants.map { invariant in
    invariant.parameters.isEmpty
      ? invariant.name
      : "\\A \(formatBounds(invariant)) : \(formatCall(invariant))"
  }
  let goals = ["TypeOK"] + invariantTexts
  let goalSteps = goals.indices.map { "<3>\($0 + 1)" }
  func proveGoals(_ step: String, _ facts: String) -> String {
    guard parts.isEachInvariantProved else { return "    BY \(step) \(facts)" }
    var lines: [String] = []
    for (index, goal) in goals.enumerated() {
      let factsForGoal = ([step] + goalSteps.prefix(index)).joined(separator: ", ")
      lines.append("    \(goalSteps[index]). (\(goal))'\n      BY \(factsForGoal) \(facts)")
    }
    lines.append("    <3>. QED BY \(goalSteps.joined(separator: ", ")) DEF Inv")
    return lines.joined(separator: "\n")
  }
  var steps: [String] = []
  for (index, action) in actions.enumerated() {
    let assumed: String
    if action.parameters.isEmpty {
      assumed = action.name
    } else {
      let bounds = action.parameters.map { "\($0.name) \\in \($0.domain)" }.joined(
        separator: ", NEW ")
      assumed = "NEW \(bounds), \(formatCall(ProofOperator(name: action.name, parameters: action.parameters)))"
    }
    let step = "<2>\(index + 1)"
    steps.append(
      "  \(step). ASSUME \(assumed) PROVE Inv'\n"
        + proveGoals(
          step, formatDefs("Inv", "TypeOK", action.name, "vars", afterStep: true)))
  }
  let unchangedStep = "<2>\(actions.count + 1)"
  steps.append(
    "  \(unchangedStep). CASE UNCHANGED vars\n    BY \(unchangedStep) \(formatDefs("Inv", "TypeOK", "vars", afterStep: true))"
  )

  var sections: [String] = []
  sections.append(
    "---- MODULE \(parts.name) ----\nEXTENDS Integers, Sequences, FiniteSets, TLAPS")
  if !parts.assumptions.isEmpty {
    sections.append(parts.assumptions.joined(separator: "\n"))
  }
  sections.append(
    "VARIABLE\(variableNames.count == 1 ? "" : "S") \(variableNames.joined(separator: ", "))")
  sections.append("vars == <<\(variableNames.joined(separator: ", "))>>")
  sections.append(contentsOf: definitions.map(\.text))
  sections.append(
    formatList(
      "TypeOK", "/\\", parts.variables.map(\.typeOK)))
  sections.append(formatList("Init", "/\\", parts.variables.map(\.initial)))
  sections.append(contentsOf: actions.map(\.text))
  sections.append(
    formatList(
      "Next", "\\/",
      actions.isEmpty
        ? ["UNCHANGED vars"]
        : actions.map { action in
          action.parameters.isEmpty
            ? action.name
            : "\\E \(formatBounds(ProofOperator(name: action.name, parameters: action.parameters))) : \(formatCall(ProofOperator(name: action.name, parameters: action.parameters)))"
        }))
  sections.append("Spec == Init /\\ [][Next]_vars")
  sections.append(contentsOf: parts.invariantDefinitions.map(\.text))
  sections.append(formatList("Inv", "/\\", goals))
  sections.append(
    [
      "THEOREM Invariance == Spec => []Inv",
      "<1>1. Init => Inv\n  BY \(formatDefs("Init", "Inv", "TypeOK"))",
      "<1>2. Inv /\\ [Next]_vars => Inv'",
      "  <2> SUFFICES ASSUME Inv, [Next]_vars PROVE Inv' OBVIOUS",
      steps.joined(separator: "\n"),
      "  <2>. QED BY \(steps.indices.map { "<2>\($0 + 1)" }.joined(separator: ", "))\(parts.assumptionNames.isEmpty ? "" : ", " + parts.assumptionNames.joined(separator: ", ")) DEF Next",
      "<1>. QED BY <1>1, <1>2, PTL\(parts.assumptionNames.isEmpty ? "" : ", " + parts.assumptionNames.joined(separator: ", ")) DEF Spec",
    ].joined(separator: "\n"))
  sections.append(
    contentsOf: invariantTexts.map { invariant in
      "THEOREM Spec => []\(invariant.hasPrefix("\\A") ? "(\(invariant))" : invariant) BY Invariance, PTL\(parts.assumptionNames.isEmpty ? "" : ", " + parts.assumptionNames.joined(separator: ", ")) DEF Inv"
    })
  sections.append("====")
  return sections.joined(separator: "\n\n") + "\n"
}

extension SwiftProofModule {
  /// The line printed with a proof of a file whose Int arithmetic can overflow at runtime.
  public static let intOverflowNote =
    "Note: the proof treats Int as an unbounded integer, so it does not prove that no Int operation in this file overflows."

  /// Whether the program writes an Int addition, subtraction, or multiplication.
  public static func usesIntArithmetic(source: String) -> Bool {
    guard let program = try? SwiftSourceParser.parse(source) else { return false }
    for variable in program.variables {
      if let initial = variable.initial, expressionUsesIntArithmetic(initial) { return true }
    }
    for function in program.functions {
      if function.body.contains(where: statementUsesIntArithmetic) { return true }
    }
    return false
  }

  private static func expressionUsesIntArithmetic(_ expression: SwiftSourceExpr) -> Bool {
    switch expression {
    case .integer, .boolean, .string, .variable, .enumCase, .nilLiteral, .modelValue:
      return false
    case .not(let value), .negate(let value), .forceUnwrap(let value),
      .awaitExpression(let value):
      return expressionUsesIntArithmetic(value)
    case .binary(let operation, let lhs, let rhs):
      if ["+", "-", "*"].contains(operation) { return true }
      return expressionUsesIntArithmetic(lhs) || expressionUsesIntArithmetic(rhs)
    case .choose(let condition, let then, let otherwise):
      return expressionUsesIntArithmetic(condition) || expressionUsesIntArithmetic(then)
        || expressionUsesIntArithmetic(otherwise)
    case .call(_, let arguments):
      return arguments.contains { expressionUsesIntArithmetic($0.value) }
    case .enumCaseValue(_, _, let arguments):
      return arguments.contains { expressionUsesIntArithmetic($0.value) }
    case .enumTag(let base), .enumPayload(let base, _, _):
      return expressionUsesIntArithmetic(base)
    case .member(let base, _), .collectionCount(let base, _), .collectionIsEmpty(let base, _),
      .arrayHead(let base), .arrayTail(let base), .arrayLast(let base),
      .arrayDropLast(let base):
      return expressionUsesIntArithmetic(base)
    case .arrayInsertAt(let base, let index, let value):
      return expressionUsesIntArithmetic(base) || expressionUsesIntArithmetic(index)
        || expressionUsesIntArithmetic(value)
    case .arrayRemoveAt(let base, let index):
      return expressionUsesIntArithmetic(base) || expressionUsesIntArithmetic(index)
    case .arrayConcat(let base, let value), .stringHasPrefix(let base, let value),
      .stringHasSuffix(let base, let value), .stringConcat(let base, let value):
      return expressionUsesIntArithmetic(base) || expressionUsesIntArithmetic(value)
    case .stringLength(let base), .stringValue(let base):
      return expressionUsesIntArithmetic(base)
    case .dictionaryKeys(let base), .dictionaryValues(let base):
      return expressionUsesIntArithmetic(base)
    case .tuple(let elements), .collectionLiteral(let elements), .arrayLiteral(let elements),
      .setLiteral(let elements):
      return elements.contains(where: expressionUsesIntArithmetic)
    case .record(let fields):
      return fields.contains { expressionUsesIntArithmetic($0.value) }
    case .update(let base, _, let value):
      return expressionUsesIntArithmetic(base) || expressionUsesIntArithmetic(value)
    case .mapUpdate(let base, let key, _, let value):
      return expressionUsesIntArithmetic(base) || expressionUsesIntArithmetic(key)
        || expressionUsesIntArithmetic(value)
    case .mapAdd(let base, let key, let value):
      return expressionUsesIntArithmetic(base) || expressionUsesIntArithmetic(key)
        || expressionUsesIntArithmetic(value)
    case .methodCall(let base, _, let arguments):
      return expressionUsesIntArithmetic(base)
        || arguments.contains { expressionUsesIntArithmetic($0.value) }
    case .closure(_, let body):
      return expressionUsesIntArithmetic(body)
    case .collectionClosure(_, let base, let initial, _, _, let body):
      return expressionUsesIntArithmetic(base)
        || (initial.map(expressionUsesIntArithmetic) ?? false)
        || expressionUsesIntArithmetic(body)
    case .subscriptAccess(let base, let index), .dictionaryRead(let base, let index):
      return expressionUsesIntArithmetic(base) || expressionUsesIntArithmetic(index)
    case .dictionaryLiteral(let entries), .dictionaryValueLiteral(let entries):
      return entries.contains {
        expressionUsesIntArithmetic($0.key) || expressionUsesIntArithmetic($0.value)
      }
    case .arrayAppend(let base, let value), .arrayUpdate(let base, _, let value),
      .dictionaryUpdate(let base, _, let value), .setInsert(let base, let value),
      .setRemove(let base, let value), .arrayContains(let base, let value),
      .setContains(let base, let value):
      return expressionUsesIntArithmetic(base) || expressionUsesIntArithmetic(value)
    case .setConversion(let base, _):
      return expressionUsesIntArithmetic(base)
    case .setUnion(let lhs, let rhs), .setIntersection(let lhs, let rhs),
      .setSubtracting(let lhs, let rhs), .setSubset(let lhs, let rhs):
      return expressionUsesIntArithmetic(lhs) || expressionUsesIntArithmetic(rhs)
    case .arraySlice(let base, let lower, let upper, _):
      return expressionUsesIntArithmetic(base) || expressionUsesIntArithmetic(lower)
        || expressionUsesIntArithmetic(upper)
    case .arrayPrefix(let base, let length), .arraySuffix(let base, let length),
      .arrayDropFirst(let base, let length), .arrayDropLastCount(let base, let length),
      .dictionaryRemove(let base, let length):
      return expressionUsesIntArithmetic(base) || expressionUsesIntArithmetic(length)
    case .intRange(let lower, let upper, _, _):
      return expressionUsesIntArithmetic(lower) || expressionUsesIntArithmetic(upper)
    }
  }

  private static let arithmeticAssignments: Set<String> = ["+=", "-=", "*="]

  private static func statementUsesIntArithmetic(_ statement: SwiftSourceStatement) -> Bool {
    switch statement {
    case .bind(_, _, let value, _, _), .asyncLet(_, _, let value, _, _),
      .returnExpression(let value, _, _), .throwStatement(let value, _, _):
      return expressionUsesIntArithmetic(value)
    case .assign(_, let operation, let value, _, _),
      .assignPath(_, _, let operation, let value, _, _):
      return arithmeticAssignments.contains(operation) || expressionUsesIntArithmetic(value)
    case .assignSubscript(_, let index, let operation, let value, _, _):
      return arithmeticAssignments.contains(operation) || expressionUsesIntArithmetic(index)
        || expressionUsesIntArithmetic(value)
    case .fieldSubscriptStatement(_, _, let index, let operation, let value, _, _):
      return arithmeticAssignments.contains(operation) || expressionUsesIntArithmetic(index)
        || expressionUsesIntArithmetic(value)
    case .methodStatement(_, _, let arguments, _, _):
      return arguments.contains { expressionUsesIntArithmetic($0.value) }
    case .fieldMethodStatement(_, _, _, let arguments, _, _):
      return arguments.contains { expressionUsesIntArithmetic($0.value) }
    case .branch(let condition, let then, let otherwise, _, _):
      return expressionUsesIntArithmetic(condition)
        || then.contains(where: statementUsesIntArithmetic)
        || otherwise.contains(where: statementUsesIntArithmetic)
    case .optionalBranch(_, let value, let then, let otherwise, _, _):
      return expressionUsesIntArithmetic(value)
        || then.contains(where: statementUsesIntArithmetic)
        || otherwise.contains(where: statementUsesIntArithmetic)
    case .caseBranch(_, let value, let then, let otherwise, _, _):
      return expressionUsesIntArithmetic(value)
        || then.contains(where: statementUsesIntArithmetic)
        || otherwise.contains(where: statementUsesIntArithmetic)
    case .guardCondition(let condition, _, _):
      return expressionUsesIntArithmetic(condition)
    case .guardOptionalBind(_, let value, _, _):
      return expressionUsesIntArithmetic(value)
    case .guardCase(_, let value, _, _):
      return expressionUsesIntArithmetic(value)
    case .switchStatement(let value, let cases, _, _):
      return expressionUsesIntArithmetic(value)
        || cases.contains { $0.body.contains(where: statementUsesIntArithmetic) }
    case .block(let body):
      return body.contains(where: statementUsesIntArithmetic)
    case .forLoop(_, let lower, let upper, _, let body, _, _):
      return expressionUsesIntArithmetic(lower) || expressionUsesIntArithmetic(upper)
        || body.contains(where: statementUsesIntArithmetic)
    case .forEachLoop(_, let collection, let body, _, _),
      .tupleForEachLoop(_, let collection, let body, _, _):
      return expressionUsesIntArithmetic(collection)
        || body.contains(where: statementUsesIntArithmetic)
    case .forEachCollection(_, _, let body, _, _):
      return body.contains(where: statementUsesIntArithmetic)
    case .whileLoop(let condition, let body, _, _),
      .repeatWhile(let condition, let body, _, _):
      return expressionUsesIntArithmetic(condition)
        || body.contains(where: statementUsesIntArithmetic)
    case .tryCatch(let tryBody, let catchBody, _, _):
      return tryBody.contains(where: statementUsesIntArithmetic)
        || catchBody.contains(where: statementUsesIntArithmetic)
    case .returnVoid, .breakStatement, .continueStatement:
      return false
    case .labeledStatement(_, let statement, _, _):
      return statementUsesIntArithmetic(statement)
    case .call(_, let arguments, _, _):
      return arguments.contains { expressionUsesIntArithmetic($0.value) }
    }
  }


}
