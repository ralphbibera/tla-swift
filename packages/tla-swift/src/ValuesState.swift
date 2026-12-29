/// The constants and module variables of tla-ts src/values.ts.

let maximumInteger = 2_147_483_647
let minimumInteger = -2_147_483_648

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
nonisolated(unsafe) var setBound = defaultSetBound

let maximumEnumeratedSubsetBase = 30
let maximumBuiltSubsetBase = 20
// tla-ts takes V8's largest array, past which it reports what TLC reports under its heap.
let maximumArrayLength = 134_217_728
let maximumJavaArrayLength = 2_147_483_645

nonisolated(unsafe) var isVersion174 = false

struct Printing {
  var isExpanded = true
  var isViewPrinted = false
}
nonisolated(unsafe) var printing = Printing()

let aliasEvalError = "_ALIASEvalError"

// TLC formats a message as it throws, which can run a spec's Print, so a first attempt that may be retried defers it.
enum Attempt { case none, deferring, stopping }
nonisolated(unsafe) var attempt = Attempt.none
nonisolated(unsafe) var attemptSortedSets: [SetValue?] = []
nonisolated(unsafe) var attemptSortedCount = 0

nonisolated(unsafe) let anySet = InfiniteSetValue(.any)

nonisolated(unsafe) var modelValues: [String: ModelValue] = [:]
/// The insertion order of `modelValues`.
nonisolated(unsafe) var modelValueOrder: [ModelValue] = []
nonisolated(unsafe) var isTypedModelValueCreated = false
let maximumModelValues = 32_768

nonisolated(unsafe) var hasStreamedSet = false
let streamedSetMade = 2
let typedModelValueMade = 4

let maximumMarkDepth = 1000
let maximumInsertionSortLength = 32

enum LiteralSort { case none, building, converting }
nonisolated(unsafe) var literalSort = LiteralSort.none

nonisolated(unsafe) let emptySet = createSortedSet(ValueArray())

let maxSharedIntervalLength = 1024
nonisolated(unsafe) var intervalDomains = [ValueArray?](
  repeating: nil, count: maxSharedIntervalLength + 1)

let maximumLong = Int.max

nonisolated(unsafe) let setTrace = SetTrace()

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
