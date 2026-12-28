/// The constants and module variables of tla-ts src/values.ts.

let MAXIMUM_INTEGER = 2_147_483_647
let MINIMUM_INTEGER = -2_147_483_648

// A set that TLC has normalized, which it prints in sorted order, or a record TLC has sorted.
let VALUE_NORMALIZED: Int32 = 1
let VALUE_SCALAR_RANGE: Int32 = 2
// A value that compareWithItself walked, as TLC's equals and compareTo do once.
let VALUE_SELF_COMPARED: Int32 = 4
// A set or function that markNormalized walked, every set within which TLC has normalized.
let VALUE_DEEPLY_NORMALIZED: Int32 = 8
let VALUE_KEYS_ORDERLESS: Int32 = 32
let VALUE_ENUMERATED_WITHIN: Int32 = 128
let VALUE_UNSORTED: Int32 = 2048
let VALUE_UNSHARED: Int32 = 4096
let VALUE_TEXT_UNITS: Int32 = 8192

let SORTED_WITHIN = VALUE_SELF_COMPARED | VALUE_DEEPLY_NORMALIZED | VALUE_ENUMERATED_WITHIN
let SCALAR_TUPLE_FLAGS =
  VALUE_SCALAR_RANGE | VALUE_SELF_COMPARED | VALUE_DEEPLY_NORMALIZED | VALUE_ENUMERATED_WITHIN

let DEFAULT_SET_BOUND = 1_000_000
let VALUE_VEC_CAPACITY = 10
nonisolated(unsafe) var setBound = DEFAULT_SET_BOUND

let MAXIMUM_ENUMERATED_SUBSET_BASE = 30
let MAXIMUM_BUILT_SUBSET_BASE = 20
// tla-ts takes V8's largest array, past which it reports what TLC reports under its heap.
let MAXIMUM_ARRAY_LENGTH = 134_217_728
let MAXIMUM_JAVA_ARRAY_LENGTH = 2_147_483_645

nonisolated(unsafe) var isVersion174 = false

struct Printing {
  var isExpanded = true
  var isViewPrinted = false
}
nonisolated(unsafe) var printing = Printing()

let ALIAS_EVAL_ERROR = "_ALIASEvalError"

// TLC formats a message as it throws, which can run a spec's Print, so a first attempt that may be retried defers it.
enum Attempt { case none, deferring, stopping }
nonisolated(unsafe) var attempt = Attempt.none
nonisolated(unsafe) var attemptSortedSets: [SetValue?] = []
nonisolated(unsafe) var attemptSortedCount = 0

nonisolated(unsafe) let ANY_SET = InfiniteSetValue(.any)

nonisolated(unsafe) var modelValues: [String: ModelValue] = [:]
/// The insertion order of `modelValues`.
nonisolated(unsafe) var modelValueOrder: [ModelValue] = []
nonisolated(unsafe) var isTypedModelValueCreated = false
let MAXIMUM_MODEL_VALUES = 32_768

nonisolated(unsafe) var hasStreamedSet = false
let STREAMED_SET_MADE = 2
let TYPED_MODEL_VALUE_MADE = 4

let MAXIMUM_MARK_DEPTH = 1000
let MAXIMUM_INSERTION_SORT_LENGTH = 32

enum LiteralSort { case none, building, converting }
nonisolated(unsafe) var literalSort = LiteralSort.none

nonisolated(unsafe) let EMPTY_SET = createSortedSet(ValueArray())

let MAX_SHARED_INTERVAL_LENGTH = 1024
nonisolated(unsafe) var intervalDomains = [ValueArray?](
  repeating: nil, count: MAX_SHARED_INTERVAL_LENGTH + 1)

let MAXIMUM_LONG = Int.max

nonisolated(unsafe) let setTrace = SetTrace()

let LINEAR_SEARCH_LIMIT = 32

let UNREADY_HASH: Int32 = 0
let HASH_SEED = hex(0x811c_9dc5)
let SET_HASH_SEED = hex(0x73a5_c3e1)
let FUNCTION_HASH_SEED = hex(0x66d1_b4f7)
let UNFINGERPRINTABLE_HASH = hex(0x2f6b_1c4d)
let SET_FINGERPRINT_SEED = hex(0x1b87_3593)
let FUNCTION_FINGERPRINT_SEED = hex(0x4cf5_ad43)
let TUPLE_KEY_LIMIT = 1024
let INTERVAL_PREFIX_SIZE = 1025

let MAXIMUM_EXPANDED_SUBSET_BASE = 6
let MAXIMUM_EXPANDED_PRODUCT = 1999
let MINIMUM_UNEXPANDED_KSUBSETS = 64
let MAXIMUM_FORMAT_DEPTH = 1000
let MAXIMUM_COPY_DEPTH = 1000
