import Foundation

// MARK: - Source locations

protocol PositionTable {
  var module: String { get }
  var lines: [Int32] { get }
  var columns: [Int32] { get }
  var endColumns: [Int32] { get }
  func getLine(_ index: Int) -> Int
  func getColumn(_ index: Int) -> Int
  func getEndColumn(_ index: Int) -> Int
}

extension PositionTable {
  func getLine(_ index: Int) -> Int { Int(lines[index]) }
  func getColumn(_ index: Int) -> Int { Int(columns[index]) }
  func getEndColumn(_ index: Int) -> Int { Int(endColumns[index]) }
}

final class DeferredPositionTable: PositionTable {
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

protocol SourceLocation: AnyObject {
  var line: Int { get }
  var column: Int { get }
  var range: SourceRange? { get }
}

final class Point: SourceLocation {
  let line: Int
  let column: Int
  let range: SourceRange?

  init(line: Int, column: Int, range: SourceRange? = nil) {
    self.line = line
    self.column = column
    self.range = range
  }
}

struct SourceRange {
  var module: String
  var start: SourceLocation
  var end: SourceLocation
}

final class TokenLocation: SourceLocation {
  let line: Int
  let column: Int
  let table: PositionTable
  private(set) var startToken: Int
  private(set) var endToken: Int

  init(
    line: Int, column: Int, table: PositionTable, startToken: Int = -1,
    endToken: Int = -1
  ) {
    self.line = line
    self.column = column
    self.table = table
    self.startToken = startToken
    self.endToken = endToken
  }

  var range: SourceRange? {
    guard endToken >= 0 else { return nil }
    return SourceRange(
      module: table.module,
      start: Point(
        line: table.getLine(startToken), column: table.getColumn(startToken)),
      end: Point(
        line: table.getLine(endToken), column: table.getEndColumn(endToken)))
  }

  func setRange(_ startToken: Int, _ endToken: Int) {
    self.startToken = startToken
    self.endToken = endToken
  }

}

final class TokenRange {
  let module: String
  let table: PositionTable
  let startToken: Int
  let endToken: Int

  init(module: String, table: PositionTable, startToken: Int, endToken: Int) {
    self.module = module
    self.table = table
    self.startToken = startToken
    self.endToken = endToken
  }

  var start: SourceLocation {
    Point(
      line: table.getLine(startToken), column: table.getColumn(startToken))
  }

  var end: SourceLocation {
    Point(
      line: table.getLine(endToken), column: table.getEndColumn(endToken))
  }

  var sourceRange: SourceRange {
    SourceRange(module: module, start: start, end: end)
  }
}

func withRangeStart(_ range: SourceRange, _ start: SourceLocation) -> SourceRange {
  SourceRange(module: range.module, start: start, end: range.end)
}

func withRangeEnd(_ range: SourceRange, _ end: SourceLocation) -> SourceRange {
  SourceRange(module: range.module, start: range.start, end: end)
}

// MARK: - Shared small types

struct LocalResolution {
  var kind = "Local"
  var isSelf: Bool? = nil
  var isSubstitute: Bool? = nil
  var isDefinition: Bool? = nil
}

struct OperatorParam {
  var name: String
  var arity: Int
  var location: SourceLocation? = nil
}

struct Declaration {
  var name: String
  var arity: Int
  var location: SourceLocation
}

final class Assumption {
  var name: String?
  var expression: Expression
  var isAxiom: Bool
  var location: SourceLocation

  init(name: String?, expression: Expression, isAxiom: Bool, location: SourceLocation) {
    self.name = name
    self.expression = expression
    self.isAxiom = isAxiom
    self.location = location
  }
}

struct InstanceSubstitution {
  var name: String
  var nameRange: SourceRange
  var expression: Expression
}

struct CaseArm {
  var condition: Expression
  var body: Expression
  var range: SourceRange? = nil
}

struct RecordField {
  var name: String
  var value: Expression
  var location: SourceLocation
}

enum ExceptPathStepKind {
  case field
  case index
}

struct ExceptPathStep {
  var kind: ExceptPathStepKind
  var name: String? = nil
  var args: [Expression] = []
  var tupleRange: SourceRange? = nil
}

struct ExceptUpdate {
  var path: [ExceptPathStep]
  var value: Expression
  var range: SourceRange
}

enum BoundPatternKind {
  case name
  case tuple
}

struct BoundPattern {
  var kind: BoundPatternKind
  var name: String? = nil
  var names: [String] = []
  var ranges: [SourceRange]? = nil
}

struct Bound {
  var pattern: BoundPattern
  var set: Expression
}

enum SelectorKind {
  case name
  case operand
  case bound
  case at
  case colon
}

enum SelectorOperand {
  case number(Int)
  case openTuple
  case closeTuple
}

struct Selector {
  var kind: SelectorKind
  var name: String? = nil
  var args: [Expression] = []
  var operand: SelectorOperand? = nil
}

enum Quantifier {
  case forall
  case exists
}

enum SymbolLevel: String {
  case constant = "Constant"
  case variable = "Variable"
  case state = "State"
  case action = "Action"
  case temporal = "Temporal"
}

struct DefEntryError {
  var location: SanyLocation
  var message: String
}

// MARK: - Expressions

enum ExpressionKind {
  case number, decimal, string, identifier, apply, operatorReference, lambda
  case and, or, prime, unchanged, enabled, ifThenElse, caseOf, letIn
  case forall, exists, unboundedQuantifier, choose, setEnumeration, setFilter, setMap
  case tuple, functionConstruction, functionSet, record, recordSet, except, exceptAt
  case enabledVariable, functionApplication, bracket, fieldAccess, product
  case always, eventually, boxAction, angleAction, weakFairness, strongFairness
  case label, subexpression, selection
}

final class Expression {
  var kind: ExpressionKind
  var location: SourceLocation

  // Number / String / Decimal
  var value: Double = 0
  var stringValue: String? = nil
  var text: String? = nil

  // Identifier / Apply / OperatorReference / Label
  var name: String? = nil
  var spelling: String? = nil
  var selectorRanges: [SourceRange]? = nil
  var resolution: LocalResolution? = nil
  var writtenKey: String? = nil
  var operatorName: String? = nil
  var operatorRange: SourceRange? = nil
  var args: [Expression] = []
  var argumentCounts: [Int]? = nil
  var argumentsRange: SourceRange? = nil
  var argumentRanges: [SourceRange?]? = nil
  var hasSubstitutedOperator: Bool? = nil

  // Lambda / Label
  var params: [String] = []
  var paramRanges: [SourceRange]? = nil
  var head: SourceRange? = nil
  var body: Expression? = nil

  // And / Or
  var operands: [Expression] = []
  var isBulleted: Bool? = nil
  var prefixEnds: [SourceLocation]? = nil

  // Unary expression wrappers
  var expression: Expression? = nil

  // If
  var condition: Expression? = nil
  var consequent: Expression? = nil
  var alternative: Expression? = nil

  // Case
  var arms: [CaseArm] = []
  var other: Expression? = nil
  var otherRange: SourceRange? = nil

  // Let
  var definitions: [Definition] = []
  var instances: [Instance]? = nil
  var recursive: [Declaration]? = nil

  // Quantifiers / Choose / SetFilter / SetMap / FunctionConstruction
  var bounds: [Bound] = []
  var quantifier: Quantifier? = nil
  var names: [String]? = nil
  var nameRanges: [SourceRange]? = nil
  var isTemporal: Bool? = nil
  var pattern: BoundPattern? = nil
  var set: Expression? = nil
  var bound: Bound? = nil
  var predicate: Expression? = nil
  var definition: Definition? = nil

  // Enumeration / Tuple / Product
  var elements: [Expression] = []
  var factors: [Expression] = []

  // FunctionSet
  var domain: Expression? = nil
  var range: Expression? = nil

  // Record / RecordSet
  var fields: [RecordField] = []

  // Except
  var function: Expression? = nil
  var updates: [ExceptUpdate] = []

  // EnabledVariable / FieldAccess / Selection
  var substitution: Expression? = nil
  var record: Expression? = nil
  var field: String? = nil

  // Actions / Fairness
  var action: Expression? = nil
  var `subscript`: Expression? = nil
  var isEnabled: Expression? = nil

  // Subexpression
  var selectors: [Selector] = []

  init(kind: ExpressionKind, location: SourceLocation) {
    self.kind = kind
    self.location = location
  }

  deinit {
    guard hasChildren else { return }
    var queue = AstDrainQueue()
    detachChildren(into: &queue)
    queue.drain(location)
  }

  fileprivate var hasChildren: Bool {
    !args.isEmpty || body != nil || !operands.isEmpty || expression != nil
      || condition != nil || consequent != nil || alternative != nil
      || !arms.isEmpty || other != nil || !definitions.isEmpty
      || !(instances?.isEmpty ?? true) || !bounds.isEmpty || set != nil
      || bound != nil || predicate != nil || definition != nil
      || !elements.isEmpty || !factors.isEmpty || domain != nil || range != nil
      || !fields.isEmpty || function != nil || !updates.isEmpty
      || substitution != nil || record != nil || action != nil
      || `subscript` != nil || isEnabled != nil || !selectors.isEmpty
  }

  fileprivate func detachChildren(into queue: inout AstDrainQueue) {
    if !args.isEmpty {
      let items = args
      args = []
      for item in items { queue.pushExpression(item) }
    }
    if let item = body {
      body = nil
      queue.pushExpression(item)
    }
    if !operands.isEmpty {
      let items = operands
      operands = []
      for item in items { queue.pushExpression(item) }
    }
    if let item = expression {
      expression = nil
      queue.pushExpression(item)
    }
    if let item = condition {
      condition = nil
      queue.pushExpression(item)
    }
    if let item = consequent {
      consequent = nil
      queue.pushExpression(item)
    }
    if let item = alternative {
      alternative = nil
      queue.pushExpression(item)
    }
    if !arms.isEmpty {
      let items = arms
      arms = []
      for arm in items {
        queue.pushExpression(arm.condition)
        queue.pushExpression(arm.body)
      }
    }
    if let item = other {
      other = nil
      queue.pushExpression(item)
    }
    if !definitions.isEmpty {
      let items = definitions
      definitions = []
      queue.definitions.append(contentsOf: items)
    }
    if let items = instances {
      instances = nil
      if !items.isEmpty { queue.instances.append(contentsOf: items) }
    }
    if !bounds.isEmpty {
      let items = bounds
      bounds = []
      for item in items { queue.pushExpression(item.set) }
    }
    if let item = set {
      set = nil
      queue.pushExpression(item)
    }
    if let item = bound {
      bound = nil
      queue.pushExpression(item.set)
    }
    if let item = predicate {
      predicate = nil
      queue.pushExpression(item)
    }
    if let item = definition {
      definition = nil
      queue.definitions.append(item)
    }
    if !elements.isEmpty {
      let items = elements
      elements = []
      for item in items { queue.pushExpression(item) }
    }
    if !factors.isEmpty {
      let items = factors
      factors = []
      for item in items { queue.pushExpression(item) }
    }
    if let item = domain {
      domain = nil
      queue.pushExpression(item)
    }
    if let item = range {
      range = nil
      queue.pushExpression(item)
    }
    if !fields.isEmpty {
      let items = fields
      fields = []
      for item in items { queue.pushExpression(item.value) }
    }
    if let item = function {
      function = nil
      queue.pushExpression(item)
    }
    if !updates.isEmpty {
      let items = updates
      updates = []
      for update in items {
        for step in update.path {
          for arg in step.args { queue.pushExpression(arg) }
        }
        queue.pushExpression(update.value)
      }
    }
    if let item = substitution {
      substitution = nil
      queue.pushExpression(item)
    }
    if let item = record {
      record = nil
      queue.pushExpression(item)
    }
    if let item = action {
      action = nil
      queue.pushExpression(item)
    }
    if let item = `subscript` {
      `subscript` = nil
      queue.pushExpression(item)
    }
    if let item = isEnabled {
      isEnabled = nil
      queue.pushExpression(item)
    }
    if !selectors.isEmpty {
      let items = selectors
      selectors = []
      for selector in items {
        for arg in selector.args { queue.pushExpression(arg) }
      }
    }
  }

  /// `{ ...expression }`
  func copy(location: SourceLocation? = nil) -> Expression {
    let copy = Expression(kind: kind, location: location ?? self.location)
    copy.value = value
    copy.stringValue = stringValue
    copy.text = text
    copy.name = name
    copy.spelling = spelling
    copy.selectorRanges = selectorRanges
    copy.resolution = resolution
    copy.writtenKey = writtenKey
    copy.operatorName = operatorName
    copy.operatorRange = operatorRange
    copy.args = args
    copy.argumentCounts = argumentCounts
    copy.argumentsRange = argumentsRange
    copy.argumentRanges = argumentRanges
    copy.hasSubstitutedOperator = hasSubstitutedOperator
    copy.params = params
    copy.paramRanges = paramRanges
    copy.head = head
    copy.body = body
    copy.operands = operands
    copy.isBulleted = isBulleted
    copy.prefixEnds = prefixEnds
    copy.expression = expression
    copy.condition = condition
    copy.consequent = consequent
    copy.alternative = alternative
    copy.arms = arms
    copy.other = other
    copy.otherRange = otherRange
    copy.definitions = definitions
    copy.instances = instances
    copy.recursive = recursive
    copy.bounds = bounds
    copy.quantifier = quantifier
    copy.names = names
    copy.nameRanges = nameRanges
    copy.isTemporal = isTemporal
    copy.pattern = pattern
    copy.set = set
    copy.bound = bound
    copy.predicate = predicate
    copy.definition = definition
    copy.elements = elements
    copy.factors = factors
    copy.domain = domain
    copy.range = range
    copy.fields = fields
    copy.function = function
    copy.updates = updates
    copy.substitution = substitution
    copy.record = record
    copy.field = field
    copy.action = action
    copy.`subscript` = `subscript`
    copy.isEnabled = isEnabled
    copy.selectors = selectors
    return copy
  }
}

// MARK: - Definitions, instances and modules

enum DefinitionKind {
  case operatorDef
  case function
}

final class Definition {
  var kind: DefinitionKind
  var name: String
  var sourceName: String? = nil
  var params: [OperatorParam] = []
  var body: Expression
  var bodyRange: SourceRange? = nil
  var head: SourceRange? = nil
  var isLocal: Bool
  var isRecursive: Bool
  var location: SourceLocation
  var theoremRange: SourceRange? = nil

  // Function definitions
  var bounds: [Bound] = []
  var isSelfReferential: Bool? = nil

  // Theorem / Let substitute / Standard alias variants
  var statement: AssumeProve? = nil
  var isLetSubstitute: Bool? = nil
  var standardDefinition: Definition? = nil

  init(
    kind: DefinitionKind, name: String, body: Expression, isLocal: Bool,
    isRecursive: Bool, location: SourceLocation
  ) {
    self.kind = kind
    self.name = name
    self.body = body
    self.isLocal = isLocal
    self.isRecursive = isRecursive
    self.location = location
  }

  deinit {
    guard hasChildren else { return }
    var queue = AstDrainQueue()
    detachChildren(into: &queue, placeholder: queue.getPlaceholder(location))
    queue.drain(location)
  }

  fileprivate var hasChildren: Bool {
    body.hasChildren || !bounds.isEmpty || statement != nil || standardDefinition != nil
  }

  fileprivate func detachChildren(into queue: inout AstDrainQueue, placeholder: Expression) {
    let oldBody = body
    body = placeholder
    queue.pushExpression(oldBody)
    if !bounds.isEmpty {
      let items = bounds
      bounds = []
      for item in items { queue.pushExpression(item.set) }
    }
    if let item = statement {
      statement = nil
      queue.assumeProves.append(item)
    }
    if let item = standardDefinition {
      standardDefinition = nil
      queue.definitions.append(item)
    }
  }
}

final class Instance {
  var name: String?
  var params: [OperatorParam] = []
  var module: String
  var substitutions: [InstanceSubstitution] = []
  var isLocal: Bool
  var location: SourceLocation
  var instanceRange: SourceRange
  var definitionRange: SourceRange? = nil
  var head: SourceRange? = nil

  init(
    name: String?, params: [OperatorParam], module: String,
    substitutions: [InstanceSubstitution], isLocal: Bool,
    location: SourceLocation, instanceRange: SourceRange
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

final class NewSymbol {
  var name: String
  var arity: Int
  var level: SymbolLevel
  var set: Expression?
  var nameRange: SourceRange? = nil
  var location: SourceLocation

  init(
    name: String, arity: Int, level: SymbolLevel, set: Expression?,
    nameRange: SourceRange? = nil, location: SourceLocation
  ) {
    self.name = name
    self.arity = arity
    self.level = level
    self.set = set
    self.nameRange = nameRange
    self.location = location
  }
}

struct AssumeProveLabel {
  var name: String
  var location: SourceLocation
}

enum AssumeProveItem {
  case expression(Expression)
  case newSymbol(NewSymbol)
  case assumeProve(AssumeProve)
}

final class AssumeProve {
  var label: AssumeProveLabel? = nil
  var isBoxed: Bool? = nil
  var isProveBoxed: Bool? = nil
  var assumptions: [AssumeProveItem] = []
  var conclusion: Expression
  var location: SourceLocation

  init(
    label: AssumeProveLabel? = nil, isBoxed: Bool? = nil, isProveBoxed: Bool? = nil,
    assumptions: [AssumeProveItem], conclusion: Expression,
    location: SourceLocation
  ) {
    self.label = label
    self.isBoxed = isBoxed
    self.isProveBoxed = isProveBoxed
    self.assumptions = assumptions
    self.conclusion = conclusion
    self.location = location
  }

  deinit {
    guard hasChildren else { return }
    var queue = AstDrainQueue()
    detachChildren(into: &queue, placeholder: queue.getPlaceholder(location))
    queue.drain(location)
  }

  fileprivate var hasChildren: Bool {
    !assumptions.isEmpty || conclusion.hasChildren
  }

  fileprivate func detachChildren(into queue: inout AstDrainQueue, placeholder: Expression) {
    let oldConclusion = conclusion
    conclusion = placeholder
    queue.pushExpression(oldConclusion)
    if !assumptions.isEmpty {
      let items = assumptions
      assumptions = []
      for item in items {
        switch item {
        case .expression(let expression):
          queue.pushExpression(expression)
        case .newSymbol(let symbol):
          queue.symbols.append(symbol)
        case .assumeProve(let inner):
          queue.assumeProves.append(inner)
        }
      }
    }
  }
}

private struct AstDrainQueue {
  var expressions: [Expression] = []
  var definitions: [Definition] = []
  var assumeProves: [AssumeProve] = []
  var instances: [Instance] = []
  var symbols: [NewSymbol] = []
  var placeholder: Expression? = nil

  @inline(__always)
  mutating func pushExpression(_ expression: Expression) {
    if expression.hasChildren { expressions.append(expression) }
  }

  mutating func getPlaceholder(_ location: SourceLocation) -> Expression {
    if let placeholder { return placeholder }
    let leaf = Expression(kind: .number, location: location)
    placeholder = leaf
    return leaf
  }

  mutating func drain(_ fallbackLocation: SourceLocation) {
    while !expressions.isEmpty || !definitions.isEmpty || !assumeProves.isEmpty
      || !instances.isEmpty || !symbols.isEmpty
    {
      if var current = expressions.popLast() {
        guard isKnownUniquelyReferenced(&current) else { continue }
        current.detachChildren(into: &self)
      } else if var current = definitions.popLast() {
        guard isKnownUniquelyReferenced(&current) else { continue }
        current.detachChildren(into: &self, placeholder: getPlaceholder(fallbackLocation))
      } else if var current = assumeProves.popLast() {
        guard isKnownUniquelyReferenced(&current) else { continue }
        current.detachChildren(into: &self, placeholder: getPlaceholder(fallbackLocation))
      } else if var current = instances.popLast() {
        guard isKnownUniquelyReferenced(&current) else { continue }
        let substitutions = current.substitutions
        current.substitutions = []
        for substitution in substitutions {
          pushExpression(substitution.expression)
        }
      } else if var current = symbols.popLast() {
        guard isKnownUniquelyReferenced(&current) else { continue }
        if let set = current.set {
          current.set = nil
          pushExpression(set)
        }
      }
    }
  }
}

enum Fact {
  case expression(Expression)
  case moduleFact(name: String, location: SourceLocation)
}

enum UseKind {
  case use
  case hide
}

final class UseOrHide {
  var kind: UseKind
  var isOnly: Bool
  var facts: [Fact]
  var defs: [Fact]
  var defErrors: [Int: [DefEntryError]]? = nil
  var keyword: SourceRange
  var location: SourceLocation

  init(
    kind: UseKind, isOnly: Bool, facts: [Fact], defs: [Fact],
    keyword: SourceRange, location: SourceLocation
  ) {
    self.kind = kind
    self.isOnly = isOnly
    self.facts = facts
    self.defs = defs
    self.keyword = keyword
    self.location = location
  }
}

enum ProofKind {
  case obvious, omitted, by, steps
}

final class Proof {
  var kind: ProofKind
  var location: SourceLocation
  var keyword: SourceRange? = nil
  var isOnly: Bool = false
  var facts: [Fact] = []
  var defs: [Fact] = []
  var defErrors: [Int: [DefEntryError]]? = nil
  var level: Int = 0
  var steps: [ProofStep] = []

  init(kind: ProofKind, location: SourceLocation) {
    self.kind = kind
    self.location = location
  }
}

enum DefineItem {
  case definition(Definition)
  case instance(Instance)
}

typealias AssertStatement = TheoremStatement

enum StepBodyKind {
  case useOrHide, instance, define, have, take, witness, pick, caseOf, assertion, qed
}

final class StepBody {
  var kind: StepBodyKind
  var useOrHide: UseOrHide? = nil
  var instance: Instance? = nil
  var definitions: [DefineItem] = []
  var expression: Expression? = nil
  var names: [String] = []
  var nameRanges: [SourceRange]? = nil
  var bounds: [Bound] = []
  var expressions: [Expression] = []
  var body: Expression? = nil
  var isSuffices: Bool = false
  var statement: AssertStatement? = nil

  init(kind: StepBodyKind) {
    self.kind = kind
  }
}

final class ProofStep {
  var name: String?
  var token: String
  var body: StepBody
  var head: SourceRange
  var statement: SourceRange
  var proof: Proof?
  var location: SourceLocation

  init(
    name: String?, token: String, body: StepBody, head: SourceRange,
    statement: SourceRange, proof: Proof?, location: SourceLocation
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

enum TheoremStatement {
  case expression(Expression)
  case assumeProve(AssumeProve)
}

final class Theorem {
  var name: String?
  var statement: TheoremStatement
  var proof: Proof?
  var location: SourceLocation

  init(
    name: String?, statement: TheoremStatement, proof: Proof?,
    location: SourceLocation
  ) {
    self.name = name
    self.statement = statement
    self.proof = proof
    self.location = location
  }
}

enum ModuleUnitKind {
  case constants, variables, recursive, definition, instance, assumption, theorem, use, module
}

final class ModuleUnit {
  var kind: ModuleUnitKind
  var declarations: [Declaration] = []
  var definition: Definition? = nil
  var instance: Instance? = nil
  var assumption: Assumption? = nil
  var theorem: Theorem? = nil
  var use: UseOrHide? = nil
  var module: Module? = nil
  var location: SourceLocation

  init(kind: ModuleUnitKind, location: SourceLocation) {
    self.kind = kind
    self.location = location
  }
}

final class Module {
  var name: String
  var modules: [Module] = []
  var extends: [String] = []
  var extendsRanges: [SourceRange] = []
  var constants: [Declaration] = []
  var variables: [Declaration] = []
  var definitions: [Definition] = []
  var instances: [Instance] = []
  var assumptions: [Assumption] = []
  var location: SourceLocation
  var theorems: [Theorem] = []
  var uses: [UseOrHide] = []
  var units: [ModuleUnit] = []
  var hasRecursiveLet = false
  var recordFields: [String] = []

  init(name: String, location: SourceLocation) {
    self.name = name
    self.location = location
  }
}

// MARK: - Helpers

func getModuleUnitLocation(_ unit: ModuleUnit) -> SourceLocation {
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

func getRecursiveDeclarations(_ module: Module) -> [Declaration] {
  var declarations: [Declaration] = []
  for unit in module.units where unit.kind == .recursive {
    declarations.append(contentsOf: unit.declarations)
  }
  return declarations
}

func getRecursiveNames(_ module: Module) -> [String] {
  getRecursiveDeclarations(module).map(\.name)
}

nonisolated(unsafe) private let functionConstructions = WeakMap<Definition, Expression>()

func getFunctionConstruction(_ definition: Definition) -> Expression {
  if let known = functionConstructions.get(definition) { return known }
  let construction = Expression(kind: .functionConstruction, location: definition.location)
  construction.bounds = definition.bounds
  construction.body = definition.body
  construction.definition = definition
  functionConstructions.set(definition, construction)
  return construction
}

func getOpDefBody(_ definition: Definition) -> Expression {
  definition.kind == .function ? getFunctionConstruction(definition) : definition.body
}

func isRecursiveConstruction(_ expression: Expression) -> Bool {
  expression.definition?.isSelfReferential == true
}

func hasSameSetAsPrevious(_ bounds: [Bound], _ index: Int) -> Bool {
  index > 0 && bounds[index - 1].set === bounds[index].set
}

func getDefinitionExpressions(_ definition: Definition) -> [Expression] {
  definition.kind == .function
    ? definition.bounds.map(\.set) + [definition.body] : [definition.body]
}

func forEachDefinitionExpression(
  _ definition: Definition, _ visit: (Expression) -> Void
) {
  if definition.kind == .function {
    for bound in definition.bounds { visit(bound.set) }
  }
  visit(definition.body)
}

func forEachChild(_ expression: Expression, _ visit: (Expression) -> Void) {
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

func someChild(_ expression: Expression, _ predicate: (Expression) -> Bool) -> Bool {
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

func getChildren(_ expression: Expression) -> [Expression] {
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
    return expression.definitions.flatMap(getDefinitionExpressions)
      + (expression.body.map { [$0] } ?? [])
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
    var result: [Expression] = []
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

func getReferencedName(_ expression: Expression) -> String? {
  if expression.kind == .identifier { return expression.name }
  if expression.kind == .apply || expression.kind == .operatorReference {
    return expression.operatorName
  }
  return nil
}

func isLocallyResolved(_ expression: Expression) -> Bool {
  (expression.kind == .identifier || expression.kind == .apply)
    && expression.resolution?.kind == "Local"
}

func getArgumentName(_ index: Int) -> String { "#\(index)" }

func getExceptAtExpression(
  _ expression: Expression, _ position: Int
) -> Expression {
  var base: Expression
  if position == 0 {
    base = expression.function!
  } else {
    let previous = Expression(kind: .except, location: expression.location)
    previous.function = expression.function
    previous.updates = Array(expression.updates[0..<position])
    base = previous
  }
  for index in expression.updates[position].path.indices {
    let step = expression.updates[position].path[index]
    if step.kind == .field {
      let access = Expression(kind: .fieldAccess, location: expression.location)
      access.record = base
      access.field = step.name
      base = access
    } else {
      let application = Expression(kind: .functionApplication, location: expression.location)
      application.function = base
      application.args = step.args
      base = application
    }
  }
  return base
}

let assumeProveOperator = "$AssumeProve"
let newDeclaration = "$New"

// Deviation from TLC: TLC never processes the numbers in an ASSUME/PROVE, so a clause selected with arguments, as P(1)!T!1, fails with a NullPointerException.
func getAssumeProveExpression(_ assumeProve: AssumeProve) -> Expression {
  let assumptions = assumeProve.assumptions
  let declarationIndex = assumptions.firstIndex {
    if case .newSymbol = $0 { return true }
    return false
  }
  let clauses: [AssumeProveItem]
  if let declarationIndex {
    clauses = Array(assumptions[0...declarationIndex])
  } else {
    clauses = assumptions + [.expression(assumeProve.conclusion)]
  }
  let result = Expression(kind: .apply, location: assumeProve.location)
  result.operatorName = assumeProveOperator
  result.args = clauses.map { clause in
    switch clause {
    case .newSymbol(let symbol):
      let identifier = Expression(kind: .identifier, location: symbol.location)
      identifier.name = newDeclaration
      return identifier
    case .assumeProve(let inner):
      if let label = inner.label {
        let labeled = Expression(kind: .label, location: label.location)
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

func isAssumeProve(_ expression: Expression) -> Bool {
  expression.kind == .apply && expression.operatorName == assumeProveOperator
}

func getAssumeProveBody(_ body: Expression) -> Expression? {
  if body.kind == .letIn { return body.body.flatMap(getAssumeProveBody) }
  return isAssumeProve(body) ? body : nil
}

func isNewDeclaration(_ expression: Expression?) -> Bool {
  guard let expression else { return false }
  return expression.kind == .identifier && expression.name == newDeclaration
}
