/// The constants and module variables of tla-ts src/values.ts.
import Foundation

// Set before worker threads start (pthread_create happens-before) and cleared after all workers join.
nonisolated(unsafe) private var engineMultiThreaded = false

func setEngineMultiThreaded(_ enabled: Bool) {
  engineMultiThreaded = enabled
}

@inline(__always)
func isEngineMultiThreaded() -> Bool {
  engineMultiThreaded
}

// Guards stringOrder, modelValues, value flags, and value options; only TlaString.knownLock may be acquired inside.
let valuesRegistryLock = NSLock()
// Leaf lock guarding shapeTrieRoot, fieldSlotsStorage, and shape*Storage arrays.
let shapeLock = NSLock()
// Leaf lock guarding intervalDomainsStorage.
private let intervalDomainsLock = NSLock()

let maximumInteger = 2_147_483_647
let minimumInteger = -2_147_483_648
// Programs read from compiled Swift compute with 64 bits, where TLC has 32.
// Set before a search starts and only read while it runs.
nonisolated(unsafe) var allowsWideIntegers = false

// A set that TLC has normalized, which it prints in sorted order, or a record TLC has sorted.
let valueNormalized: Int32 = 1
let valueScalarRange: Int32 = 2
// A value that compareWithItself walked, as TLC's equals and compareTo do once.
let valueSelfCompared: Int32 = 4
// A set or function that markNormalized walked, every set within which TLC has normalized.
let valueDeeplyNormalized: Int32 = 8
let valueKeysOrderless: Int32 = 32
let valueEnumeratedWithin: Int32 = 128
let valueUnsorted: Int32 = 2048
let valueUnshared: Int32 = 4096
let valueTextUnits: Int32 = 8192

let sortedWithin = valueSelfCompared | valueDeeplyNormalized | valueEnumeratedWithin
let scalarTupleFlags =
  valueScalarRange | valueSelfCompared | valueDeeplyNormalized | valueEnumeratedWithin

let defaultSetBound = 1_000_000
let valueVecCapacity = 10
// Synchronized by valuesRegistryLock when engineMultiThreaded is true.
nonisolated(unsafe) var setBoundStorage = defaultSetBound
var setBound: Int {
  _read {
    let shouldLock = engineMultiThreaded
    if shouldLock { valuesRegistryLock.lock() }
    defer { if shouldLock { valuesRegistryLock.unlock() } }
    yield setBoundStorage
  }
  _modify {
    let shouldLock = engineMultiThreaded
    if shouldLock { valuesRegistryLock.lock() }
    defer { if shouldLock { valuesRegistryLock.unlock() } }
    yield &setBoundStorage
  }
}

let maximumEnumeratedSubsetBase = 30
let maximumBuiltSubsetBase = 20
// tla-ts takes V8's largest array, past which it reports what TLC reports under its heap.
let maximumArrayLength = 134_217_728
let maximumJavaArrayLength = 2_147_483_645

// Synchronized by valuesRegistryLock when engineMultiThreaded is true.
nonisolated(unsafe) var isVersion174Storage = false
var isVersion174: Bool {
  _read {
    let shouldLock = engineMultiThreaded
    if shouldLock { valuesRegistryLock.lock() }
    defer { if shouldLock { valuesRegistryLock.unlock() } }
    yield isVersion174Storage
  }
  _modify {
    let shouldLock = engineMultiThreaded
    if shouldLock { valuesRegistryLock.lock() }
    defer { if shouldLock { valuesRegistryLock.unlock() } }
    yield &isVersion174Storage
  }
}

struct Printing {
  var isExpanded = true
  var isViewPrinted = false
}
// Synchronized by valuesRegistryLock when engineMultiThreaded is true.
nonisolated(unsafe) var printingStorage = Printing()
var printing: Printing {
  _read {
    let shouldLock = engineMultiThreaded
    if shouldLock { valuesRegistryLock.lock() }
    defer { if shouldLock { valuesRegistryLock.unlock() } }
    yield printingStorage
  }
  _modify {
    let shouldLock = engineMultiThreaded
    if shouldLock { valuesRegistryLock.lock() }
    defer { if shouldLock { valuesRegistryLock.unlock() } }
    yield &printingStorage
  }
}

let aliasEvalError = "_ALIASEvalError"

// TLC formats a message as it throws, which can run a spec's Print, so a first attempt that may be retried defers it.
enum Attempt { case none, deferring, stopping }

private let attemptKey = ThreadLocalUInt()

var attempt: Attempt {
  get {
    switch attemptKey.get() {
    case 1: return .deferring
    case 2: return .stopping
    default: return .none
    }
  }
  set {
    switch newValue {
    case .none: attemptKey.set(0)
    case .deferring: attemptKey.set(1)
    case .stopping: attemptKey.set(2)
    }
  }
}

private final class ValuesThreadState {
  var attemptSortedSets: [SetValue?] = []
  var attemptSortedCount = 0
  let setTrace = SetTrace()
}

private let valuesThreadStateKey = ThreadLocalObject { ValuesThreadState() }

var attemptSortedSets: [SetValue?] {
  _read { yield valuesThreadStateKey.get().attemptSortedSets }
  _modify { yield &valuesThreadStateKey.get().attemptSortedSets }
}

var attemptSortedCount: Int {
  _read { yield valuesThreadStateKey.get().attemptSortedCount }
  _modify { yield &valuesThreadStateKey.get().attemptSortedCount }
}

// Immutable singleton identity; ObjectValue.flags is not mutated for InfiniteSetValue.
nonisolated(unsafe) let anySet = InfiniteSetValue(.any)

// Synchronized by valuesRegistryLock.
nonisolated(unsafe) var modelValuesStorage: [String: ModelValue] = [:]
/// The insertion order of `modelValuesStorage`.
nonisolated(unsafe) var modelValueOrderStorage: [ModelValue] = []
// Synchronized by valuesRegistryLock when engineMultiThreaded is true.
nonisolated(unsafe) var isTypedModelValueCreatedStorage = false
var isTypedModelValueCreated: Bool {
  _read {
    let shouldLock = engineMultiThreaded
    if shouldLock { valuesRegistryLock.lock() }
    defer { if shouldLock { valuesRegistryLock.unlock() } }
    yield isTypedModelValueCreatedStorage
  }
  _modify {
    let shouldLock = engineMultiThreaded
    if shouldLock { valuesRegistryLock.lock() }
    defer { if shouldLock { valuesRegistryLock.unlock() } }
    yield &isTypedModelValueCreatedStorage
  }
}
let maximumModelValues = 32_768

// Synchronized by valuesRegistryLock when engineMultiThreaded is true.
nonisolated(unsafe) var hasStreamedSetStorage = false
var hasStreamedSet: Bool {
  _read {
    let shouldLock = engineMultiThreaded
    if shouldLock { valuesRegistryLock.lock() }
    defer { if shouldLock { valuesRegistryLock.unlock() } }
    yield hasStreamedSetStorage
  }
  _modify {
    let shouldLock = engineMultiThreaded
    if shouldLock { valuesRegistryLock.lock() }
    defer { if shouldLock { valuesRegistryLock.unlock() } }
    yield &hasStreamedSetStorage
  }
}
let streamedSetMade = 2
let typedModelValueMade = 4

let maximumMarkDepth = 1000
let maximumInsertionSortLength = 32

enum LiteralSort { case none, building, converting }

private let literalSortKey = ThreadLocalUInt()

var literalSort: LiteralSort {
  get {
    switch literalSortKey.get() {
    case 1: return .building
    case 2: return .converting
    default: return .none
    }
  }
  set {
    switch newValue {
    case .none: literalSortKey.set(0)
    case .building: literalSortKey.set(1)
    case .converting: literalSortKey.set(2)
    }
  }
}

// Shared empty SetValue singleton (mutable cache fields on SetValue are documented in the concurrency notes).
nonisolated(unsafe) let emptySet = createSortedSet(ValueArray())

let maxSharedIntervalLength = 1024
// Synchronized by intervalDomainsLock.
nonisolated(unsafe) private var intervalDomainsStorage = [ValueArray?](
  repeating: nil, count: maxSharedIntervalLength + 1)
var intervalDomains: [ValueArray?] {
  _read {
    intervalDomainsLock.lock()
    defer { intervalDomainsLock.unlock() }
    yield intervalDomainsStorage
  }
  _modify {
    intervalDomainsLock.lock()
    defer { intervalDomainsLock.unlock() }
    yield &intervalDomainsStorage
  }
}

let maximumLong = Int.max

var setTrace: SetTrace { valuesThreadStateKey.get().setTrace }

let linearSearchLimit = 32

let unreadyHash: Int32 = 0
let hashSeed = hex(0x811c_9dc5)
let setHashSeed = hex(0x73a5_c3e1)
let functionHashSeed = hex(0x66d1_b4f7)
let unfingerprintableHash = hex(0x2f6b_1c4d)
let setFingerprintSeed = hex(0x1b87_3593)
let functionFingerprintSeed = hex(0x4cf5_ad43)
let tupleKeyLimit = 1024
let intervalPrefixSize = 1025

let maximumExpandedSubsetBase = 6
let maximumExpandedProduct = 1999
let minimumUnexpandedKSubsets = 64
let maximumFormatDepth = 1000
let maximumCopyDepth = 1000

let emptyStream = ListStream(ValueArray())

let emptyChargedStream = PlainStream(emptyStream)
