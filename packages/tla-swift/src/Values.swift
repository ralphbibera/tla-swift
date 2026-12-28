import Foundation

struct TLCStats {
  var generated = 0
  var distinct = 0
  var initial = 0
  var diameter = 0
  var queue = 0
}

/// The shared string ranks of one check. Several threads may intern strings at once.
final class StringTable: @unchecked Sendable {
  private let lock = NSLock()
  private var strings: [String: InternedString] = [:]
  private var isFrozen = false
  private var unordered: String?

  func intern(_ text: String) -> InternedString {
    lock.lock()
    defer { lock.unlock() }
    if let existing = strings[text] { return existing }
    if isFrozen { unordered = text }
    let created = InternedString(text, rank: strings.count)
    strings[text] = created
    return created
  }

  /// Stops new strings from changing the order, as a parallel check needs.
  func freeze() {
    lock.lock()
    defer { lock.unlock() }
    isFrozen = true
    unordered = nil
  }

  var unorderedString: String? {
    lock.lock()
    defer { lock.unlock() }
    return unordered
  }
}

final class CheckSession: @unchecked Sendable {
  @TaskLocal static var current = CheckSession(reporter: Reporter { _ in })
  var parsedSources: ParsedSources?
  let reporter: Reporter
  let randomization: Randomization
  // A session belongs to one checker thread; workers create their own sessions.
  @exclusivity(unchecked) var stats = TLCStats()
  // A session belongs to one checker thread; workers create their own sessions.
  @exclusivity(unchecked) var evalState: State?
  // A session belongs to one checker thread; workers create their own sessions.
  @exclusivity(unchecked) var fingerprintState: ((State) throws -> UInt64)?
  // A session belongs to one checker thread; workers create their own sessions.
  @exclusivity(unchecked) var isSeenState: ((State) -> Bool)?
  // A session belongs to one checker thread; workers create their own sessions.
  @exclusivity(unchecked) var reseedRandomByState = true
  // A session belongs to one checker thread; workers create their own sessions.
  @exclusivity(unchecked) var defaultSeedWasChosen = false
  // A session belongs to one checker thread; workers create their own sessions.
  @exclusivity(unchecked) var isStopped = false
  // A session belongs to one checker thread; workers create their own sessions.
  @exclusivity(unchecked) var tlcLevel: Int32 = 0
  // A session belongs to one checker thread; workers create their own sessions.
  @exclusivity(unchecked) var tlcDistinct: Int32 = 0
  // A session belongs to one checker thread; workers create their own sessions.
  @exclusivity(unchecked) var tlcGenerated: Int32 = 0
  // A session belongs to one checker thread; workers create their own sessions.
  @exclusivity(unchecked) var tlcQueue: Int32 = 0
  // A session belongs to one checker thread; workers create their own sessions.
  @exclusivity(unchecked) var tlcDiameter: Int32 = 0
  fileprivate let lock = NSLock()
  let strings: StringTable
  fileprivate var modelValues: [ModelValue] = []
  fileprivate var createdModelNames: Set<String> = []
  var functionConstructions: [ObjectIdentifier: SyntaxExpression] = [:]
  private var modelValueNames: Set<String> = []
  // A session belongs to one checker thread; workers create their own sessions.
  @exclusivity(unchecked) var variableNames: [String] = []
  // A session belongs to one checker thread; workers create their own sessions.
  @exclusivity(unchecked) var registers: [Int32: Value] = [:]
  // A session belongs to one checker thread; workers create their own sessions.
  @exclusivity(unchecked) var namedRegisters: [String: Value] = [:]
  // A session belongs to one checker thread; workers create their own sessions.
  @exclusivity(unchecked) var idleRegisters: [Int32: Value]?
  @exclusivity(unchecked) var idleNamedRegisters: [String: Value]?
  @exclusivity(unchecked) var broadcastsRegisters = false
  // A session belongs to one checker thread; workers create their own sessions.
  @exclusivity(unchecked) var simulationWorker: Int32 = 0
  // A session belongs to one checker thread; workers create their own sessions.
  @exclusivity(unchecked) var properties: [String: String] = [:]
  @exclusivity(unchecked) var communityModulesOverrides = true
  // A session belongs to one checker thread; workers create their own sessions.
  @exclusivity(unchecked) var deferredSetBounds = 0
  @exclusivity(unchecked) var tlcVersion = "master"
  // A session belongs to one checker thread; workers create their own sessions.
  @exclusivity(unchecked) var level = 0
  // A session belongs to one checker thread; workers create their own sessions.
  @exclusivity(unchecked) var generated = 0
  // A session belongs to one checker thread; workers create their own sessions.
  @exclusivity(unchecked) var distinct = 0
  // A session belongs to one checker thread; workers create their own sessions.
  @exclusivity(unchecked) var queue = 0
  // A session belongs to one checker thread; workers create their own sessions.
  @exclusivity(unchecked) var diameter = 0
  // A session belongs to one checker thread; workers create their own sessions.
  @exclusivity(unchecked) var initial = 0
  // A session belongs to one checker thread; workers create their own sessions.
  @exclusivity(unchecked) var startedAt = Date()
  // A session belongs to one checker thread; workers create their own sessions.
  @exclusivity(unchecked) var shouldStop = false
  // A session belongs to one checker thread; workers create their own sessions.
  @exclusivity(unchecked) var checkerStarted = false
  // A session belongs to one checker thread; workers create their own sessions.
  @exclusivity(unchecked) var isEvaluatingConfig = false
  // A session belongs to one checker thread; workers create their own sessions.
  @exclusivity(unchecked) var traceView: TraceView?
  // A session belongs to one checker thread; workers create their own sessions.
  @exclusivity(unchecked) var simulationTraceProvider: (() -> Value)?
  // A session belongs to one checker thread; workers create their own sessions.
  @exclusivity(unchecked) var traceBuilds = 0
  let verifyFastPath = ProcessInfo.processInfo.environment["TLA_VERIFY_FASTPATH"] == "1"
  // A session belongs to one checker thread; workers create their own sessions.
  @exclusivity(unchecked) var tlcCache: [String: Value] = [:]
  // A session belongs to one checker thread; workers create their own sessions.
  @exclusivity(unchecked) var counterexampleRecord: RecordValue?
  // A session belongs to one checker thread; workers create their own sessions.
  @exclusivity(unchecked) var counterexampleTraceValue: Value?
  // A session belongs to one checker thread; workers create their own sessions.
  @exclusivity(unchecked) var specificationRecord: (() -> Value)?
  // A session belongs to one checker thread; workers create their own sessions.
  @exclusivity(unchecked) var checkDeadlock = true
  // A session belongs to one checker thread; workers create their own sessions.
  @exclusivity(unchecked) var configMode = "bfs"
  @exclusivity(unchecked) var configWorker: Int32 = 1
  let seed: Int64
  // A session belongs to one checker thread; workers create their own sessions.
  @exclusivity(unchecked) var dynamicVersion: UInt64 = 0
  // A session belongs to one checker thread; workers create their own sessions.
  @exclusivity(unchecked) var currentAction: Action?
  // A session belongs to one checker thread; workers create their own sessions.
  @exclusivity(unchecked) var pendingDeferred: ((State) throws -> Void)?
  // A session belongs to one checker thread; workers create their own sessions.
  @exclusivity(unchecked) var isSimulation = false
  // A session belongs to one checker thread; workers create their own sessions.
  @exclusivity(unchecked) var simulationConfigValue: Value?
  // A session belongs to one checker thread; workers create their own sessions.
  @exclusivity(unchecked) var simulationTraces = 0
  // A session belongs to one checker thread; workers create their own sessions.
  @exclusivity(unchecked) var simulationBehaviorActions: [(String, Int)] = []
  // A session belongs to one checker thread; workers create their own sessions.
  @exclusivity(unchecked) var simulationLevelMean = 0
  // A session belongs to one checker thread; workers create their own sessions.
  @exclusivity(unchecked) var simulationLevelVariance = 0

  // A session belongs to one checker thread; workers create their own sessions.
  @exclusivity(unchecked) var expandValues = true
  // A session belongs to one checker thread; workers create their own sessions.
  @exclusivity(unchecked) var userFile: String?

  init(
    reporter: Reporter, seed: Int64 = 0, expandValues: Bool = true,
    strings: StringTable = StringTable()
  ) {
    self.reporter = reporter
    randomization = Randomization(seed: seed)
    self.expandValues = expandValues
    self.strings = strings
    self.seed = seed
  }

  func line(_ text: String) {
    guard let userFile else {
      reporter.line(text)
      return
    }
    let url = URL(fileURLWithPath: userFile)
    if !FileManager.default.fileExists(atPath: url.path) {
      FileManager.default.createFile(atPath: url.path, contents: nil)
    }
    guard let handle = try? FileHandle(forWritingTo: url) else { return }
    handle.seekToEndOfFile()
    handle.write(Data((text + "\n").utf8))
    try? handle.close()
  }

  func randomElement(_ set: Value) throws -> Value {
    dynamicVersion &+= 1
    return try randomization.randomElement(set)
  }

  func freezeStringOrder() { strings.freeze() }

  var unorderedString: String? { strings.unorderedString }
}

struct TraceView {
  let checker: Checker
  let base: Int?
  let pending: State?

  func fields(includePending: Bool = true) -> [[(String, Value)]] {
    var result: [[(String, Value)]] = []
    if let base { result = checker.traceFields(to: base) }
    if includePending, let pending { result.append(checker.fields(pending)) }
    return result
  }
}

/// A string that compares by when it was first seen, as in TLC, not alphabetically.
final class InternedString: Hashable, @unchecked Sendable {
  let text: String
  private let rank: Int

  fileprivate init(_ text: String, rank: Int) {
    self.text = text
    self.rank = rank
  }

  @discardableResult
  static func get(_ text: String) -> InternedString {
    CheckSession.current.strings.intern(text)
  }

  static func == (left: InternedString, right: InternedString) -> Bool { left === right }

  func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }

  var token: Int { rank }

  func compare(_ other: InternedString) -> Int { rank - other.rank }
}

extension CheckSession {
  fileprivate func register(_ model: ModelValue) {
    lock.lock()
    defer { lock.unlock() }
    if modelValueNames.insert(model.name.text).inserted { modelValues.append(model) }
  }

  var registeredModelValues: [ModelValue] {
    lock.lock()
    defer { lock.unlock() }
    return modelValues
  }
}

final class ModelValue: Hashable {
  static let maximum = 32768

  static func create(_ name: String) throws -> ModelValue {
    let session = CheckSession.current
    if !session.createdModelNames.contains(name) {
      if session.createdModelNames.count >= maximum {
        throw ConfigError(
          Code.featureUnsupported,
          "TLC supports at most \(maximum) model values, but model value \(name) exceeds this limit.")
      }
      session.createdModelNames.insert(name)
    }
    return ModelValue(name)
  }

  let name: InternedString
  /// The letter before the underscore of a typed model value, such as `T` in `T_1`.
  let type: Character?

  init(_ name: String) {
    self.name = InternedString.get(name)
    let characters = Array(name.prefix(2))
    type = name.count > 2 && characters[1] == "_" ? characters[0] : nil
    CheckSession.current.register(self)
  }

  static func == (left: ModelValue, right: ModelValue) -> Bool { left.name === right.name }

  func hash(into hasher: inout Hasher) { hasher.combine(name) }
}

/// A TLA+ value. Each case is one of TLC's representations, because TLC's errors, enumeration
/// order and laziness depend on the representation and not only on the value.
enum Value {
  case bool(Bool)
  case integer(Int32)
  case string(InternedString)
  case model(ModelValue)
  case set(EnumeratedSet)
  case interval(Interval)
  case tuple(TupleValue)
  case record(RecordValue)
  case function(FunctionValue)
  case lambda(LambdaFunction)
  case functionSet(FunctionSet)
  case recordSet(RecordSet)
  case tupleSet(TupleSet)
  case powerset(Powerset)
  case kSubset(KSubset)
  case filtered(FilteredSet)
  case union(PairSet)
  case intersection(PairSet)
  case difference(PairSet)
  case bigUnion(BigUnion)
  case infinite(InfiniteSet)
  case operation(OperatorValue)

  static let emptySet = Value.set(EnumeratedSet([], isNormalized: true))
  static let emptyTuple = Value.tuple(TupleValue([]))

  static func string(_ text: String) -> Value { .string(InternedString.get(text)) }
}

extension Value {
  var kindDescription: String {
    switch self {
    case .bool: return "a Boolean value"
    case .integer: return "an integer"
    case .string: return "a string"
    case .record: return "a record"
    case .set: return "a set of the form {e1, ... ,eN}"
    case .filtered: return "a set of the form {x \\in S : expr}"
    case .tuple: return "a tuple"
    case .lambda: return "a function of the form  [x \\in S |-> expr]"
    case .function: return "a function  of the form (d1 :> e1 @@ ... @@ dN :> eN)"
    case .operation: return "an operator"
    case .functionSet: return "a set of the form [S -> T]"
    case .recordSet: return "a set of the form [d1 : S1, ... , dN : SN]"
    case .tupleSet: return "a cartesian product"
    case .powerset: return "a set of the form SUBSET S"
    case .kSubset(let set): return "a set of the form {s \\in SUBSET S : Cardinality(s) = \(set.size)}"
    case .difference: return "a set of the form S \\ T"
    case .intersection: return "a set of the form S \\cap T"
    case .union: return "a set of the form S \\cup T"
    case .bigUnion: return "a set of the form UNION  S"
    case .model: return "a model value"
    case .infinite: return "a special set constant"
    case .interval: return "a set of the form i..j"
    }
  }

  var javaClassName: String {
    switch self {
    case .bool: return "tlc2.value.impl.BoolValue"
    case .integer: return "tlc2.value.impl.IntValue"
    case .string: return "tlc2.value.impl.StringValue"
    case .record: return "tlc2.value.impl.RecordValue"
    case .set: return "tlc2.value.impl.SetEnumValue"
    case .filtered: return "tlc2.value.impl.SetPredValue"
    case .tuple: return "tlc2.value.impl.TupleValue"
    case .lambda: return "tlc2.value.impl.FcnLambdaValue"
    case .function: return "tlc2.value.impl.FcnRcdValue"
    case .operation: return "tlc2.value.impl.OpLambdaValue"
    case .functionSet: return "tlc2.value.impl.SetOfFcnsValue"
    case .recordSet: return "tlc2.value.impl.SetOfRcdsValue"
    case .tupleSet: return "tlc2.value.impl.SetOfTuplesValue"
    case .powerset: return "tlc2.value.impl.SubsetValue"
    case .kSubset: return "tlc2.value.impl.KSubsetValue"
    case .difference: return "tlc2.value.impl.SetDiffValue"
    case .intersection: return "tlc2.value.impl.SetCapValue"
    case .union: return "tlc2.value.impl.SetCupValue"
    case .bigUnion: return "tlc2.value.impl.UnionValue"
    case .model: return "tlc2.value.impl.ModelValue"
    case .infinite: return "tlc2.value.impl.UserValue"
    case .interval: return "tlc2.value.impl.IntervalValue"
    }
  }

  var isEnumerable: Bool {
    switch self {
    case .set, .interval, .functionSet, .recordSet, .tupleSet, .powerset, .filtered, .union,
      .intersection, .difference, .bigUnion:
      return true
    case .kSubset(let set): return set.size <= 0 || set.base.isEnumerable
    default: return false
    }
  }

  /// Whether TLC computes set operations on this value at once instead of lazily.
  var isReducible: Bool {
    switch self {
    case .set: return true
    case .interval(let interval):
      return ((try? interval.size()) ?? Int.max) <= 1_000_000
    default: return false
    }
  }

  var isFunctionLike: Bool {
    switch self {
    case .tuple, .record, .function, .lambda: return true
    default: return false
    }
  }

  var printed: String { PrettyPrinter.format(description) }
}

struct FingerprintFailure: Error {
  let error: Error
}

enum SetBound {
  static var value = 1_000_000
  static var maximum: Int { max(value, 10) }
  static var message: String { "Attempted to construct a set with too many elements (>\(value))." }
}

struct TooManyPossibleStatesError: Error {}

struct EvaluationError: Error {
  let code: Int
  let parameters: [String]?
  let message: String
  /// Whether TLC raises it from a built-in module instead of the evaluator.
  let isFromModule: Bool
  /// Whether TLC reports a coded evaluator exception rather than a module error.
  let isCodedEvaluator: Bool
  /// Whether TLC attributes the error to fingerprinting a state value.
  var isFingerprint = false
  /// Whether TLC raises this compare error for an overridden ANY value.
  var isAnyCompare = false
  /// Whether TLC raises this compare error for an overridden value.
  var isOverriddenCompare = false
  /// The source locations of values that TLC lists after the evaluation trace.
  var fingerprintSources: [Location] = []
  /// Whether a set normalization failure needs the enclosing expression source.
  var fromSetNormalization = false
  /// Whether a module override must rethrow this error without wrapping it.
  var bypassesOverrideWrap = false
  /// Whether fingerprinting failed while normalizing a state before a view.
  var isStateNormalization = false

  /// The reporter that formats messages nested in other messages.
  static var reporter: Reporter { CheckSession.current.reporter }

  init(_ message: String) {
    code = Code.general
    parameters = nil
    self.message = message
    isFromModule = false
    isCodedEvaluator = false
  }

  init(message: String, isFromModule: Bool) {
    code = Code.general
    parameters = nil
    self.message = message
    self.isFromModule = isFromModule
    isCodedEvaluator = false
  }

  init(
    _ code: Int, _ parameters: [String] = [], isFromModule: Bool = false,
    isCodedEvaluator: Bool = false
  ) {
    self.code = code
    self.parameters = parameters
    message = Self.reporter.wrap(code, .none, Self.reporter.format(code, parameters))
    self.isFromModule = isFromModule
    self.isCodedEvaluator = isCodedEvaluator
  }

  static func module(_ code: Int, _ parameters: String...) -> EvaluationError {
    EvaluationError(code, parameters, isFromModule: true)
  }


  func fingerprinted(_ sources: [Location] = []) -> EvaluationError {
    var copy = self
    copy.isFingerprint = true
    copy.fingerprintSources.append(contentsOf: sources)
    return copy
  }

  func prependingFingerprint(_ source: Location?) -> EvaluationError {
    guard let source else { return self }
    var copy = self
    copy.fingerprintSources.insert(source, at: 0)
    return copy
  }

  func bypassingOverrideWrap() -> EvaluationError {
    var copy = self
    copy.bypassesOverrideWrap = true
    return copy
  }
}

struct StackOverflow: Error {}
