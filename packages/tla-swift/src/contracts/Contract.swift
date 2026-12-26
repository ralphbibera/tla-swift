/// A symbolic expression. Comparisons construct formulas rather than evaluating Swift values.
public struct ContractExpression: ExpressibleByIntegerLiteral, ExpressibleByBooleanLiteral,
  ExpressibleByStringLiteral
{
  fileprivate let text: String
  fileprivate let references: Set<String>

  private init(_ text: String, references: Set<String> = []) {
    self.text = text
    self.references = references
  }

  public init(integerLiteral value: Int32) {
    self.init(value < 0 ? "(\(value))" : String(value))
  }

  public init(booleanLiteral value: Bool) { self.init(value ? "TRUE" : "FALSE") }
  public init(stringLiteral value: String) { self.init("\"\(Value.escape(value))\"") }

  public static func variable(_ name: String) -> Self { Self(name, references: [name]) }

  public static func modelValue(_ name: String) -> Self { Self(name) }

  public static func record(_ fields: [(name: String, value: Self)]) -> Self {
    let text = "[" + fields.map { "\($0.name) |-> \($0.value.text)" }.joined(separator: ", ") + "]"
    return Self(text, references: fields.reduce(into: Set<String>()) { $0.formUnion($1.value.references) })
  }

  public static func tuple(_ elements: [Self]) -> Self {
    let text = "<<" + elements.map(\.text).joined(separator: ", ") + ">>"
    return Self(
      text, references: elements.reduce(into: Set<String>()) { $0.formUnion($1.references) })
  }

  public func field(_ name: String) -> Self {
    if let index = Int(name) {
      return Self("\(text)[\(index + 1)]", references: references)
    }
    return Self("\(text).\(name)", references: references)
  }

  public func update(path: [String], to value: Self) -> Self {
    let target = path.map { segment in
      if let index = Int(segment) { return "[\(index + 1)]" }
      return ".\(segment)"
    }.joined()
    return Self(
      "[\(text) EXCEPT !\(target) = \(value.text)]",
      references: references.union(value.references))
  }

  private func binary(_ op: String, _ rhs: Self) -> Self {
    Self("(\(text) \(op) \(rhs.text))", references: references.union(rhs.references))
  }

  public static func + (lhs: Self, rhs: Self) -> Self { lhs.binary("+", rhs) }
  public static func - (lhs: Self, rhs: Self) -> Self { lhs.binary("-", rhs) }
  public static func * (lhs: Self, rhs: Self) -> Self { lhs.binary("*", rhs) }
  public static func / (lhs: Self, rhs: Self) -> Self { lhs.binary("\\div", rhs) }
  public static func % (lhs: Self, rhs: Self) -> Self { lhs.binary("%", rhs) }
  public static func == (lhs: Self, rhs: Self) -> Self { lhs.binary("=", rhs) }
  public static func != (lhs: Self, rhs: Self) -> Self { lhs.binary("/=", rhs) }
  public static func < (lhs: Self, rhs: Self) -> Self { lhs.binary("<", rhs) }
  public static func > (lhs: Self, rhs: Self) -> Self { lhs.binary(">", rhs) }
  public static func <= (lhs: Self, rhs: Self) -> Self { lhs.binary("<=", rhs) }
  public static func >= (lhs: Self, rhs: Self) -> Self { lhs.binary(">=", rhs) }
  public static func && (lhs: Self, rhs: Self) -> Self { lhs.binary("/\\", rhs) }
  public static func || (lhs: Self, rhs: Self) -> Self { lhs.binary("\\/", rhs) }
  public static prefix func ! (value: Self) -> Self {
    Self("(~\(value.text))", references: value.references)
  }

  public func implies(_ consequence: Self) -> Self { binary("=>", consequence) }

  public func isIn(_ set: String) -> Self { Self("(\(text) \\in \(set))", references: references) }

  public func choose(then yes: Self, else no: Self) -> Self {
    Self(
      "(IF \(text) THEN \(yes.text) ELSE \(no.text))",
      references: references.union(yes.references).union(no.references))
  }
}

/// A formal action parameter and the finite set of values it ranges over.
public struct ContractActionParameter {
  public let name: String
  public let domain: String

  public init(_ name: String, domain: String) {
    self.name = name
    self.domain = domain
  }
}

/// A guarded simultaneous assignment. Omitted variables retain their previous values.
public struct ContractAction {
  public let name: String
  public let parameters: [ContractActionParameter]
  public let condition: ContractExpression
  public let updates: [String: ContractExpression]

  public init(
    _ name: String, parameters: [ContractActionParameter] = [],
    when condition: ContractExpression = true, updates: [String: ContractExpression]
  ) {
    self.name = name
    self.parameters = parameters
    self.condition = condition
    self.updates = updates
  }
}

public enum ContractError: Error, Equatable {
  case missingVariables
  case missingActions
  case invalidName(String)
  case duplicateName(String)
  case unknownVariable(String)
  case unknownAction(String)
  case nonconstantInitialValue(String)
}

public enum ContractTemporalOperator: Equatable {
  case eventually
  case alwaysEventually
  case eventuallyAlways

  var prefix: String {
    switch self {
    case .eventually: return "<>"
    case .alwaysEventually: return "[]<>"
    case .eventuallyAlways: return "<>[]"
    }
  }
}

public enum ContractProperty {
  case temporal(name: String, temporal: ContractTemporalOperator, condition: ContractExpression)
  case leadsTo(name: String, cause: ContractExpression, effect: ContractExpression)
  case action(name: String, condition: ContractExpression)

  public var name: String {
    switch self {
    case .temporal(let name, _, _), .leadsTo(let name, _, _), .action(let name, _):
      return name
    }
  }
}

public enum ContractFairnessKind: Equatable {
  case weak
  case strong
}

public struct ContractFairness {
  public let action: String
  public let kind: ContractFairnessKind

  public init(_ action: String, kind: ContractFairnessKind = .weak) {
    self.action = action
    self.kind = kind
  }
}

/// A finite-state model whose initial assignments declare its state variables.
public struct Contract {
  public let name: String
  public let initial: [String: ContractExpression]
  public let initialDomains: [String: String]
  public let actions: [ContractAction]
  public let invariants: [String: ContractExpression]
  public let properties: [ContractProperty]
  public let fairness: [ContractFairness]
  public let modelValues: [String]
  public var checksDeadlock: Bool

  public init(
    name: String, initial: [String: ContractExpression], initialDomains: [String: String] = [:],
    actions: [ContractAction], invariants: [String: ContractExpression] = [:],
    properties: [ContractProperty] = [], fairness: [ContractFairness] = [],
    modelValues: [String] = [], checksDeadlock: Bool = true
  ) {
    self.name = name
    self.initial = initial
    self.initialDomains = initialDomains
    self.actions = actions
    self.invariants = invariants
    self.properties = properties
    self.fairness = fairness
    self.modelValues = modelValues
    self.checksDeadlock = checksDeadlock
  }

  private static let reserved: Set<String> = [
    "ASSUME", "ASSUMPTION", "AXIOM", "CASE", "CHOOSE", "CONSTANT", "CONSTANTS", "ELSE", "EXCEPT",
    "EXTENDS", "IF", "IN", "INSTANCE", "LET", "LOCAL", "MODULE", "OTHER", "THEN", "THEOREM",
    "LEMMA", "PROPOSITION", "COROLLARY", "VARIABLE", "VARIABLES", "WITH", "DOMAIN", "ENABLED",
    "SUBSET", "UNCHANGED", "UNION", "BY", "HAVE", "HIDE", "LAMBDA", "NEW", "OBVIOUS", "OMITTED",
    "PICK", "PROOF", "PROVE", "QED", "RECURSIVE", "STATE", "SUFFICES", "TAKE", "TEMPORAL", "USE",
    "WITNESS", "ACTION", "DEFINE", "ONLY", "DEF", "DEFS", "TRUE", "FALSE", "BOOLEAN", "STRING",
    "Nat", "Int", "Naturals", "Integers", "Init", "Next", "INIT", "NEXT", "SPECIFICATION",
    "INVARIANT", "INVARIANTS", "PROPERTY", "PROPERTIES", "CONSTRAINT", "CONSTRAINTS",
    "ACTION_CONSTRAINT", "ACTION_CONSTRAINTS", "POSTCONDITION", "POSTCONDITIONS", "POSSIBLE",
    "VIEW", "SYMMETRY", "ALIAS", "PERIODIC", "RL_REWARD", "CHECK_DEADLOCK",
  ]

  /// Generates a TLA+ module and its matching TLC configuration without writing files.
  public func translate() throws -> (module: String, config: String) {
    guard !initial.isEmpty || !initialDomains.isEmpty else { throw ContractError.missingVariables }
    guard !actions.isEmpty else { throw ContractError.missingActions }
    let variables = Set(initial.keys).union(initialDomains.keys).sorted()
    let checks = invariants.keys.sorted()
    let actionNames = Set(actions.map(\.name))
    var declared = Set<String>()
    for id in
      [name] + variables + actions.map(\.name) + checks + properties.map(\.name)
      + modelValues
    {
      guard id.first?.isLetter == true,
        id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }),
        !Self.reserved.contains(id)
      else { throw ContractError.invalidName(id) }
      guard declared.insert(id).inserted else { throw ContractError.duplicateName(id) }
    }
    for fairness in fairness where !actionNames.contains(fairness.action) {
      throw ContractError.unknownAction(fairness.action)
    }
    func render(_ expression: ContractExpression, allowing parameters: Set<String> = [])
      throws -> String
    {
      let references = Set(expression.references.map { reference in
        reference.hasSuffix("'") ? String(reference.dropLast()) : reference
      })
      if let unknown = references.subtracting(variables).subtracting(parameters).min() {
        throw ContractError.unknownVariable(unknown)
      }
      return expression.text
    }
    func quantifiedCall(_ action: ContractAction) -> String {
      guard !action.parameters.isEmpty else { return action.name }
      let bounds = action.parameters.map { "\($0.name) \\in \($0.domain)" }
      let args = action.parameters.map(\.name).joined(separator: ", ")
      return "\\E " + bounds.joined(separator: ", ") + " : \(action.name)(\(args))"
    }
    let assignments = try variables.map { key -> String in
      if let domain = initialDomains[key] {
        return "\(key) \\in \(domain)"
      }
      guard let value = initial[key] else {
        throw ContractError.nonconstantInitialValue(key)
      }
      guard value.references.isEmpty else { throw ContractError.nonconstantInitialValue(key) }
      return "\(key) = \(value.text)"
    }
    let and = " /\\ "
    var header = "---- MODULE \(name) ----\nEXTENDS Integers"
    if !modelValues.isEmpty {
      header += "\nCONSTANTS " + modelValues.joined(separator: ", ")
    }
    var sections = [
      header,
      "VARIABLES " + variables.joined(separator: ", "),
      "Init == " + assignments.joined(separator: and),
    ]
    var stepNames: [String: String] = [:]
    for action in actions {
      if let unknown = Set(action.updates.keys).subtracting(variables).min() {
        throw ContractError.unknownVariable(unknown)
      }
      var parameterNames = Set<String>()
      for parameter in action.parameters {
        guard parameter.name.first?.isLetter == true,
          parameter.name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }),
          !Self.reserved.contains(parameter.name)
        else { throw ContractError.invalidName(parameter.name) }
        guard parameterNames.insert(parameter.name).inserted,
          !declared.contains(parameter.name)
        else { throw ContractError.duplicateName(parameter.name) }
      }
      var terms = [try render(action.condition, allowing: parameterNames)]
      for key in variables {
        if let value = action.updates[key] {
          terms.append("\(key)' = \(try render(value, allowing: parameterNames))")
        } else {
          terms.append("UNCHANGED \(key)")
        }
      }
      let signature =
        action.parameters.isEmpty
        ? action.name
        : "\(action.name)(\(action.parameters.map(\.name).joined(separator: ", ")))"
      sections.append("\(signature) == " + terms.joined(separator: and))
      if !action.parameters.isEmpty {
        var stepName = "\(action.name)Step"
        var suffix = 2
        while declared.contains(stepName) {
          stepName = "\(action.name)Step\(suffix)"
          suffix += 1
        }
        declared.insert(stepName)
        stepNames[action.name] = stepName
        sections.append("\(stepName) == \(quantifiedCall(action))")
      }
    }
    sections.append(
      "Next == " + actions.map(quantifiedCall).joined(separator: " \\/ "))
    var config = modelValues.map { "CONSTANT \($0) = \($0)" }
    var varsName: String?
    if properties.isEmpty && fairness.isEmpty {
      config += ["INIT Init", "NEXT Next"]
    } else {
      var generated = declared
      var suffix = 2
      func fresh(_ base: String) -> String {
        var candidate = base
        while generated.contains(candidate) {
          candidate = "\(base)\(suffix)"
          suffix += 1
        }
        generated.insert(candidate)
        return candidate
      }
      let actionVars = fresh("vars")
      varsName = actionVars
      let specName = fresh("Spec")
      sections.append("\(actionVars) == <<" + variables.joined(separator: ", ") + ">>")
      var specTerms = ["Init", "[][Next]_\(actionVars)"]
      for fairness in fairness {
        let operatorName = fairness.kind == .weak ? "WF" : "SF"
        specTerms.append(
          "\(operatorName)_\(actionVars)(\(stepNames[fairness.action] ?? fairness.action))")
      }
      sections.append("\(specName) == " + specTerms.joined(separator: and))
      config.append("SPECIFICATION \(specName)")
    }
    for property in properties {
      switch property {
      case .temporal(let name, let temporal, let condition):
        sections.append("\(name) == \(temporal.prefix)(\(try render(condition)))")
      case .leadsTo(let name, let cause, let effect):
        sections.append("\(name) == (\(try render(cause))) ~> (\(try render(effect)))")
      case .action(let name, let condition):
        sections.append("\(name) == [][\(try render(condition))]_\(varsName ?? "vars")")
      }
      config.append("PROPERTY \(property.name)")
    }
    for key in checks {
      sections.append("\(key) == \(try render(invariants[key]!))")
      config.append("INVARIANT \(key)")
    }
    config.append("CHECK_DEADLOCK " + (checksDeadlock ? "TRUE" : "FALSE"))
    sections.append("====")
    return (sections.joined(separator: "\n\n") + "\n", config.joined(separator: "\n") + "\n")
  }

  /// Checks the generated model in memory and returns the TLC exit status.
  public func check(reporter: Reporter, options: CheckOptions = CheckOptions()) throws -> Int32 {
    let output = try translate()
    return ModelChecker.run(module: name, config: output.config, options: options, reporter: reporter) {
      $0 == name ? output.module : nil
    }
  }
}
