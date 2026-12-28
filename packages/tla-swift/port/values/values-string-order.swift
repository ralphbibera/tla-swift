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

nonisolated(unsafe) var stringOrder = StringOrder()
nonisolated(unsafe) var stringOrderEpoch = 0

@inline(__always) func lookupStringRank(_ text: TlaString) -> Int? {
  text.rankEpoch == stringOrderEpoch && text.rank >= 0 ? text.rank : nil
}

func hasStringRank(_ text: TlaString) -> Bool { lookupStringRank(text) != nil }

func getStringOrderEpoch() -> Int { stringOrderEpoch }

typealias StringInterner = (TlaString) -> Void

func resetStringOrder() -> StringInterner {
  stringOrderEpoch += 1
  stringOrder = StringOrder()
  modelValues.removeAll()
  modelValueOrder.removeAll()
  isTypedModelValueCreated = false
  hasStreamedSet = false
  return { text in
    if !hasStringRank(text) { _ = rankString(text) }
  }
}

func setStringOrder<Texts: Sequence>(_ texts: Texts) where Texts.Element == TlaString {
  let intern = resetStringOrder()
  for text in texts { intern(text) }
}

func freezeStringOrder() {
  stringOrder.searchRank = stringOrder.totalCount
  stringOrder.unorderedString = nil
}

func truncateStringOrder(_ count: Int) {
  if count >= stringOrder.totalCount { return }
  for text in stringOrder.texts[count...] { text.rank = -1 }
  stringOrder.texts.removeSubrange(count...)
}

func getUnorderedString() -> TlaString? { stringOrder.unorderedString }

func shouldCheckProductEmptiness() -> Bool { !isVersion174 }

func isLazyValueExpanded() -> Bool { printing.isExpanded }

struct ValueOptions {
  var version: TlcVersion?
  var maxSetSize: Int?
  var isLazyValueExpanded: Bool?
  var isViewPrinted: Bool?
}

func setValueOptions(_ options: ValueOptions) {
  isVersion174 = options.version == .v174
  setBound = options.maxSetSize ?? DEFAULT_SET_BOUND
  printing.isExpanded = options.isLazyValueExpanded ?? true
  printing.isViewPrinted = options.isViewPrinted ?? false
}

nonisolated(unsafe) let viewTexts = WeakMap<StateRecord, (Int?) throws -> String>()

@discardableResult
func setViewText(_ state: StateRecord, _ getText: @escaping (Int?) throws -> String) -> StateRecord
{
  if printing.isViewPrinted { viewTexts.set(state, getText) }
  return state
}

nonisolated(unsafe) let aliasNames = WeakMap<StateRecord, String>()
nonisolated(unsafe) let aliasedStates = WeakMap<StateRecord, () throws -> StateRecord>()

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

func getStringRank(_ text: TlaString) -> Int {
  if let rank = lookupStringRank(text) { return rank }
  let rank = stringOrder.totalCount
  text.rank = rank
  text.rankEpoch = stringOrderEpoch
  stringOrder.texts.append(text)
  return rank
}

func getRankedCount() -> Int { stringOrder.totalCount }

func getRankedStrings(_ start: Int = 0) -> [TlaString] { Array(stringOrder.texts.dropFirst(start)) }

func compareStrings(_ left: TlaString, _ right: TlaString) -> Int {
  if left === right { return 0 }
  let leftRank = lookupStringRank(left)
  let rightRank = lookupStringRank(right)
  if let searchRank = stringOrder.searchRank, leftRank == nil || leftRank! >= searchRank,
    rightRank == nil || rightRank! >= searchRank
  {
    if stringOrder.unorderedString == nil { stringOrder.unorderedString = left }
  }
  if let leftRank, let rightRank { return leftRank - rightRank }
  if leftRank != nil { return -1 }
  if rightRank != nil { return 1 }
  return left.units.lexicographicallyPrecedes(right.units) ? -1 : 1
}
