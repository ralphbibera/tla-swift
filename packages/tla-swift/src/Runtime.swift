import Foundation

/// tla-ts src/runtime.ts

struct StateObject {
  let stateObject: AnyObject
  let state: ValueArray
}

private struct KeptStateObject {
  let searchState: ValueArray
  let current: StateObject?
}

/// `Pick<CheckerRuntime, "registers" | "namedRegisters" | "possibleCounts">`
protocol WorkerRegisters: AnyObject {
  var registers: OrderedMap<Int, Value> { get set }
  var namedRegisters: OrderedMap<String, Value> { get set }
  var possibleCounts: OrderedMap<String, Int> { get set }
}

final class CheckerRuntime: WorkerRegisters {
  var getLevel: (State) throws -> Int = { _ in 0 }
  var getBehavior: (ValueArray) throws -> [ValueArray] = { _ in [] }
  var getSpecification: () throws -> Value = { .object(try createRecord([])) }
  var counterExample: Value?
  let counterExamples = WeakMap<ObjectValue, Bool>()
  var deferred: ((ValueArray) throws -> Void)?
  var setLivenessSource: (LiveSource<ValueArray>?) -> Void = { _ in }
  var getCurrentState: () throws -> ValueArray? = { nil }
  var getFingerprint: (ValueArray) throws -> UInt64 = getTlcFingerprint
  /// Replaces the random numbers of `getRandom` when it is set.
  var getOtherRandom: (() throws -> JavaRandom)?
  var getSimulationValue: ((String, State?) throws -> Value?)?
  var setEveryWorkerRegister: ((Value, Value) throws -> Void)?
  var sumPossibleCounts: (() -> OrderedMap<String, Int>)?
  /// Replaces how `evaluateAtStartup` runs its closure when it is set.
  var runAtStartup: ((_ evaluate: () throws -> Void, _ name: String) throws -> Void)?
  var pause: (() throws -> Void)?
  var files = FileSystem()
  var readLine: (() throws -> String?)?
  var printPrompt: (String, Int?) -> Void = { _, _ in }
  var printed = 0
  var warn: (Int, String) throws -> Void = { _, _ in }
  var hasWarned = false
  var isWarningEnabled = true
  var usedStartupRandom = false
  var isTool = false
  var hasUserFile = false
  var version = TlcVersion.master
  let seed: Int
  var workers = 1
  var maxHeapObjects: Int?
  var isSeen: (ValueArray) throws -> Bool = { _ in false }
  var markExplored: ((ValueArray) throws -> Void)?
  var getSuccessorAction: (ValueArray, ValueArray) throws -> SpecAction? = { _, _ in nil }
  var toRecord: (State) throws -> StateRecord = { _ in StateRecord(names: [], values: []) }
  var generatedStates = 0
  var distinctStates = 0
  var initialStates = 0
  var queueSize = 0
  var diameter = 1
  var registers = OrderedMap<Int, Value>()
  var namedRegisters = OrderedMap<String, Value>()
  var properties = OrderedMap<String, String>()
  var possibleCounts = OrderedMap<String, Int>()
  var idleWorker: (any WorkerRegisters)?
  var isStopped = false
  var isStarted = false
  let checkDeadlock: Bool
  let startedAt = Int(Date().timeIntervalSince1970 * 1000)
  var evalControl = EvalControl.clear

  private let startupRandom: JavaRandom
  private var workerRandom: JavaRandom
  private var seededObject: AnyObject?
  private var seedState: ValueArray?
  private var currentObject: AnyObject?
  private var kept: KeptStateObject?
  private var isStartup = false
  private var isWorkerStateSet = false
  private var workerState: ValueArray?

  fileprivate init(_ shouldCheckDeadlock: Bool, _ seed: Int) {
    startupRandom = createJavaRandom(UInt64(bitPattern: Int64(seed)))
    workerRandom = createJavaRandom(UInt64(bitPattern: Int64(seed)))
    self.seed = seed
    checkDeadlock = shouldCheckDeadlock
  }

  private func setSeedState(_ state: ValueArray) {
    // TLC's setErrState clears the current state and printing a trace makes another current, so the search draws for that state's object, or without reseeding, until it takes its next state.
    let keptObject = currentObject == nil && kept?.searchState === state ? kept : nil
    if let keptObject, keptObject.current == nil { return }
    let keptCurrent = keptObject?.current
    // TLC's TLCStateRandom reseeds when it draws for another state object, and each state TLC rebuilds is a new object.
    let stateObject = keptCurrent?.stateObject ?? currentObject ?? state
    if stateObject === seededObject { return }
    seededObject = stateObject
    seedState = keptCurrent?.state ?? state
  }

  func getRandom() throws -> JavaRandom {
    if let getOtherRandom { return try getOtherRandom() }
    if isStartup {
      usedStartupRandom = true
      return startupRandom
    }
    let state = isWorkerStateSet ? workerState : try getCurrentState()
    if state == nil && !isWorkerStateSet {
      usedStartupRandom = true
      return startupRandom
    }
    if let state { setSeedState(state) }
    if let seedState {
      workerRandom.setSeed(try getFingerprint(seedState) ^ UInt64(bitPattern: Int64(seed)))
      self.seedState = nil
    }
    return workerRandom
  }

  func reseedRandom() throws {
    let state = isWorkerStateSet ? workerState : try getCurrentState()
    if !isStartup, let state { setSeedState(state) }
  }

  func runWithStateObject<Result>(_ stateObject: AnyObject, _ evaluate: () throws -> Result)
    rethrows -> Result
  {
    let outer = currentObject
    currentObject = stateObject
    defer { currentObject = outer }
    return try evaluate()
  }

  func keepStateObject(_ searchState: ValueArray, _ current: StateObject?) {
    kept = KeptStateObject(searchState: searchState, current: current)
  }

  func runWithNewRandom<Result>(_ evaluate: () throws -> Result) rethrows -> Result {
    let random = workerRandom
    let seeded = seededObject
    let pending = seedState
    workerRandom = createJavaRandom(UInt64(bitPattern: Int64(seed)))
    seededObject = nil
    seedState = nil
    defer {
      workerRandom = random
      seededObject = seeded
      seedState = pending
    }
    return try evaluate()
  }

  func runWithCurrentState<Result>(_ state: ValueArray?, _ evaluate: () throws -> Result) rethrows
    -> Result
  {
    let wasWorkerStateSet = isWorkerStateSet
    let previous = workerState
    isWorkerStateSet = true
    workerState = state
    defer {
      isWorkerStateSet = wasWorkerStateSet
      workerState = previous
    }
    return try evaluate()
  }

  func runWithEvalControl<Result>(_ control: EvalControl, _ evaluate: () throws -> Result) rethrows
    -> Result
  {
    let outer = evalControl
    evalControl = control
    defer { evalControl = outer }
    return try evaluate()
  }

  func runWithStartupRandom<Result>(_ evaluate: () throws -> Result) rethrows -> Result {
    let wasStartup = isStartup
    isStartup = true
    defer { isStartup = wasStartup }
    return try evaluate()
  }

  func evaluateAtStartup<Result>(_ evaluate: () throws -> Result, _ name: String) throws -> Result {
    guard let runAtStartup else { return try runWithStartupRandom(evaluate) }
    var result: Result?
    try runAtStartup({ result = try evaluate() }, name)
    guard let result else { throw TlaEvaluationError("runAtStartup did not run \(name)") }
    return result
  }
}

func createRuntime(_ shouldCheckDeadlock: Bool, _ seed: Int = 0) -> CheckerRuntime {
  CheckerRuntime(shouldCheckDeadlock, seed)
}

// Evaluation uses these empty states as read-only identity sentinels.
nonisolated(unsafe) let emptyState = State()
nonisolated(unsafe) let unrollState = State()

func isBeforeChecker(_ state: State?) -> Bool {
  state === emptyState || state === unrollState
}

// Periodic checks read this sentinel on the coordinator.
nonisolated(unsafe) let periodicState = State()

let namedRegisterPrefix = "s:"

private let possibleRegister = "s:_possible"

private func getCountsFunction(_ counts: OrderedMap<String, Int>) throws -> FunctionValue {
  try createFunction(counts.entries.map { (.string(TlaString.get($0.key)), .number($0.value)) })
}

func getPossibleTotals(_ runtime: CheckerRuntime) -> OrderedMap<String, Int> {
  runtime.sumPossibleCounts?() ?? runtime.possibleCounts
}

func getPossibleCounts(_ runtime: CheckerRuntime) throws -> FunctionValue {
  try getCountsFunction(getPossibleTotals(runtime))
}

func recordPossibleCount(_ name: String, _ runtime: CheckerRuntime) throws {
  guard let counts = runtime.namedRegisters.get(possibleRegister),
    case .number(let count) = try applyFunction(counts, .string(TlaString.get(name)))
  else { throw TlaError("_Track recorded no count for \(name)") }
  runtime.possibleCounts.set(name, count)
}

func getNamedRegisters(_ worker: any WorkerRegisters) throws -> OrderedMap<String, Value> {
  if worker.possibleCounts.size == 0 { return worker.namedRegisters }
  let registers = worker.namedRegisters.copy()
  registers.set(possibleRegister, .object(try getCountsFunction(worker.possibleCounts)))
  return registers
}
