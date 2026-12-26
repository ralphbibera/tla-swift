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

/// A guarded simultaneous assignment. Omitted variables retain their previous values.
public struct ContractAction {
  public let name: String
  public let condition: ContractExpression
  public let updates: [String: ContractExpression]

  public init(
    _ name: String, when condition: ContractExpression = true,
    updates: [String: ContractExpression]
  ) {
    self.name = name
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
  case nonconstantInitialValue(String)
}

/// A finite-state model whose initial assignments declare its state variables.
public struct Contract {
  public let name: String
  public let initial: [String: ContractExpression]
  public let actions: [ContractAction]
  public let invariants: [String: ContractExpression]
  public var checksDeadlock: Bool

  public init(
    name: String, initial: [String: ContractExpression], actions: [ContractAction],
    invariants: [String: ContractExpression] = [:], checksDeadlock: Bool = true
  ) {
    self.name = name
    self.initial = initial
    self.actions = actions
    self.invariants = invariants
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
    guard !initial.isEmpty else { throw ContractError.missingVariables }
    guard !actions.isEmpty else { throw ContractError.missingActions }
    let variables = initial.keys.sorted()
    let checks = invariants.keys.sorted()
    var declared = Set<String>()
    for id in [name] + variables + actions.map(\.name) + checks {
      guard id.first?.isLetter == true,
        id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }),
        !Self.reserved.contains(id)
      else { throw ContractError.invalidName(id) }
      guard declared.insert(id).inserted else { throw ContractError.duplicateName(id) }
    }
    func render(_ expression: ContractExpression) throws -> String {
      if let unknown = expression.references.subtracting(variables).min() {
        throw ContractError.unknownVariable(unknown)
      }
      return expression.text
    }
    let assignments = try variables.map { key in
      let value = initial[key]!
      guard value.references.isEmpty else { throw ContractError.nonconstantInitialValue(key) }
      return "\(key) = \(value.text)"
    }
    let and = " /\\ "
    var sections = [
      "---- MODULE \(name) ----\nEXTENDS Integers",
      "VARIABLES " + variables.joined(separator: ", "),
      "Init == " + assignments.joined(separator: and),
    ]
    for action in actions {
      if let unknown = Set(action.updates.keys).subtracting(variables).min() {
        throw ContractError.unknownVariable(unknown)
      }
      var terms = [try render(action.condition)]
      for key in variables {
        if let value = action.updates[key] {
          terms.append("\(key)' = \(try render(value))")
        } else {
          terms.append("UNCHANGED \(key)")
        }
      }
      sections.append("\(action.name) == " + terms.joined(separator: and))
    }
    sections.append("Next == " + actions.map(\.name).joined(separator: " \\/ "))
    var config = ["INIT Init", "NEXT Next"]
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
