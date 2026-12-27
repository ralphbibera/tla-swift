import Foundation

// MARK: - Source locations

protocol SyntaxPositionTable {
  var module: String { get }
  var lines: [Int32] { get }
  var columns: [Int32] { get }
  var endColumns: [Int32] { get }
  func getLine(_ index: Int) -> Int
  func getColumn(_ index: Int) -> Int
  func getEndColumn(_ index: Int) -> Int
}

extension SyntaxPositionTable {
  func getLine(_ index: Int) -> Int { Int(lines[index]) }
  func getColumn(_ index: Int) -> Int { Int(columns[index]) }
  func getEndColumn(_ index: Int) -> Int { Int(endColumns[index]) }
}

final class SyntaxDeferredPositionTable: SyntaxPositionTable {
  let module: String
  private let prefixCount: Int
  private let prefixLineOffset: Int
  private let prefixLines: [Int32]
  private let prefixColumns: [Int32]
  private let prefixEndColumns: [Int32]
  private let tailLines: [Int32]
  private let tailColumns: [Int32]
  private let tailEndColumns: [Int32]
  private let totalCount: Int
  private var materializedLines: [Int32]?
  private var materializedColumns: [Int32]?
  private var materializedEndColumns: [Int32]?

  init(
    module: String, prefixLineOffset: Int, prefixLines: [Int32], prefixColumns: [Int32],
    prefixEndColumns: [Int32], tailLines: [Int32], tailColumns: [Int32],
    tailEndColumns: [Int32]
  ) {
    self.module = module
    self.prefixLineOffset = prefixLineOffset
    self.prefixLines = prefixLines
    self.prefixColumns = prefixColumns
    self.prefixEndColumns = prefixEndColumns
    self.tailLines = tailLines
    self.tailColumns = tailColumns
    self.tailEndColumns = tailEndColumns
    prefixCount = prefixLines.count
    totalCount = prefixLines.count + tailLines.count
  }

  func getLine(_ index: Int) -> Int {
    index < prefixCount
      ? Int(prefixLines[index]) + prefixLineOffset : Int(tailLines[index - prefixCount])
  }

  func getColumn(_ index: Int) -> Int {
    index < prefixCount ? Int(prefixColumns[index]) : Int(tailColumns[index - prefixCount])
  }

  func getEndColumn(_ index: Int) -> Int {
    index < prefixCount
      ? Int(prefixEndColumns[index]) : Int(tailEndColumns[index - prefixCount])
  }

  var lines: [Int32] {
    if let materializedLines { return materializedLines }
    var out = [Int32](repeating: 0, count: totalCount)
    for index in 0..<prefixCount {
      out[index] = prefixLines[index] + Int32(prefixLineOffset)
    }
    for index in 0..<tailLines.count {
      out[prefixCount + index] = tailLines[index]
    }
    materializedLines = out
    return out
  }

  var columns: [Int32] {
    if let materializedColumns { return materializedColumns }
    let out = prefixColumns + tailColumns
    materializedColumns = out
    return out
  }

  var endColumns: [Int32] {
    if let materializedEndColumns { return materializedEndColumns }
    let out = prefixEndColumns + tailEndColumns
    materializedEndColumns = out
    return out
  }
}

protocol SyntaxSourceLocation {
  var line: Int { get }
  var column: Int { get }
  var range: SyntaxSourceRange? { get }
}

struct SyntaxPoint: SyntaxSourceLocation {
  var line: Int
  var column: Int
  var range: SyntaxSourceRange? = nil
}

struct SyntaxSourceRange {
  var module: String
  var start: SyntaxSourceLocation
  var end: SyntaxSourceLocation
}

final class SyntaxTokenLocation: SyntaxSourceLocation {
  let line: Int
  let column: Int
  let table: SyntaxPositionTable
  private var startToken: Int
  private var endToken: Int

  init(
    line: Int, column: Int, table: SyntaxPositionTable, startToken: Int = -1,
    endToken: Int = -1
  ) {
    self.line = line
    self.column = column
    self.table = table
    self.startToken = startToken
    self.endToken = endToken
  }

  var range: SyntaxSourceRange? {
    guard endToken >= 0 else { return nil }
    return SyntaxSourceRange(
      module: table.module,
      start: SyntaxPoint(
        line: table.getLine(startToken), column: table.getColumn(startToken)),
      end: SyntaxPoint(
        line: table.getLine(endToken), column: table.getEndColumn(endToken)))
  }

  func setRange(_ startToken: Int, _ endToken: Int) {
    self.startToken = startToken
    self.endToken = endToken
  }

  var startTokenIndex: Int { startToken }
  var endTokenIndex: Int { endToken }
}

final class SyntaxTokenRange {
  let module: String
  let table: SyntaxPositionTable
  let startToken: Int
  let endToken: Int

  init(module: String, table: SyntaxPositionTable, startToken: Int, endToken: Int) {
    self.module = module
    self.table = table
    self.startToken = startToken
    self.endToken = endToken
  }

  var start: SyntaxSourceLocation {
    SyntaxPoint(
      line: table.getLine(startToken), column: table.getColumn(startToken))
  }

  var end: SyntaxSourceLocation {
    SyntaxPoint(
      line: table.getLine(endToken), column: table.getEndColumn(endToken))
  }

  var sourceRange: SyntaxSourceRange {
    SyntaxSourceRange(module: module, start: start, end: end)
  }
}

func withRangeStart(_ range: SyntaxSourceRange, _ start: SyntaxSourceLocation) -> SyntaxSourceRange {
  SyntaxSourceRange(module: range.module, start: start, end: range.end)
}

func withRangeEnd(_ range: SyntaxSourceRange, _ end: SyntaxSourceLocation) -> SyntaxSourceRange {
  SyntaxSourceRange(module: range.module, start: range.start, end: end)
}

// MARK: - Shared small types

struct SyntaxLocalResolution {
  var kind = "Local"
  var isSelf: Bool? = nil
  var isSubstitute: Bool? = nil
  var isDefinition: Bool? = nil
}

struct SyntaxOperatorParam {
  var name: String
  var arity: Int
  var location: SyntaxSourceLocation? = nil
}

struct SyntaxDeclaration {
  var name: String
  var arity: Int
  var location: SyntaxSourceLocation
}

struct SyntaxAssumption {
  var name: String?
  var expression: SyntaxExpression
  var isAxiom: Bool
  var location: SyntaxSourceLocation
}

struct SyntaxInstanceSubstitution {
  var name: String
  var nameRange: SyntaxSourceRange
  var expression: SyntaxExpression
}

struct SyntaxCaseArm {
  var condition: SyntaxExpression
  var body: SyntaxExpression
  var range: SyntaxSourceRange? = nil
}

struct SyntaxRecordField {
  var name: String
  var value: SyntaxExpression
  var location: SyntaxSourceLocation
}

enum SyntaxExceptPathStepKind {
  case field
  case index
}

struct SyntaxExceptPathStep {
  var kind: SyntaxExceptPathStepKind
  var name: String? = nil
  var args: [SyntaxExpression] = []
  var tupleRange: SyntaxSourceRange? = nil
}

struct SyntaxExceptUpdate {
  var path: [SyntaxExceptPathStep]
  var value: SyntaxExpression
  var range: SyntaxSourceRange
}

enum SyntaxBoundPatternKind {
  case name
  case tuple
}

struct SyntaxBoundPattern {
  var kind: SyntaxBoundPatternKind
  var name: String? = nil
  var names: [String] = []
  var ranges: [SyntaxSourceRange]? = nil
}

struct SyntaxBound {
  var pattern: SyntaxBoundPattern
  var set: SyntaxExpression
}

enum SyntaxSelectorKind {
  case name
  case operand
  case bound
  case at
  case colon
}

enum SyntaxSelectorOperand {
  case number(Int)
  case openTuple
  case closeTuple
}

struct SyntaxSelector {
  var kind: SyntaxSelectorKind
  var name: String? = nil
  var args: [SyntaxExpression] = []
  var operand: SyntaxSelectorOperand? = nil
}

enum SyntaxQuantifier {
  case forall
  case exists
}

enum SyntaxSymbolLevel: String {
  case constant = "Constant"
  case variable = "Variable"
  case state = "State"
  case action = "Action"
  case temporal = "Temporal"
}

struct SyntaxDefEntryError {
  var location: SanyLocation
  var message: String
}

// MARK: - Expressions

enum SyntaxExpressionKind {
  case number, decimal, string, identifier, apply, operatorReference, lambda
  case and, or, prime, unchanged, enabled, ifThenElse, caseOf, letIn
  case forall, exists, unboundedQuantifier, choose, setEnumeration, setFilter, setMap
  case tuple, functionConstruction, functionSet, record, recordSet, except, exceptAt
  case enabledVariable, functionApplication, bracket, fieldAccess, product
  case always, eventually, boxAction, angleAction, weakFairness, strongFairness
  case label, subexpression, selection
}

enum SyntaxLetUnit {
  case recursive(SyntaxDeclaration)
  case definition(SyntaxDefinition)
  case instance(SyntaxInstance)
}

final class SyntaxExpression {
  var kind: SyntaxExpressionKind
  var location: SyntaxSourceLocation

  // Number / String / Decimal
  var value: Double = 0
  var stringValue: String? = nil
  var text: String? = nil

  // Identifier / Apply / OperatorReference / Label
  var name: String? = nil
  var spelling: String? = nil
  var selectorRanges: [SyntaxSourceRange]? = nil
  var resolution: SyntaxLocalResolution? = nil
  var writtenKey: String? = nil
  var operatorName: String? = nil
  var operatorRange: SyntaxSourceRange? = nil
  var args: [SyntaxExpression] = []
  var argumentCounts: [Int]? = nil
  var argumentsRange: SyntaxSourceRange? = nil
  var argumentRanges: [SyntaxSourceRange?]? = nil
  var hasSubstitutedOperator: Bool? = nil
  var isParenthesized = false

  // Lambda / Label
  var params: [String] = []
  var paramRanges: [SyntaxSourceRange]? = nil
  var head: SyntaxSourceRange? = nil
  var body: SyntaxExpression? = nil

  // And / Or
  var operands: [SyntaxExpression] = []
  var isBulleted: Bool? = nil
  var prefixEnds: [SyntaxSourceLocation]? = nil

  // Unary expression wrappers
  var expression: SyntaxExpression? = nil

  // If
  var condition: SyntaxExpression? = nil
  var consequent: SyntaxExpression? = nil
  var alternative: SyntaxExpression? = nil

  // Case
  var arms: [SyntaxCaseArm] = []
  var other: SyntaxExpression? = nil
  var otherRange: SyntaxSourceRange? = nil

  // Let
  var definitions: [SyntaxDefinition] = []
  var instances: [SyntaxInstance]? = nil
  var recursive: [SyntaxDeclaration]? = nil
  var letUnits: [SyntaxLetUnit] = []

  // Quantifiers / Choose / SetFilter / SetMap / FunctionConstruction
  var bounds: [SyntaxBound] = []
  var quantifier: SyntaxQuantifier? = nil
  var names: [String]? = nil
  var nameRanges: [SyntaxSourceRange]? = nil
  var isTemporal: Bool? = nil
  var pattern: SyntaxBoundPattern? = nil
  var set: SyntaxExpression? = nil
  var bound: SyntaxBound? = nil
  var predicate: SyntaxExpression? = nil
  var definition: SyntaxDefinition? = nil

  // Enumeration / Tuple / Product
  var elements: [SyntaxExpression] = []
  var factors: [SyntaxExpression] = []

  // FunctionSet
  var domain: SyntaxExpression? = nil
  var range: SyntaxExpression? = nil

  // Record / RecordSet
  var fields: [SyntaxRecordField] = []

  // Except
  var function: SyntaxExpression? = nil
  var updates: [SyntaxExceptUpdate] = []

  // EnabledVariable / FieldAccess / Selection
  var substitution: SyntaxExpression? = nil
  var record: SyntaxExpression? = nil
  var field: String? = nil

  // Actions / Fairness
  var action: SyntaxExpression? = nil
  var `subscript`: SyntaxExpression? = nil
  var isEnabled: SyntaxExpression? = nil

  // Subexpression
  var selectors: [SyntaxSelector] = []

  init(kind: SyntaxExpressionKind, location: SyntaxSourceLocation) {
    self.kind = kind
    self.location = location
  }
}

// MARK: - Definitions, instances and modules

enum SyntaxDefinitionKind {
  case operatorDef
  case function
}

final class SyntaxDefinition {
  var kind: SyntaxDefinitionKind
  var name: String
  var sourceName: String? = nil
  var params: [SyntaxOperatorParam] = []
  var body: SyntaxExpression
  var bodyRange: SyntaxSourceRange? = nil
  var head: SyntaxSourceRange? = nil
  var isLocal: Bool
  var isRecursive: Bool
  var location: SyntaxSourceLocation
  var theoremRange: SyntaxSourceRange? = nil

  // Function definitions
  var bounds: [SyntaxBound] = []
  var isSelfReferential: Bool? = nil

  // Theorem / Let substitute / Standard alias variants
  var statement: SyntaxAssumeProve? = nil
  var isLetSubstitute: Bool? = nil
  var standardDefinition: SyntaxDefinition? = nil

  init(
    kind: SyntaxDefinitionKind, name: String, body: SyntaxExpression, isLocal: Bool,
    isRecursive: Bool, location: SyntaxSourceLocation
  ) {
    self.kind = kind
    self.name = name
    self.body = body
    self.isLocal = isLocal
    self.isRecursive = isRecursive
    self.location = location
  }
}

final class SyntaxInstance {
  var name: String?
  var params: [SyntaxOperatorParam] = []
  var module: String
  var substitutions: [SyntaxInstanceSubstitution] = []
  var isLocal: Bool
  var location: SyntaxSourceLocation
  var instanceRange: SyntaxSourceRange
  var definitionRange: SyntaxSourceRange? = nil
  var head: SyntaxSourceRange? = nil

  init(
    name: String?, params: [SyntaxOperatorParam], module: String,
    substitutions: [SyntaxInstanceSubstitution], isLocal: Bool,
    location: SyntaxSourceLocation, instanceRange: SyntaxSourceRange
  ) {
    self.name = name
    self.params = params
    self.module = module
    self.substitutions = substitutions
    self.isLocal = isLocal
    self.location = location
    self.instanceRange = instanceRange
  }
}

final class SyntaxNewSymbol {
  var name: String
  var arity: Int
  var level: SyntaxSymbolLevel
  var set: SyntaxExpression?
  var nameRange: SyntaxSourceRange? = nil
  var location: SyntaxSourceLocation

  init(
    name: String, arity: Int, level: SyntaxSymbolLevel, set: SyntaxExpression?,
    nameRange: SyntaxSourceRange? = nil, location: SyntaxSourceLocation
  ) {
    self.name = name
    self.arity = arity
    self.level = level
    self.set = set
    self.nameRange = nameRange
    self.location = location
  }
}

struct SyntaxAssumeProveLabel {
  var name: String
  var location: SyntaxSourceLocation
}

enum SyntaxAssumeProveItem {
  case expression(SyntaxExpression)
  case newSymbol(SyntaxNewSymbol)
  case assumeProve(SyntaxAssumeProve)
}

final class SyntaxAssumeProve {
  var label: SyntaxAssumeProveLabel? = nil
  var isBoxed: Bool? = nil
  var isProveBoxed: Bool? = nil
  var assumptions: [SyntaxAssumeProveItem] = []
  var conclusion: SyntaxExpression
  var location: SyntaxSourceLocation

  init(
    label: SyntaxAssumeProveLabel? = nil, isBoxed: Bool? = nil, isProveBoxed: Bool? = nil,
    assumptions: [SyntaxAssumeProveItem], conclusion: SyntaxExpression,
    location: SyntaxSourceLocation
  ) {
    self.label = label
    self.isBoxed = isBoxed
    self.isProveBoxed = isProveBoxed
    self.assumptions = assumptions
    self.conclusion = conclusion
    self.location = location
  }
}

enum SyntaxFact {
  case expression(SyntaxExpression)
  case moduleFact(name: String, location: SyntaxSourceLocation)
}

enum SyntaxUseKind {
  case use
  case hide
}

final class SyntaxUseOrHide {
  var kind: SyntaxUseKind
  var isOnly: Bool
  var facts: [SyntaxFact]
  var defs: [SyntaxFact]
  var defErrors: [Int: [SyntaxDefEntryError]]? = nil
  var keyword: SyntaxSourceRange
  var location: SyntaxSourceLocation

  init(
    kind: SyntaxUseKind, isOnly: Bool, facts: [SyntaxFact], defs: [SyntaxFact],
    keyword: SyntaxSourceRange, location: SyntaxSourceLocation
  ) {
    self.kind = kind
    self.isOnly = isOnly
    self.facts = facts
    self.defs = defs
    self.keyword = keyword
    self.location = location
  }
}

enum SyntaxProofKind {
  case obvious, omitted, by, steps
}

final class SyntaxProof {
  var kind: SyntaxProofKind
  var location: SyntaxSourceLocation
  var keyword: SyntaxSourceRange? = nil
  var isOnly: Bool = false
  var facts: [SyntaxFact] = []
  var defs: [SyntaxFact] = []
  var defErrors: [Int: [SyntaxDefEntryError]]? = nil
  var level: Int = 0
  var steps: [SyntaxProofStep] = []

  init(kind: SyntaxProofKind, location: SyntaxSourceLocation) {
    self.kind = kind
    self.location = location
  }
}

enum SyntaxDefineItem {
  case definition(SyntaxDefinition)
  case instance(SyntaxInstance)
}

enum SyntaxAssertStatement {
  case expression(SyntaxExpression)
  case assumeProve(SyntaxAssumeProve)
}

enum SyntaxStepBodyKind {
  case useOrHide, instance, define, have, take, witness, pick, caseOf, assertion, qed
}

final class SyntaxStepBody {
  var kind: SyntaxStepBodyKind
  var useOrHide: SyntaxUseOrHide? = nil
  var instance: SyntaxInstance? = nil
  var definitions: [SyntaxDefineItem] = []
  var expression: SyntaxExpression? = nil
  var names: [String] = []
  var nameRanges: [SyntaxSourceRange]? = nil
  var bounds: [SyntaxBound] = []
  var expressions: [SyntaxExpression] = []
  var body: SyntaxExpression? = nil
  var isSuffices: Bool = false
  var statement: SyntaxAssertStatement? = nil

  init(kind: SyntaxStepBodyKind) {
    self.kind = kind
  }
}

final class SyntaxProofStep {
  var name: String?
  var token: String
  var body: SyntaxStepBody
  var head: SyntaxSourceRange
  var statement: SyntaxSourceRange
  var proof: SyntaxProof?
  var location: SyntaxSourceLocation

  init(
    name: String?, token: String, body: SyntaxStepBody, head: SyntaxSourceRange,
    statement: SyntaxSourceRange, proof: SyntaxProof?, location: SyntaxSourceLocation
  ) {
    self.name = name
    self.token = token
    self.body = body
    self.head = head
    self.statement = statement
    self.proof = proof
    self.location = location
  }
}

enum SyntaxTheoremStatement {
  case expression(SyntaxExpression)
  case assumeProve(SyntaxAssumeProve)
}

final class SyntaxTheorem {
  var name: String?
  var statement: SyntaxTheoremStatement
  var proof: SyntaxProof?
  var location: SyntaxSourceLocation

  init(
    name: String?, statement: SyntaxTheoremStatement, proof: SyntaxProof?,
    location: SyntaxSourceLocation
  ) {
    self.name = name
    self.statement = statement
    self.proof = proof
    self.location = location
  }
}

enum SyntaxModuleUnitKind {
  case constants, variables, recursive, definition, instance, assumption, theorem, use, module
}

final class SyntaxModuleUnit {
  var kind: SyntaxModuleUnitKind
  var declarations: [SyntaxDeclaration] = []
  var definition: SyntaxDefinition? = nil
  var instance: SyntaxInstance? = nil
  var assumption: SyntaxAssumption? = nil
  var theorem: SyntaxTheorem? = nil
  var use: SyntaxUseOrHide? = nil
  var module: SyntaxModule? = nil
  var location: SyntaxSourceLocation

  init(kind: SyntaxModuleUnitKind, location: SyntaxSourceLocation) {
    self.kind = kind
    self.location = location
  }
}

final class SyntaxModule {
  var name: String
  var modules: [SyntaxModule] = []
  var extends: [String] = []
  var extendsRanges: [SyntaxSourceRange] = []
  var constants: [SyntaxDeclaration] = []
  var variables: [SyntaxDeclaration] = []
  var definitions: [SyntaxDefinition] = []
  var instances: [SyntaxInstance] = []
  var assumptions: [SyntaxAssumption] = []
  var location: SyntaxSourceLocation
  var theorems: [SyntaxTheorem] = []
  var uses: [SyntaxUseOrHide] = []
  var units: [SyntaxModuleUnit] = []
  var hasRecursiveLet = false
  var recordFields: [String] = []

  init(name: String, location: SyntaxSourceLocation) {
    self.name = name
    self.location = location
  }
}

// MARK: - Helpers

func getModuleUnitLocation(_ unit: SyntaxModuleUnit) -> SyntaxSourceLocation {
  switch unit.kind {
  case .definition: return unit.definition?.location ?? unit.location
  case .instance: return unit.instance?.location ?? unit.location
  case .assumption: return unit.assumption?.location ?? unit.location
  case .theorem: return unit.theorem?.location ?? unit.location
  case .use: return unit.use?.location ?? unit.location
  case .module: return unit.module?.location ?? unit.location
  default: return unit.location
  }
}

func getRecursiveDeclarations(_ module: SyntaxModule) -> [SyntaxDeclaration] {
  var declarations: [SyntaxDeclaration] = []
  for unit in module.units where unit.kind == .recursive {
    declarations.append(contentsOf: unit.declarations)
  }
  return declarations
}

func getRecursiveNames(_ module: SyntaxModule) -> [String] {
  getRecursiveDeclarations(module).map(\.name)
}

private var functionConstructions: [ObjectIdentifier: SyntaxExpression] = [:]

func getFunctionConstruction(_ definition: SyntaxDefinition) -> SyntaxExpression {
  let key = ObjectIdentifier(definition)
  if let known = functionConstructions[key] { return known }
  let construction = SyntaxExpression(kind: .functionConstruction, location: definition.location)
  construction.bounds = definition.bounds
  construction.body = definition.body
  construction.definition = definition
  functionConstructions[key] = construction
  return construction
}

func getOpDefBody(_ definition: SyntaxDefinition) -> SyntaxExpression {
  definition.kind == .function ? getFunctionConstruction(definition) : definition.body
}

func isRecursiveConstruction(_ expression: SyntaxExpression) -> Bool {
  expression.definition?.isSelfReferential == true
}

func hasSameSetAsPrevious(_ bounds: [SyntaxBound], _ index: Int) -> Bool {
  index > 0 && bounds[index - 1].set === bounds[index].set
}

func getDefinitionExpressions(_ definition: SyntaxDefinition) -> [SyntaxExpression] {
  definition.kind == .function
    ? definition.bounds.map(\.set) + [definition.body] : [definition.body]
}

func forEachDefinitionExpression(
  _ definition: SyntaxDefinition, _ visit: (SyntaxExpression) -> Void
) {
  if definition.kind == .function {
    for bound in definition.bounds { visit(bound.set) }
  }
  visit(definition.body)
}

func forEachChild(_ expression: SyntaxExpression, _ visit: (SyntaxExpression) -> Void) {
  switch expression.kind {
  case .number, .decimal, .string, .identifier, .operatorReference, .exceptAt:
    return
  case .apply, .bracket:
    for arg in expression.args { visit(arg) }
  case .lambda, .unboundedQuantifier, .label:
    if let body = expression.body { visit(body) }
  case .enabledVariable:
    if let substitution = expression.substitution { visit(substitution) }
  case .and, .or:
    for operand in expression.operands { visit(operand) }
  case .prime, .unchanged, .enabled, .always, .eventually, .selection:
    if let inner = expression.expression { visit(inner) }
  case .ifThenElse:
    if let condition = expression.condition { visit(condition) }
    if let consequent = expression.consequent { visit(consequent) }
    if let alternative = expression.alternative { visit(alternative) }
  case .caseOf:
    for arm in expression.arms {
      visit(arm.condition)
      visit(arm.body)
    }
    if let other = expression.other { visit(other) }
  case .letIn:
    for definition in expression.definitions {
      forEachDefinitionExpression(definition, visit)
    }
    if let body = expression.body { visit(body) }
  case .forall, .exists, .functionConstruction:
    for bound in expression.bounds { visit(bound.set) }
    if let body = expression.body { visit(body) }
  case .choose:
    if let set = expression.set { visit(set) }
    if let body = expression.body { visit(body) }
  case .setEnumeration, .tuple:
    for element in expression.elements { visit(element) }
  case .setFilter:
    if let bound = expression.bound {
      visit(bound.set)
    }
    if let predicate = expression.predicate { visit(predicate) }
  case .setMap:
    if let inner = expression.expression { visit(inner) }
    for bound in expression.bounds { visit(bound.set) }
  case .functionSet:
    if let domain = expression.domain { visit(domain) }
    if let range = expression.range { visit(range) }
  case .record, .recordSet:
    for field in expression.fields { visit(field.value) }
  case .except:
    if let function = expression.function { visit(function) }
    for update in expression.updates {
      for step in update.path where step.kind == .index {
        for arg in step.args { visit(arg) }
      }
      visit(update.value)
    }
  case .functionApplication:
    if let function = expression.function { visit(function) }
    for arg in expression.args { visit(arg) }
  case .fieldAccess:
    if let record = expression.record { visit(record) }
  case .product:
    for factor in expression.factors { visit(factor) }
  case .boxAction, .angleAction:
    if let action = expression.action { visit(action) }
    if let sub = expression.`subscript` { visit(sub) }
  case .weakFairness, .strongFairness:
    if let sub = expression.`subscript` { visit(sub) }
    if let action = expression.action { visit(action) }
  case .subexpression:
    for selector in expression.selectors {
      for arg in selector.args { visit(arg) }
    }
  }
}

func someChild(_ expression: SyntaxExpression, _ predicate: (SyntaxExpression) -> Bool) -> Bool {
  switch expression.kind {
  case .number, .decimal, .string, .identifier, .operatorReference, .exceptAt:
    return false
  case .apply, .bracket:
    return expression.args.contains(where: predicate)
  case .lambda, .unboundedQuantifier, .label:
    return expression.body.map(predicate) ?? false
  case .enabledVariable:
    return expression.substitution.map(predicate) ?? false
  case .and, .or:
    return expression.operands.contains(where: predicate)
  case .prime, .unchanged, .enabled, .always, .eventually, .selection:
    return expression.expression.map(predicate) ?? false
  case .ifThenElse:
    return (expression.condition.map(predicate) ?? false)
      || (expression.consequent.map(predicate) ?? false)
      || (expression.alternative.map(predicate) ?? false)
  case .caseOf:
    for arm in expression.arms {
      if predicate(arm.condition) || predicate(arm.body) { return true }
    }
    return expression.other.map(predicate) ?? false
  case .letIn:
    for definition in expression.definitions {
      if definition.kind == .function {
        for bound in definition.bounds where predicate(bound.set) { return true }
      }
      if predicate(definition.body) { return true }
    }
    return expression.body.map(predicate) ?? false
  case .forall, .exists, .functionConstruction:
    for bound in expression.bounds where predicate(bound.set) { return true }
    return expression.body.map(predicate) ?? false
  case .choose:
    return (expression.set.map(predicate) ?? false) || (expression.body.map(predicate) ?? false)
  case .setEnumeration, .tuple:
    return expression.elements.contains(where: predicate)
  case .setFilter:
    return (expression.bound.map { predicate($0.set) } ?? false)
      || (expression.predicate.map(predicate) ?? false)
  case .setMap:
    if expression.expression.map(predicate) ?? false { return true }
    return expression.bounds.contains { predicate($0.set) }
  case .functionSet:
    return (expression.domain.map(predicate) ?? false)
      || (expression.range.map(predicate) ?? false)
  case .record, .recordSet:
    return expression.fields.contains { predicate($0.value) }
  case .except:
    if expression.function.map(predicate) ?? false { return true }
    for update in expression.updates {
      for step in update.path where step.kind == .index {
        if step.args.contains(where: predicate) { return true }
      }
      if predicate(update.value) { return true }
    }
    return false
  case .functionApplication:
    if expression.function.map(predicate) ?? false { return true }
    return expression.args.contains(where: predicate)
  case .fieldAccess:
    return expression.record.map(predicate) ?? false
  case .product:
    return expression.factors.contains(where: predicate)
  case .boxAction, .angleAction:
    return (expression.action.map(predicate) ?? false)
      || (expression.`subscript`.map(predicate) ?? false)
  case .weakFairness, .strongFairness:
    return (expression.`subscript`.map(predicate) ?? false)
      || (expression.action.map(predicate) ?? false)
  case .subexpression:
    for selector in expression.selectors where selector.args.contains(where: predicate) {
      return true
    }
    return false
  }
}

func getChildren(_ expression: SyntaxExpression) -> [SyntaxExpression] {
  switch expression.kind {
  case .number, .decimal, .string, .identifier, .operatorReference, .exceptAt:
    return []
  case .apply, .bracket:
    return expression.args
  case .lambda:
    return expression.body.map { [$0] } ?? []
  case .enabledVariable:
    return expression.substitution.map { [$0] } ?? []
  case .and, .or:
    return expression.operands
  case .prime, .unchanged, .enabled, .always, .eventually:
    return expression.expression.map { [$0] } ?? []
  case .ifThenElse:
    return [expression.condition, expression.consequent, expression.alternative].compactMap { $0 }
  case .caseOf:
    var result = expression.arms.flatMap { [$0.condition, $0.body] }
    if let other = expression.other { result.append(other) }
    return result
  case .letIn:
    return expression.definitions.flatMap(getDefinitionExpressions) + (expression.body.map { [$0] } ?? [])
  case .forall, .exists:
    return expression.bounds.map(\.set) + (expression.body.map { [$0] } ?? [])
  case .unboundedQuantifier:
    return expression.body.map { [$0] } ?? []
  case .choose:
    return (expression.set.map { [$0] } ?? []) + (expression.body.map { [$0] } ?? [])
  case .setEnumeration, .tuple:
    return expression.elements
  case .setFilter:
    return (expression.bound.map { [$0.set] } ?? []) + (expression.predicate.map { [$0] } ?? [])
  case .setMap:
    return (expression.expression.map { [$0] } ?? []) + expression.bounds.map(\.set)
  case .functionConstruction:
    return expression.bounds.map(\.set) + (expression.body.map { [$0] } ?? [])
  case .functionSet:
    return [expression.domain, expression.range].compactMap { $0 }
  case .record, .recordSet:
    return expression.fields.map(\.value)
  case .except:
    var result: [SyntaxExpression] = []
    if let function = expression.function { result.append(function) }
    for update in expression.updates {
      for step in update.path where step.kind == .index {
        result.append(contentsOf: step.args)
      }
      result.append(update.value)
    }
    return result
  case .functionApplication:
    return (expression.function.map { [$0] } ?? []) + expression.args
  case .fieldAccess:
    return expression.record.map { [$0] } ?? []
  case .product:
    return expression.factors
  case .boxAction, .angleAction:
    return [expression.action, expression.`subscript`].compactMap { $0 }
  case .weakFairness, .strongFairness:
    return [expression.`subscript`, expression.action].compactMap { $0 }
  case .label:
    return expression.body.map { [$0] } ?? []
  case .subexpression:
    return expression.selectors.flatMap(\.args)
  case .selection:
    return expression.expression.map { [$0] } ?? []
  }
}

func getReferencedName(_ expression: SyntaxExpression) -> String? {
  if expression.kind == .identifier { return expression.name }
  if expression.kind == .apply || expression.kind == .operatorReference {
    return expression.operatorName
  }
  return nil
}

func isLocallyResolved(_ expression: SyntaxExpression) -> Bool {
  (expression.kind == .identifier || expression.kind == .apply)
    && expression.resolution?.kind == "Local"
}

func getArgumentName(_ index: Int) -> String { "#\(index)" }

func getExceptAtExpression(
  _ expression: SyntaxExpression, _ position: Int
) -> SyntaxExpression {
  var base: SyntaxExpression
  if position == 0 {
    base = expression.function!
  } else {
    let previous = SyntaxExpression(kind: .except, location: expression.location)
    previous.function = expression.function
    previous.updates = Array(expression.updates[0..<position])
    base = previous
  }
  for index in expression.updates[position].path.indices {
    let step = expression.updates[position].path[index]
    if step.kind == .field {
      let access = SyntaxExpression(kind: .fieldAccess, location: expression.location)
      access.record = base
      access.field = step.name
      base = access
    } else {
      let application = SyntaxExpression(kind: .functionApplication, location: expression.location)
      application.function = base
      application.args = step.args
      base = application
    }
  }
  return base
}

let syntaxAssumeProveOperator = "$AssumeProve"
let syntaxNewDeclaration = "$New"

func getAssumeProveExpression(_ assumeProve: SyntaxAssumeProve) -> SyntaxExpression {
  let assumptions = assumeProve.assumptions
  let declarationIndex = assumptions.firstIndex {
    if case .newSymbol = $0 { return true }
    return false
  }
  let clauses: [SyntaxAssumeProveItem]
  if let declarationIndex {
    clauses = Array(assumptions[0...declarationIndex])
  } else {
    clauses = assumptions + [.expression(assumeProve.conclusion)]
  }
  let result = SyntaxExpression(kind: .apply, location: assumeProve.location)
  result.operatorName = syntaxAssumeProveOperator
  result.args = clauses.map { clause in
    switch clause {
    case .newSymbol(let symbol):
      let identifier = SyntaxExpression(kind: .identifier, location: symbol.location)
      identifier.name = syntaxNewDeclaration
      return identifier
    case .assumeProve(let inner):
      if let label = inner.label {
        let labeled = SyntaxExpression(kind: .label, location: label.location)
        labeled.name = label.name
        labeled.params = []
        labeled.body = getAssumeProveExpression(inner)
        return labeled
      }
      return getAssumeProveExpression(inner)
    case .expression(let expression):
      return expression
    }
  }
  return result
}

func isAssumeProve(_ expression: SyntaxExpression) -> Bool {
  expression.kind == .apply && expression.operatorName == syntaxAssumeProveOperator
}

func getAssumeProveBody(_ body: SyntaxExpression) -> SyntaxExpression? {
  if body.kind == .letIn { return body.body.flatMap(getAssumeProveBody) }
  return isAssumeProve(body) ? body : nil
}

func isNewDeclaration(_ expression: SyntaxExpression?) -> Bool {
  guard let expression else { return false }
  return expression.kind == .identifier && expression.name == syntaxNewDeclaration
}
