/// tla-ts src/values.ts, lines 1138 to 1734.
///
/// tla-ts finds the rank of a text by hash tables (hashUniqueString, buildUniqueStringIndex, the
/// batches and segments). Here every equal text is one TlaString, which holds its own rank.

struct StringOrder {
  var texts: [TlaString] = []
  var totalCount: Int { texts.count }
  var searchRank: Int?
  var unorderedString: TlaString?
}

// Synchronized by valuesRegistryLock when isEngineMultiThreaded() is true.
nonisolated(unsafe) private var stringOrderStorage = StringOrder()
// Synchronized by valuesRegistryLock when isEngineMultiThreaded() is true.
nonisolated(unsafe) private var stringOrderEpochStorage = 0

var stringOrder: StringOrder {
  _read {
    let shouldLock = isEngineMultiThreaded()
    if shouldLock { valuesRegistryLock.lock() }
    defer { if shouldLock { valuesRegistryLock.unlock() } }
    yield stringOrderStorage
  }
  _modify {
    let shouldLock = isEngineMultiThreaded()
    if shouldLock { valuesRegistryLock.lock() }
    defer { if shouldLock { valuesRegistryLock.unlock() } }
    yield &stringOrderStorage
  }
}

@inline(__always) private func lookupStringRankUnlocked(_ text: TlaString) -> Int? {
  text.rankEpoch == stringOrderEpochStorage && text.rank >= 0 ? text.rank : nil
}

@inline(__always) func lookupStringRank(_ text: TlaString) -> Int? {
  let shouldLock = isEngineMultiThreaded()
  if shouldLock { valuesRegistryLock.lock() }
  defer { if shouldLock { valuesRegistryLock.unlock() } }
  return lookupStringRankUnlocked(text)
}

func hasStringRank(_ text: TlaString) -> Bool { lookupStringRank(text) != nil }

func getStringOrderEpoch() -> Int {
  valuesRegistryLock.lock()
  defer { valuesRegistryLock.unlock() }
  return stringOrderEpochStorage
}

typealias StringInterner = (TlaString) -> Void

func resetStringOrder() -> StringInterner {
  valuesRegistryLock.lock()
  stringOrderEpochStorage += 1
  stringOrderStorage = StringOrder()
  modelValuesStorage.removeAll()
  modelValueOrderStorage.removeAll()
  isTypedModelValueCreatedStorage = false
  hasStreamedSetStorage = false
  valuesRegistryLock.unlock()
  return { text in
    if !hasStringRank(text) { _ = rankString(text) }
  }
}

func setStringOrder<Texts: Sequence>(_ texts: Texts) where Texts.Element == TlaString {
  let intern = resetStringOrder()
  for text in texts { intern(text) }
}

func freezeStringOrder() {
  valuesRegistryLock.lock()
  defer { valuesRegistryLock.unlock() }
  stringOrderStorage.searchRank = stringOrderStorage.totalCount
  stringOrderStorage.unorderedString = nil
}

func truncateStringOrder(_ count: Int) {
  valuesRegistryLock.lock()
  defer { valuesRegistryLock.unlock() }
  if count >= stringOrderStorage.totalCount { return }
  for text in stringOrderStorage.texts[count...] { text.rank = -1 }
  stringOrderStorage.texts.removeSubrange(count...)
}

func getUnorderedString() -> TlaString? {
  valuesRegistryLock.lock()
  defer { valuesRegistryLock.unlock() }
  return stringOrderStorage.unorderedString
}

func shouldCheckProductEmptiness() -> Bool { !isVersion174 }

func isLazyValueExpanded() -> Bool { printing.isExpanded }

struct ValueOptions {
  var version: TlcVersion?
  var maxSetSize: Int?
  var isLazyValueExpanded: Bool?
  var isViewPrinted: Bool?
  var allowsWideIntegers = false
}

func setValueOptions(_ options: ValueOptions) {
  valuesRegistryLock.lock()
  defer { valuesRegistryLock.unlock() }
  isVersion174Storage = options.version == .v174
  setBoundStorage = options.maxSetSize ?? defaultSetBound
  allowsWideIntegers = options.allowsWideIntegers
  printingStorage.isExpanded = options.isLazyValueExpanded ?? true
  printingStorage.isViewPrinted = options.isViewPrinted ?? false
}

private final class StateRecordMaps {
  let viewTexts = WeakMap<StateRecord, (Int?) throws -> String>()
  let aliasNames = WeakMap<StateRecord, String>()
  let aliasedStates = WeakMap<StateRecord, () throws -> StateRecord>()
}

private let stateRecordMapsKey = ThreadLocalObject { StateRecordMaps() }

var viewTexts: WeakMap<StateRecord, (Int?) throws -> String> { stateRecordMapsKey.get().viewTexts }

@discardableResult
func setViewText(_ state: StateRecord, _ getText: @escaping (Int?) throws -> String) -> StateRecord
{
  if printing.isViewPrinted { viewTexts.set(state, getText) }
  return state
}

var aliasNames: WeakMap<StateRecord, String> { stateRecordMapsKey.get().aliasNames }
var aliasedStates: WeakMap<StateRecord, () throws -> StateRecord> {
  stateRecordMapsKey.get().aliasedStates
}

@discardableResult
func setAliasName(_ state: StateRecord, _ alias: String) -> StateRecord {
  aliasNames.set(state, alias)
  return state
}

@discardableResult
func setAliasedState(_ record: StateRecord, _ getState: @escaping () throws -> StateRecord)
  -> StateRecord
{
  aliasedStates.set(record, getState)
  return record
}

func getDiffBase(_ state: StateRecord, _ previous: StateRecord) throws -> StateRecord {
  aliasedStates.has(state) ? previous : try aliasedStates.get(previous)?() ?? previous
}

@discardableResult
func rankString(_ text: TlaString) -> TlaString {
  _ = getStringRank(text)
  return text
}

func getStringRankUnlocked(_ text: TlaString) -> Int {
  if let rank = lookupStringRankUnlocked(text) { return rank }
  let rank = stringOrderStorage.totalCount
  text.rank = rank
  text.rankEpoch = stringOrderEpochStorage
  stringOrderStorage.texts.append(text)
  return rank
}

func getStringRank(_ text: TlaString) -> Int {
  let shouldLock = isEngineMultiThreaded()
  if shouldLock { valuesRegistryLock.lock() }
  defer { if shouldLock { valuesRegistryLock.unlock() } }
  return getStringRankUnlocked(text)
}

func getRankedCount() -> Int {
  valuesRegistryLock.lock()
  defer { valuesRegistryLock.unlock() }
  return stringOrderStorage.totalCount
}

func getRankedStrings(_ start: Int = 0) -> [TlaString] {
  valuesRegistryLock.lock()
  defer { valuesRegistryLock.unlock() }
  return Array(stringOrderStorage.texts.dropFirst(start))
}

func compareStrings(_ left: TlaString, _ right: TlaString) -> Int {
  if left === right { return 0 }
  let shouldLock = isEngineMultiThreaded()
  if shouldLock { valuesRegistryLock.lock() }
  defer { if shouldLock { valuesRegistryLock.unlock() } }
  let leftRank = lookupStringRankUnlocked(left)
  let rightRank = lookupStringRankUnlocked(right)
  if let searchRank = stringOrderStorage.searchRank, leftRank == nil || leftRank! >= searchRank,
    rightRank == nil || rightRank! >= searchRank
  {
    if stringOrderStorage.unorderedString == nil { stringOrderStorage.unorderedString = left }
  }
  if let leftRank, let rightRank { return leftRank - rightRank }
  if leftRank != nil { return -1 }
  if rightRank != nil { return 1 }
  return left.units.lexicographicallyPrecedes(right.units) ? -1 : 1
}
