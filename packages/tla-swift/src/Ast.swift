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
  var domain: Expression?
  var symbols: [Symbol] = []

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
  var operation: Operation
  var arguments: [Expression]
  var location: Location
  var argumentLocation: Location?
  var symbol: Symbol?
  var text = ""
  var parts: [NamePart] = []
  var bounds: [Bound] = []
  var fields: [String] = []
  var fieldLocations: [Location] = []
  var fieldValues: [Value] = []
  var updates: [ExceptUpdate] = []
  var caseLocations: [Location] = []
  var other: Expression?
  var units: [Unit] = []
  /// The operators a LET defines, in order.
  var definedSymbols: [Symbol] = []
  var substitutions: [(symbol: Symbol, expression: Expression)] = []
  var value: Value?
  var level = Level.constant
  var isSelectedSubexpression = false
  var labelParameterSymbols: [Symbol] = []
  var fast: FastCompilation = .unchecked
  var fastNext: FastNextCompilation = .unchecked
  var cachedFieldName: InternedString?
  var cachedFieldNames: [InternedString]?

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
