/// tla-ts src/values.ts, lines 1 to 312, and the interfaces of the later parts.

enum ValueKind: UInt8 {
  case modelValue, set, mixedSet, function, interval, infiniteSet, subset, kSubset, functionSet
  case recordSet, productSet, sequenceSet, setOperation, filteredSet, union, lazyFunction,
    `operator`

  /// The name of the kind in tla-ts, such as "SetOperation".
  var name: String {
    let name = String(describing: self)
    return String(name.prefix(1)).uppercased() + name.dropFirst()
  }
}

enum Value {
  case boolean(Bool)
  case number(Int)
  case string(TlaString)
  case object(ObjectValue)

  /// JavaScript's `left === right`.
  @inline(__always) static func === (left: Value, right: Value) -> Bool {
    switch (left, right) {
    case (.object(let left), .object(let right)): return left === right
    case (.number(let left), .number(let right)): return left == right
    case (.string(let left), .string(let right)): return left === right
    case (.boolean(let left), .boolean(let right)): return left == right
    default: return false
    }
  }

  @inline(__always) static func !== (left: Value, right: Value) -> Bool { !(left === right) }

  /// `typeof value === "object" ? value : undefined`.
  @inline(__always) var object: ObjectValue? {
    if case .object(let object) = self { return object }
    return nil
  }

  /// `value.kind` of an object, and nil for a boolean, number or string.
  @inline(__always) var kind: ValueKind? {
    if case .object(let object) = self { return object.kind }
    return nil
  }

  @inline(__always) var isObject: Bool {
    if case .object = self { return true }
    return false
  }

  @inline(__always) var isNumber: Bool {
    if case .number = self { return true }
    return false
  }

  @inline(__always) var isString: Bool {
    if case .string = self { return true }
    return false
  }

  /// Whether `typeof left === typeof right`.
  @inline(__always) func hasSameType(as other: Value) -> Bool {
    switch (self, other) {
    case (.object, .object), (.number, .number), (.string, .string), (.boolean, .boolean):
      return true
    default: return false
    }
  }
}

class ObjectValue {
  let kind: ValueKind
  @exclusivity(unchecked) final var flags: Int32 = 0

  fileprivate init(_ kind: ValueKind) { self.kind = kind }

  @inline(__always) private final func cast<Kind: ObjectValue>(_ type: Kind.Type, _ isKind: Bool)
    -> Kind
  {
    assert(isKind)
    return unsafeDowncast(self, to: type)
  }

  // Each cast is what TypeScript infers after a check of `kind`.
  @inline(__always) final var asModelValue: ModelValue {
    cast(ModelValue.self, kind == .modelValue)
  }
  @inline(__always) final var asSet: SetValue { cast(SetValue.self, kind == .set) }
  @inline(__always) final var asMixedSet: MixedSetValue {
    cast(MixedSetValue.self, kind == .mixedSet)
  }
  @inline(__always) final var asFunction: FunctionValue {
    cast(FunctionValue.self, kind == .function)
  }
  @inline(__always) final var asInterval: IntervalValue {
    cast(IntervalValue.self, kind == .interval)
  }
  @inline(__always) final var asInfiniteSet: InfiniteSetValue {
    cast(InfiniteSetValue.self, kind == .infiniteSet)
  }
  @inline(__always) final var asSubset: SubsetValue { cast(SubsetValue.self, kind == .subset) }
  @inline(__always) final var asKSubset: KSubsetValue { cast(KSubsetValue.self, kind == .kSubset) }
  @inline(__always) final var asFunctionSet: FunctionSetValue {
    cast(FunctionSetValue.self, kind == .functionSet)
  }
  @inline(__always) final var asRecordSet: RecordSetValue {
    cast(RecordSetValue.self, kind == .recordSet)
  }
  @inline(__always) final var asProductSet: ProductSetValue {
    cast(ProductSetValue.self, kind == .productSet)
  }
  @inline(__always) final var asSequenceSet: SequenceSetValue {
    cast(SequenceSetValue.self, kind == .sequenceSet)
  }
  @inline(__always) final var asSetOperation: SetOperationValue {
    cast(SetOperationValue.self, kind == .setOperation)
  }
  @inline(__always) final var asFilteredSet: FilteredSetValue {
    cast(FilteredSetValue.self, kind == .filteredSet)
  }
  @inline(__always) final var asUnion: UnionValue { cast(UnionValue.self, kind == .union) }
  @inline(__always) final var asLazyFunction: LazyFunctionValue {
    cast(LazyFunctionValue.self, kind == .lazyFunction)
  }
  @inline(__always) final var asOperator: OperatorValue {
    cast(OperatorValue.self, kind == .operator)
  }
  /// `value.elements` of SetValue | MixedSetValue.
  @inline(__always) final var listedElements: ValueArray {
    kind == .set ? asSet.elements : asMixedSet.elements
  }
  /// `value as ConvertibleSetValue`: every kind that isLazySet accepts.
  @inline(__always) final var asLazySet: ConvertibleSetValue {
    cast(ConvertibleSetValue.self, isLazySet(self))
  }
}

final class ModelValue: ObjectValue {
  let name: TlaString
  let type: UInt16?
  let rank: Int
  let hash: Int32
  let fingerprint: Int32

  init(name: TlaString, type: UInt16?, rank: Int, hash: Int32, fingerprint: Int32) {
    self.name = name
    self.type = type
    self.rank = rank
    self.hash = hash
    self.fingerprint = fingerprint
    super.init(.modelValue)
  }
}

final class SetValue: ObjectValue {
  @exclusivity(unchecked) var elements: ValueArray
  @exclusivity(unchecked) var writtenElements: ValueArray?
  @exclusivity(unchecked) var hash: Int32 = 0
  @exclusivity(unchecked) var fingerprint: Int32 = 0
  @exclusivity(unchecked) var fpCache: Int = 0
  @exclusivity(unchecked) var costNode: Int?

  init(_ elements: ValueArray) {
    self.elements = elements
    super.init(.set)
  }
}

enum FunctionClass: UInt8 { case lambda, tuple, record }

class FunctionValue: ObjectValue {
  /// Nil only for a TextUnits whose domain or range was not read yet.
  @exclusivity(unchecked) fileprivate final var builtDomain: ValueArray?
  @exclusivity(unchecked) fileprivate final var builtRange: ValueArray?
  @exclusivity(unchecked) final var hash: Int32 = 0
  @exclusivity(unchecked) final var fingerprint: Int32 = 0
  @exclusivity(unchecked) final var writtenKeys: ValueArray?
  /// Never `.lambda`.
  @exclusivity(unchecked) final var functionClass: FunctionClass?
  @exclusivity(unchecked) final var shape = 0
  @exclusivity(unchecked) final var fpCache: Int = 0
  @exclusivity(unchecked) final var costModel: ValueCostModel?

  init(_ domain: ValueArray, _ range: ValueArray) {
    builtDomain = domain
    builtRange = range
    super.init(.function)
  }

  fileprivate init() { super.init(.function) }

  @inline(__always) final var domain: ValueArray {
    get { builtDomain ?? buildDomain() }
    set { builtDomain = newValue }
  }

  @inline(__always) final var range: ValueArray {
    get { builtRange ?? buildRange() }
    set { builtRange = newValue }
  }

  fileprivate func buildDomain() -> ValueArray { preconditionFailure() }
  fileprivate func buildRange() -> ValueArray { preconditionFailure() }
}

/// tla-ts lines 4631 to 4676. A text is a tuple of its UTF-16 units, built when they are first read.
final class TextUnits: FunctionValue {
  let text: TlaString

  init(_ text: TlaString) {
    self.text = text
    super.init()
    functionClass = .tuple
    flags =
      valueSelfCompared | valueDeeplyNormalized | valueEnumeratedWithin | valueTextUnits
  }

  var length: Int { text.length }

  fileprivate override func buildDomain() -> ValueArray {
    let domain = getIntervalDomain(length)
    self.domain = domain
    return domain
  }

  fileprivate override func buildRange() -> ValueArray {
    let range = getCodeUnits(text)
    self.range = range
    return range
  }
}

final class IntervalValue: ObjectValue {
  let low: Int
  let high: Int

  init(_ low: Int, _ high: Int) {
    self.low = low
    self.high = high
    super.init(.interval)
  }
}

enum InfiniteSetName: String {
  case nat = "Nat"
  case int = "Int"
  case string = "STRING"
  case any = "Any"
}

final class InfiniteSetValue: ObjectValue {
  let name: InfiniteSetName

  init(_ name: InfiniteSetName) {
    self.name = name
    super.init(.infiniteSet)
  }
}

final class SetCost {
  let node: Int?
  let charges: ChargeTable
  @exclusivity(unchecked) var isConverted: Bool

  init(node: Int?, charges: ChargeTable, isConverted: Bool) {
    self.node = node
    self.charges = charges
    self.isConverted = isConverted
  }
}

/// LazySet and CostedSet: every set that converts to a SetValue. MixedSetValue, SequenceSetValue and FilteredSetValue have no cost.
class ConvertibleSetValue: ObjectValue {
  @exclusivity(unchecked) final var enumerated: SetValue?
  @exclusivity(unchecked) final var isCached = false
  final let cost: SetCost?

  fileprivate init(_ kind: ValueKind, _ cost: SetCost?) {
    self.cost = cost
    super.init(kind)
  }
}

final class MixedSetValue: ConvertibleSetValue {
  @exclusivity(unchecked) var elements: ValueArray

  init(_ elements: ValueArray) {
    self.elements = elements
    super.init(.mixedSet, nil)
  }
}

/// SubsetValue | KSubsetValue
class PowerSetValue: ConvertibleSetValue {
  final let base: Value

  fileprivate init(_ kind: ValueKind, _ base: Value, _ cost: SetCost?) {
    self.base = base
    super.init(kind, cost)
  }
}

final class SubsetValue: PowerSetValue {
  init(_ base: Value, _ cost: SetCost?) { super.init(.subset, base, cost) }
}

final class KSubsetValue: PowerSetValue {
  let size: Int

  init(_ base: Value, _ size: Int, _ cost: SetCost?) {
    self.size = size
    super.init(.kSubset, base, cost)
  }
}

/// CartesianProduct: FunctionSetValue | RecordSetValue | ProductSetValue
class CartesianProduct: ConvertibleSetValue {
  final let hasFilter: Bool

  fileprivate init(_ kind: ValueKind, _ hasFilter: Bool, _ cost: SetCost?) {
    self.hasFilter = hasFilter
    super.init(kind, cost)
  }
}

final class FunctionSetValue: CartesianProduct {
  let domain: Value
  let range: Value

  init(_ domain: Value, _ range: Value, _ hasFilter: Bool, _ cost: SetCost?) {
    self.domain = domain
    self.range = range
    super.init(.functionSet, hasFilter, cost)
  }
}

final class RecordSetValue: CartesianProduct {
  let names: [TlaString]
  let sets: ValueArray

  init(_ names: [TlaString], _ sets: ValueArray, _ hasFilter: Bool, _ cost: SetCost?) {
    self.names = names
    self.sets = sets
    super.init(.recordSet, hasFilter, cost)
  }
}

final class ProductSetValue: CartesianProduct {
  let factors: ValueArray

  init(_ factors: ValueArray, _ hasFilter: Bool, _ cost: SetCost?) {
    self.factors = factors
    super.init(.productSet, hasFilter, cost)
  }
}

final class SequenceSetValue: ConvertibleSetValue {
  let base: Value

  init(_ base: Value) {
    self.base = base
    super.init(.sequenceSet, nil)
  }
}

enum SetOperator: String {
  case cup = "\\cup"
  case cap = "\\cap"
  case minus = "\\"
}

final class SetOperationValue: ConvertibleSetValue {
  let `operator`: SetOperator
  let left: Value
  let right: Value
  let hasFilter: Bool

  init(_ operator: SetOperator, _ left: Value, _ right: Value, _ hasFilter: Bool, _ cost: SetCost?)
  {
    self.operator = `operator`
    self.left = left
    self.right = right
    self.hasFilter = hasFilter
    super.init(.setOperation, cost)
  }
}

struct FilteredSetSource {
  let names: String
  let predicate: String
}

struct FilterPass {
  let test: (Value) throws -> Bool
  let end: () throws -> Void
}

final class FilteredSetValue: ConvertibleSetValue {
  @exclusivity(unchecked) var base: Value
  /// (element, isMember)
  let test: (Value, Bool) throws -> Bool
  @exclusivity(unchecked) var isPassObserved = false
  /// (isMaterialized)
  @exclusivity(unchecked) var startPass: ((Bool) throws -> FilterPass)?
  @exclusivity(unchecked) var charges: ChargeTable?
  @exclusivity(unchecked) var source: FilteredSetSource?
  @exclusivity(unchecked) var enumerateCompiled: (() throws -> SetValue?)?
  /// The field of RebindableFilteredSet: (environment, input)
  @exclusivity(unchecked) var rebind: ((Environment, Value) throws -> Value)?

  init(_ base: Value, _ test: @escaping (Value, Bool) throws -> Bool) {
    self.base = base
    self.test = test
    super.init(.filteredSet, nil)
  }
}

// TLC's SetPredValue#convertAndCache replaces inVal, which toString prints and CallStackTool copies, with the filtered elements.
func getFilterInput(_ value: FilteredSetValue) -> Value {
  if value.isCached, let enumerated = value.enumerated { return .object(enumerated) }
  return value.base
}

final class UnionValue: ConvertibleSetValue {
  let base: Value

  init(_ base: Value, _ cost: SetCost?) {
    self.base = base
    super.init(.union, cost)
  }
}

struct LazyFunctionParameter {
  let name: String
  let domain: Value
}

struct LazyFunctionSource {
  let parameters: [LazyFunctionParameter]
  let body: String
}

final class ValueCostModel {
  let charges: ChargeTable
  let node: Int

  init(charges: ChargeTable, node: Int) {
    self.charges = charges
    self.node = node
  }

  /// `costModel.secondary[costModel.node] += amount`: `secondary` is the array of the charge table.
  func charge(_ amount: Int) { charges.secondary[node] += amount }
}

final class CostModel {
  let charges: ChargeTable
  let node: Int
  /// (charges, node, sets, knownSize, drawn)
  let chargeConstruction: (ChargeTable, Int, ValueArray, Int?, Int?) throws -> Void

  init(
    charges: ChargeTable, node: Int,
    chargeConstruction: @escaping (ChargeTable, Int, ValueArray, Int?, Int?) throws -> Void
  ) {
    self.charges = charges
    self.node = node
    self.chargeConstruction = chargeConstruction
  }
}

/// LazyFunctionValue and CountedLazyFunctionValue, which has a costModel.
class LazyFunctionValue: ObjectValue {
  @exclusivity(unchecked) final var domain: Value
  /// (argument, isKeepLazy)
  final let apply: (Value, Bool?) throws -> Value
  /// An inner nil is a parameter that is no tuple pattern.
  @exclusivity(unchecked) final var boundTupleLengths: [Int?]?
  final let isApplicationObserved: Bool
  @exclusivity(unchecked) final var source: LazyFunctionSource?
  @exclusivity(unchecked) final var enumerated: FunctionValue?
  @exclusivity(unchecked) final var costModel: CostModel?

  init(
    _ domain: Value, isApplicationObserved: Bool, apply: @escaping (Value, Bool?) throws -> Value
  ) {
    self.domain = domain
    self.apply = apply
    self.isApplicationObserved = isApplicationObserved
    super.init(.lazyFunction)
  }
}

final class LazyFunctionCopy: LazyFunctionValue {
  let original: LazyFunctionValue
  let path: ValueArray
  let depth: Int
  let newValue: Value
  let applyBody: (Value) throws -> Value

  init(
    _ domain: Value, isApplicationObserved: Bool, original: LazyFunctionValue, path: ValueArray,
    depth: Int, newValue: Value, applyBody: @escaping (Value) throws -> Value,
    apply: @escaping (Value, Bool?) throws -> Value
  ) {
    self.original = original
    self.path = path
    self.depth = depth
    self.newValue = newValue
    self.applyBody = applyBody
    super.init(domain, isApplicationObserved: isApplicationObserved, apply: apply)
  }
}

enum JavaClass { case opLambdaValue, methodValue }

/// isLazySet of tla-ts also accepts an operator, so it has the fields of a lazy set.
final class OperatorValue: ConvertibleSetValue {
  let name: String
  let arity: Int
  let call: (ValueArray) throws -> Value
  /// The Expression of a lambda.
  let expression: AnyObject?
  let javaClass: JavaClass
  /// Only for `.methodValue`.
  let signature: String
  /// Set for the operators that need the context of their caller.
  var callIn: ((_ args: ValueArray, _ caller: Context) throws -> Value)?

  init(
    name: String, arity: Int, javaClass: JavaClass, signature: String = "",
    expression: AnyObject? = nil, call: @escaping (ValueArray) throws -> Value
  ) {
    self.name = name
    self.arity = arity
    self.call = call
    self.expression = expression
    self.javaClass = javaClass
    self.signature = signature
    super.init(.operator, nil)
  }
}

/// (value, isSortedRead)
typealias SetConverter = (Value, Bool?) throws -> SetValue

/// (element, set)
typealias MemberTest = (Value, Value) throws -> Bool

class ChargeTable {
  let values = WeakMap<ObjectValue, Int>()
  var secondary: [Int] = []
  var costModels: [ValueCostModel] = []
  /// `costModels[node]`, which is undefined past the end of the array.
  func getCostModel(_ node: Int) -> ValueCostModel? {
    node < costModels.count ? costModels[node] : nil
  }
  var isMember: MemberTest
  /// (set, convert(value, isSortedRead), isSortedRead, isCached)
  var convertCharged: (ConvertibleSetValue, SetConverter, Bool, Bool) throws -> SetValue
  var chargeIsEmpty: (Value) throws -> Void
  var isFinite: (Value) throws -> Bool
  var hasHashedSet = false

  init(
    isMember: @escaping MemberTest,
    convertCharged:
      @escaping (ConvertibleSetValue, SetConverter, Bool, Bool)
      throws -> SetValue,
    chargeIsEmpty: @escaping (Value) throws -> Void, isFinite: @escaping (Value) throws -> Bool
  ) {
    self.isMember = isMember
    self.convertCharged = convertCharged
    self.chargeIsEmpty = chargeIsEmpty
    self.isFinite = isFinite
  }
}

final class LazySubsets {
  let base: ValueArray
  let smallest: Int
  let largest: Int
  let count: Int
  let costNode: Int?
  var cursor: Int
  var indices: [Int]

  init(
    base: ValueArray, smallest: Int, largest: Int, count: Int, costNode: Int?, cursor: Int,
    indices: [Int]
  ) {
    self.base = base
    self.smallest = smallest
    self.largest = largest
    self.count = count
    self.costNode = costNode
    self.cursor = cursor
    self.indices = indices
  }
}

/// Value[] | LazySubsets
enum ElementList {
  case values(ValueArray)
  case subsets(LazySubsets)
}

enum StreamKind: UInt8 {
  case list, interval, subsets, filter, product, concatenated, selected, unioned, cup

  @inline(__always) static func == (_ lhs: StreamKind, _ rhs: StreamKind) -> Bool {
    lhs.rawValue == rhs.rawValue
  }
}

/// OpenedStream: ElementStream | CupStream. Only a CupStream has the kind `.cup`.
class ElementStream {
  let kind: StreamKind
  fileprivate init(_ kind: StreamKind) { self.kind = kind }
}

typealias OpenedStream = ElementStream

final class ListStream: ElementStream {
  let elements: ValueArray
  var position = 0
  init(_ elements: ValueArray) {
    self.elements = elements
    super.init(.list)
  }
}

final class IntervalStream: ElementStream {
  let low: Int
  let high: Int
  var next: Int
  init(low: Int, high: Int) {
    self.low = low
    self.high = high
    next = low
    super.init(.interval)
  }
}

final class SubsetStream: ElementStream {
  let subsets: LazySubsets
  var position = 0
  init(_ subsets: LazySubsets) {
    self.subsets = subsets
    super.init(.subsets)
  }
}

final class FilterStream: ElementStream {
  let set: FilteredSetValue
  let base: ElementStream
  var test: (Value) throws -> Bool
  var end: (() throws -> Void)?
  init(
    set: FilteredSetValue, base: ElementStream, test: @escaping (Value) throws -> Bool,
    end: (() throws -> Void)?
  ) {
    self.set = set
    self.base = base
    self.test = test
    self.end = end
    super.init(.filter)
  }
}

/// ProductStream | ChargedProductStream, whose domain openProductParts sets.
protocol ProductParts: AnyObject {
  var set: CartesianProduct { get }
  var domain: ValueArray { get set }
  var isCharged: Bool { get }
}

final class ProductStream: ElementStream, ProductParts {
  var isCharged: Bool { false }
  let set: CartesianProduct
  let costModel: ValueCostModel?
  var domain: ValueArray
  var parts: [ElementStream]
  var current: ValueArray
  var isDone: Bool
  init(
    set: CartesianProduct, costModel: ValueCostModel?, domain: ValueArray, parts: [ElementStream],
    current: ValueArray, isDone: Bool
  ) {
    self.set = set
    self.costModel = costModel
    self.domain = domain
    self.parts = parts
    self.current = current
    self.isDone = isDone
    super.init(.product)
  }
}

final class ConcatenatedStream: ElementStream {
  let left: ElementStream
  let right: ElementStream
  init(left: ElementStream, right: ElementStream) {
    self.left = left
    self.right = right
    super.init(.concatenated)
  }
}

final class SelectedStream: ElementStream {
  let base: ElementStream
  let other: Value
  let isIntersection: Bool
  init(base: ElementStream, other: Value, isIntersection: Bool) {
    self.base = base
    self.other = other
    self.isIntersection = isIntersection
    super.init(.selected)
  }
}

final class UnionedStream: ElementStream {
  let union: UnionValue
  let base: ElementStream
  var part: ElementStream?
  init(union: UnionValue, base: ElementStream, part: ElementStream?) {
    self.union = union
    self.base = base
    self.part = part
    super.init(.unioned)
  }
}

final class CupStream: ElementStream {
  let left: OpenedStream?
  let right: OpenedStream?
  init(left: OpenedStream?, right: OpenedStream?) {
    self.left = left
    self.right = right
    super.init(.cup)
  }
}

typealias FilterPredicate = (FilteredSetValue) -> Bool

enum ChargedStreamKind {
  case plain, chargedLeaf, chargedProduct, chargedUnion, chargedSelected, chargedFilter,
    chargedUnioned
}

class ChargedStream {
  let kind: ChargedStreamKind
  fileprivate init(_ kind: ChargedStreamKind) { self.kind = kind }
}

final class PlainStream: ChargedStream {
  let part: ElementStream
  init(_ part: ElementStream) {
    self.part = part
    super.init(.plain)
  }
}

final class ChargedLeafStream: ChargedStream {
  let node: Int
  let part: ElementStream
  init(node: Int, part: ElementStream) {
    self.node = node
    self.part = part
    super.init(.chargedLeaf)
  }
}

final class ChargedProductStream: ChargedStream, ProductParts {
  var isCharged: Bool { true }
  let node: Int?
  let costModel: ValueCostModel?
  let set: CartesianProduct
  var domain: ValueArray
  var parts: [ChargedStream]
  var current: ValueArray
  var isDone: Bool
  init(
    node: Int?, costModel: ValueCostModel?, set: CartesianProduct, domain: ValueArray,
    parts: [ChargedStream], current: ValueArray, isDone: Bool
  ) {
    self.node = node
    self.costModel = costModel
    self.set = set
    self.domain = domain
    self.parts = parts
    self.current = current
    self.isDone = isDone
    super.init(.chargedProduct)
  }
}

final class ChargedUnionStream: ChargedStream {
  let node: Int?
  let left: ChargedStream
  let right: ChargedStream
  init(node: Int?, left: ChargedStream, right: ChargedStream) {
    self.node = node
    self.left = left
    self.right = right
    super.init(.chargedUnion)
  }
}

final class ChargedSelectedStream: ChargedStream {
  let base: ChargedStream
  let other: Value
  let isIntersection: Bool
  init(base: ChargedStream, other: Value, isIntersection: Bool) {
    self.base = base
    self.other = other
    self.isIntersection = isIntersection
    super.init(.chargedSelected)
  }
}

final class ChargedFilterStream: ChargedStream {
  let node: Int
  let set: FilteredSetValue
  let base: ChargedStream
  init(node: Int, set: FilteredSetValue, base: ChargedStream) {
    self.node = node
    self.set = set
    self.base = base
    super.init(.chargedFilter)
  }
}

final class ChargedUnionedStream: ChargedStream {
  let node: Int?
  let union: UnionValue
  let base: ChargedStream
  var part: ChargedStream?
  init(node: Int?, union: UnionValue, base: ChargedStream, part: ChargedStream?) {
    self.node = node
    self.union = union
    self.base = base
    self.part = part
    super.init(.chargedUnioned)
  }
}

final class SetTrace {
  @exclusivity(unchecked) var sets: ValueArray?
  @exclusivity(unchecked) var callStack: CallStack?
}

struct TraceMark {
  let depth: Int
  let length: Int
  let isFrozen: Bool
  let fingerprint: FingerprintFailure?
}

/// Record<string, Value>: a state with its variables in order.
final class StateRecord {
  var names: [TlaString]
  var values: [Value]
  /// How to show the state of a Swift program.
  var programView: SilView?
  init(names: [TlaString], values: [Value]) {
    self.names = names
    self.values = values
  }
}
