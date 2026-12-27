enum Operation {
  case apply, name, numeral, decimal, string, at, lambda, operatorArgument, label, substitution
  case tuple, setEnumeration, setFilter, setMap, setOfFunctions, setOfRecords, record
  case function, recursiveFunction, functionApply, recordSelect, except, product
  case ifThenElse, caseOf, letIn, conjunctionList, disjunctionList
  case boundedExists, boundedForall, boundedChoose
  case unboundedExists, unboundedForall, unboundedChoose, temporalExists, temporalForall
  case squareAction, angleAction, weakFairness, strongFairness
  case and, or, implies, equivalent, not, equal, notEqual, isIn, isNotIn, isSubset
  case union, intersection, difference, powerset, bigUnion, domain
  case prime, unchanged, enabled, always, eventually, leadsTo, guarantees, compose

  static let builtins: [String: Operation] = [
    "\\land": .and, "\\lor": .or, "=>": .implies, "\\equiv": .equivalent, "\\lnot": .not,
    "=": .equal, "/=": .notEqual, "\\in": .isIn, "\\notin": .isNotIn, "\\subseteq": .isSubset,
    "\\union": .union, "\\intersect": .intersection, "\\": .difference, "SUBSET": .powerset,
    "UNION": .bigUnion, "DOMAIN": .domain, "'": .prime, "UNCHANGED": .unchanged,
    "ENABLED": .enabled, "[]": .always, "<>": .eventually, "~>": .leadsTo, "-+->": .guarantees,
    "\\cdot": .compose,
  ]
}

final class Bound {
  let names: [Identifier]
  let isTuple: Bool
  // Bound domains and symbols are fixed after resolution.
  @exclusivity(unchecked) var domain: Expression?
  // Bound domains and symbols are fixed after resolution.
  @exclusivity(unchecked) var symbols: [Symbol] = []

  init(names: [Identifier], isTuple: Bool, domain: Expression?) {
    self.names = names
    self.isTuple = isTuple
    self.domain = domain
  }
}

struct Identifier {
  let name: String
  let location: Location
}

struct NamePart {
  var name: String
  var arguments: [Expression]
  let location: Location
  var argumentLocation: Location? = nil
}

struct ExceptUpdate {
  let path: [Expression]
  let value: Expression
  let location: Location
  let pathLocation: Location
}

final class Expression {
  // Expressions are frozen once resolution finishes.
  @exclusivity(unchecked) var operation: Operation
  // Expressions are frozen once resolution finishes.
  @exclusivity(unchecked) var arguments: [Expression]
  // Expressions are frozen once resolution finishes.
  @exclusivity(unchecked) var location: Location
  // Expressions are frozen once resolution finishes.
  @exclusivity(unchecked) var argumentLocation: Location?
  // Expressions are frozen once resolution finishes.
  @exclusivity(unchecked) var symbol: Symbol?
  // Expressions are frozen once resolution finishes.
  @exclusivity(unchecked) var text = ""
  // Expressions are frozen once resolution finishes.
  @exclusivity(unchecked) var parts: [NamePart] = []
  // Expressions are frozen once resolution finishes.
  @exclusivity(unchecked) var bounds: [Bound] = []
  // Expressions are frozen once resolution finishes.
  @exclusivity(unchecked) var fields: [String] = []
  // Expressions are frozen once resolution finishes.
  @exclusivity(unchecked) var fieldLocations: [Location] = []
  // Expressions are frozen once resolution finishes.
  @exclusivity(unchecked) var fieldValues: [Value] = []
  // Expressions are frozen once resolution finishes.
  @exclusivity(unchecked) var updates: [ExceptUpdate] = []
  // Expressions are frozen once resolution finishes.
  @exclusivity(unchecked) var caseLocations: [Location] = []
  // Expressions are frozen once resolution finishes.
  @exclusivity(unchecked) var other: Expression?
  // Expressions are frozen once resolution finishes.
  @exclusivity(unchecked) var units: [Unit] = []
  /// The operators a LET defines, in order.
  // Expressions are frozen once resolution finishes.
  @exclusivity(unchecked) var definedSymbols: [Symbol] = []
  // Expressions are frozen once resolution finishes.
  @exclusivity(unchecked) var substitutions: [(symbol: Symbol, expression: Expression)] = []
  // Expressions are frozen once resolution finishes.
  @exclusivity(unchecked) var value: Value?
  // Expressions are frozen once resolution finishes.
  @exclusivity(unchecked) var level = Level.constant
  // Expressions are frozen once resolution finishes.
  @exclusivity(unchecked) var isSelectedSubexpression = false
  // Expressions are frozen once resolution finishes.
  @exclusivity(unchecked) var labelParameterSymbols: [Symbol] = []
  // Expressions are frozen once resolution finishes.
  @exclusivity(unchecked) var fast: FastCompilation = .unchecked
  // Expressions are frozen once resolution finishes.
  @exclusivity(unchecked) var fastNext: FastNextCompilation = .unchecked
  // Expressions are frozen once resolution finishes.
  @exclusivity(unchecked) var cachedFieldName: InternedString?
  // Expressions are frozen once resolution finishes.
  @exclusivity(unchecked) var cachedFieldNames: [InternedString]?

  init(_ operation: Operation, _ arguments: [Expression] = [], at location: Location) {
    self.operation = operation
    self.arguments = arguments
    self.location = location
  }
}

struct OperatorDeclaration {
  let name: String
  let arity: Int
  let location: Location
}

struct InstanceSyntax {
  let module: Identifier
  let substitutions: [(name: Identifier, expression: Expression)]
  let location: Location
}

enum DefinitionBody {
  case expression(Expression)
  case function([Bound], Expression)
  case instance(InstanceSyntax)
}

struct DefinitionSyntax {
  let name: Identifier
  let parameters: [OperatorDeclaration]
  let body: DefinitionBody
  let isLocal: Bool
  let location: Location
}

enum Unit {
  case constants([OperatorDeclaration])
  case variables([Identifier])
  case recursive([OperatorDeclaration])
  case definition(DefinitionSyntax)
  case instance(InstanceSyntax, isLocal: Bool)
  case assumption(name: Identifier?, Expression, isAxiom: Bool, Location)
  case theorem(name: Identifier?, Expression?, Location)
  case module(ModuleSyntax)
}

final class ModuleSyntax {
  let name: Identifier
  let extends: [Identifier]
  let units: [Unit]
  let location: Location
  let proofInstances: [InstanceSyntax]

  init(
    name: Identifier, extends: [Identifier], units: [Unit], location: Location,
    proofInstances: [InstanceSyntax] = []
  ) {
    self.name = name
    self.extends = extends
    self.units = units
    self.location = location
    self.proofInstances = proofInstances
  }
}
