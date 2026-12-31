/// How a library function uses the closure it is given. The names are those of the loop that calls
/// it: `silOne` is what the closure returned, `silItem` the element, `silAnswer` the result so far.
struct SilClosureLoop {
  let start: String
  /// The result after an element.
  let next: String
  /// When true after an element, the loop ends with `early`.
  var stop: String?
  var early = "silAnswer"
  var takesAnswer = false
  var shouldWriteSource = false
  enum Unordered {
    case contains, allSatisfy, first, reduce, filter, filterPairs, mapValues, compactMapValues
  }
  var unordered: Unordered?
  /// The closure changes the result so far instead of returning the next one.
  var changesAnswer = false
  /// The loop starts with the last element.
  var isReversed = false
  /// The loop counts the elements at the start that meet a condition.
  enum Cut { case prefix, drop }
  var cut: Cut?
  /// The result is a String, and so is the source.
  var isText = false

  /// Whether the loop only goes over the elements, one after the other.
  var canFollowAnyOrder: Bool {
    !isText && !isReversed && !shouldWriteSource && cut == nil && !early.contains("silAt")
  }

  /// Whether the loop can go over a collection of this type.
  func accepts(_ type: String) -> Bool {
    if unorderedElements(type) != nil { return true }
    guard let elements = silElements(type) else { return false }
    if isText { return type == "String" }
    if early.contains("silAt") { return elements == "$0" || type == "String" }
    return cut == nil || ["$0", "$0.s"].contains(elements) || isSilText(type)
  }

  /// The elements of an unordered collection, as the operation in `unordered` takes them.
  func unorderedElements(_ type: String) -> String? {
    guard let unordered else { return nil }
    switch unordered {
    case .filter, .filterPairs, .mapValues, .compactMapValues: return "$0"
    case .reduce: return silUnorderedPlaces(type)
    case .contains, .allSatisfy, .first:
      return silUnorderedPlaces(type).map { "SilToSetOf(\($0))" }
    }
  }
}

func silClosureLoop(_ symbol: String) -> SilClosureLoop? {
  switch symbol {
  case "Collection.map<A>((A.Element) throws -> A1) throws -> [A1]",
    "Sequence.map<A>((A.Element) throws -> A1) throws -> [A1]":
    return SilClosureLoop(start: "<<>>", next: "Append(silAnswer, silOne)")
  case "_ArrayProtocol.filter((A.Element) throws -> Bool) throws -> [A.Element]",
    "Sequence.filter((A.Element) throws -> Bool) throws -> [A.Element]":
    return SilClosureLoop(
      start: "<<>>", next: "IF silOne THEN Append(silAnswer, silItem) ELSE silAnswer")
  case "Sequence.compactMap<A>((A.Element) throws -> A1?) throws -> [A1]":
    return SilClosureLoop(
      start: "<<>>",
      next: "IF silOne.t = \"some\" THEN Append(silAnswer, silOne.v) ELSE silAnswer")
  case "Sequence.reduce<A>(A1, (A1, A.Element) throws -> A1) throws -> A1":
    return SilClosureLoop(
      start: "$initial", next: "silOne", takesAnswer: true, unordered: .reduce)
  case "Sequence.reduce<A>(into: A1, _: (inout A1, A.Element) throws -> ()) throws -> A1":
    return SilClosureLoop(
      start: "$initial", next: "silOne", takesAnswer: true, unordered: .reduce, changesAnswer: true)
  case "Sequence.flatMap<A where A1: Sequence>((A.Element) throws -> A1) throws -> [A1.Element]":
    return SilClosureLoop(start: "<<>>", next: "(silAnswer \\o $segment)")
  case "RangeReplaceableCollection.filter((A.Element) throws -> Bool) throws -> A":
    return SilClosureLoop(
      start: "\"\"", next: "IF silOne THEN silAnswer \\o silItem ELSE silAnswer", isText: true)
  case "RangeReplaceableCollection.removeAll(where: (A.Element) throws -> Bool) throws -> ()":
    return SilClosureLoop(
      start: "\"\"", next: "IF silOne THEN silAnswer ELSE silAnswer \\o silItem",
      shouldWriteSource: true, isText: true)
  case "Collection.prefix(while: (A.Element) throws -> Bool) throws -> A.SubSequence":
    return SilClosureLoop(start: "0", next: "silAt", stop: "~silOne", cut: .prefix)
  case "Collection.drop(while: (A.Element) throws -> Bool) throws -> A.SubSequence":
    return SilClosureLoop(start: "0", next: "silAt", stop: "~silOne", cut: .drop)
  case "BidirectionalCollection.last(where: (A.Element) throws -> Bool) throws -> A.Element?":
    return SilClosureLoop(
      start: "[t |-> \"none\"]", next: "silAnswer", stop: "silOne",
      early: "[t |-> \"some\", v |-> silItem]", isReversed: true)
  case "BidirectionalCollection.lastIndex(where: (A.Element) throws -> Bool) throws -> A.Index?":
    return SilClosureLoop(
      start: "[t |-> \"none\"]", next: "silAnswer", stop: "silOne",
      early: "[t |-> \"some\", v |-> Len(silItems) - silAt]", isReversed: true)
  case "Dictionary.filter(((key: A, value: B)) throws -> Bool) throws -> [A : B]":
    return SilClosureLoop(start: "{}", next: "silAnswer", unordered: .filterPairs)
  case "Dictionary.compactMapValues<A>((B) throws -> A1?) throws -> [A : A1]":
    return SilClosureLoop(start: "{}", next: "silAnswer", unordered: .compactMapValues)
  case "Sequence.contains(where: (A.Element) throws -> Bool) throws -> Bool":
    return SilClosureLoop(
      start: "FALSE", next: "FALSE", stop: "silOne", early: "TRUE", unordered: .contains)
  case "Sequence.allSatisfy((A.Element) throws -> Bool) throws -> Bool":
    return SilClosureLoop(
      start: "TRUE", next: "TRUE", stop: "~silOne", early: "FALSE", unordered: .allSatisfy)
  case "Set.filter((A) throws -> Bool) throws -> Set<A>":
    return SilClosureLoop(start: "{}", next: "silAnswer", unordered: .filter)
  case "Dictionary.mapValues<A>((B) throws -> A1) throws -> [A : A1]":
    return SilClosureLoop(start: "{}", next: "silAnswer", unordered: .mapValues)
  case "Sequence.first(where: (A.Element) throws -> Bool) throws -> A.Element?":
    return SilClosureLoop(
      start: "[t |-> \"none\"]", next: "silAnswer", stop: "silOne",
      early: "[t |-> \"some\", v |-> silItem]", unordered: .first)
  case "Collection.firstIndex(where: (A.Element) throws -> Bool) throws -> A.Index?":
    return SilClosureLoop(
      start: "[t |-> \"none\"]", next: "silAnswer", stop: "silOne",
      early: "[t |-> \"some\", v |-> silAt - 1]")
  case "Sequence.forEach((A.Element) throws -> ()) throws -> ()":
    return SilClosureLoop(start: "0", next: "0")
  case "RangeReplaceableCollection< where A: MutableCollection>.removeAll(where: (A.Sequence.Element) throws -> Bool) throws -> ()":
    return SilClosureLoop(
      start: "<<>>", next: "IF silOne THEN silAnswer ELSE Append(silAnswer, silItem)",
      shouldWriteSource: true)
  default: return nil
  }
}

/// A library function that orders or combines elements with a closure, which may run any number of
/// times and so must not change anything.
enum SilPureCall: Equatable {
  case sorted, sort
  case first(isMax: Bool)
  case merge, merging, mergeDictionary, mergingDictionary
  case fromPairs, fromUniquePairs, grouping
  case defaultValue

  /// Whether the call compares the keys of a dictionary.
  var usesKeys: Bool {
    switch self {
    case .sorted, .sort, .first: return false
    default: return true
    }
  }
}

let silPureCalls: [String: SilPureCall] = [
  "Sequence.sorted(by: (A.Element, A.Element) throws -> Bool) throws -> [A.Element]": .sorted,
  "MutableCollection< where A: RandomAccessCollection>.sort(by: (A.Sequence.Element, A.Sequence.Element) throws -> Bool) throws -> ()":
    .sort,
  "Sequence.min(by: (A.Element, A.Element) throws -> Bool) throws -> A.Element?": .first(
    isMax: false),
  "Sequence.max(by: (A.Element, A.Element) throws -> Bool) throws -> A.Element?": .first(
    isMax: true),
  "Dictionary.merge(_: [A : B], uniquingKeysWith: (B, B) throws -> B) throws -> ()":
    .mergeDictionary,
  "Dictionary.merge<A where A1: Sequence, A1.Element == (A, B)>(_: A1, uniquingKeysWith: (B, B) throws -> B) throws -> ()":
    .merge,
  "Dictionary.merging(_: [A : B], uniquingKeysWith: (B, B) throws -> B) throws -> [A : B]":
    .mergingDictionary,
  "Dictionary.merging<A where A1: Sequence, A1.Element == (A, B)>(_: A1, uniquingKeysWith: (B, B) throws -> B) throws -> [A : B]":
    .merging,
  "Dictionary.init<A where A1: Sequence, A1.Element == (A, B)>(_: A1, uniquingKeysWith: (B, B) throws -> B) throws -> [A : B]":
    .fromPairs,
  "@$sSD20uniqueKeysWithValuesSDyxq_Gqd__n_tcSTRd__x_q_t7ElementRtd__lufC": .fromUniquePairs,
  "Dictionary.init<A where B == [A1.Element], A1: Sequence>(grouping: A1, by: (A1.Element) throws -> A) throws -> [A : [A1.Element]]":
    .grouping,
  "@$sSD_7defaultq_x_q_yXKtcig": .defaultValue,
]
