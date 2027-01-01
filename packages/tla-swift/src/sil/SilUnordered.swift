/// Sets and dictionaries, whose order Swift picks anew in every run. Nothing here may depend on
/// that order: an operation whose result would is refused, or stops the check.
let silUnorderedModule = #"""
  SilSymmetric(a, b) == (a \ b) \cup (b \ a)
  SilPairs(d) == {<<silK, d[silK]>> : silK \in DOMAIN d}
  SilAnyValues(d) == LET keys == SilAnyOrder(DOMAIN d) IN [silI \in 1..Len(keys) |-> d[keys[silI]]]
  SilPlaces(set) == [silItem \in set |-> silItem]
  SilToSetOf(places) == {places[silK] : silK \in DOMAIN places}
  SilFewPlaces(places) ==
    IF Cardinality(DOMAIN places) <= 6 THEN places
    ELSE Assert(FALSE, "tla-swift can't model reduce over more than 6 elements of a set or dictionary")
  SilPresent(d) == [silK \in {silKey \in DOMAIN d : d[silKey].t = "some"} |-> d[silK].v]
  SilIsRead(value) == value = value
  SilZip(a, b) == [silI \in 1..(IF Len(a) < Len(b) THEN Len(a) ELSE Len(b)) |-> <<a[silI], b[silI]>>]
  RECURSIVE SilFlatten(_)
  SilFlatten(parts) == IF Len(parts) = 0 THEN <<>> ELSE Head(parts) \o SilFlatten(Tail(parts))
  RECURSIVE SilPicked(_, _, _)
  SilPicked(items, keys, key) ==
    IF Len(items) = 0 THEN <<>>
    ELSE (IF Head(keys) = key THEN <<Head(items)>> ELSE <<>>) \o SilPicked(Tail(items), Tail(keys), key)
  SilGroup(items, keys) == [silK \in SilToSet(keys) |-> SilPicked(items, keys, silK)]
  SilFoldAll(items, combine(_, _)) ==
    LET folded[silI \in 1..Len(items)] == IF silI = 1 THEN items[1] ELSE combine(folded[silI - 1], items[silI])
    IN folded[Len(items)]
  SilMerge(d, pairs, combine(_, _)) ==
    LET keys == [silI \in 1..Len(pairs) |-> pairs[silI][1]]
        added == [silI \in 1..Len(pairs) |-> pairs[silI][2]]
    IN [silK \in (DOMAIN d) \cup SilToSet(keys) |->
         SilFoldAll((IF silK \in DOMAIN d THEN <<d[silK]>> ELSE <<>>) \o SilPicked(added, keys, silK), combine)]
  SilFirstBy(s, less(_, _), isMax) ==
    IF Len(s) = 0 THEN SilNone ELSE
      LET best[silI \in 1..Len(s)] ==
            IF silI = 1 THEN 1
            ELSE LET before == best[silI - 1]
                 IN IF (IF isMax THEN less(s[before], s[silI]) ELSE less(s[silI], s[before])) THEN silI ELSE before
      IN [t |-> "some", v |-> s[best[Len(s)]]]
  SilOnlyBy(s, less(_, _), isMax) ==
    LET best == {silI \in 1..Len(s) : \A silJ \in 1..Len(s) : silI = silJ \/ (IF isMax THEN ~less(s[silI], s[silJ]) ELSE ~less(s[silJ], s[silI]))}
    IN IF Len(s) = 0 THEN SilNone
       ELSE IF SilIsOrder(s, less) /\ Cardinality(best) = 1 THEN [t |-> "some", v |-> s[CHOOSE silI \in best : TRUE]]
       ELSE Assert(FALSE, "tla-swift can't model which of several elements of a set or dictionary comes first")
  SilOnlyFloat(s, less(_, _), isMax) ==
    IF Len(s) = 0 THEN SilNone
    ELSE LET sorted == SilSort(s, less, TRUE) IN [t |-> "some", v |-> sorted[IF isMax THEN Len(s) ELSE 1]]
  SilOnly(found) ==
    IF found = {} THEN SilNone ELSE IF Cardinality(found) = 1 THEN [t |-> "some", v |-> (CHOOSE silItem \in found : TRUE)]
    ELSE Assert(FALSE, "tla-swift can't model which of several elements of a set or dictionary comes first")
  RECURSIVE SilPermuted(_, _)
  SilPermuted(s, order) ==
    IF Len(s) < 2 THEN s
    ELSE LET at == (order % Len(s)) + 1
         IN <<s[at]>> \o SilPermuted(SubSeq(s, 1, at - 1) \o SubSeq(s, at + 1, Len(s)), order \div Len(s))
  SilKeysIn(set, order) == SilPermuted(SilAnyOrder(set), order)
  SilPairsIn(d, order) == LET keys == SilKeysIn(DOMAIN d, order) IN [silI \in 1..Len(keys) |-> <<keys[silI], d[keys[silI]]>>]
  SilValuesIn(d, order) == LET keys == SilKeysIn(DOMAIN d, order) IN [silI \in 1..Len(keys) |-> d[keys[silI]]]
  SilSame(results) ==
    IF Cardinality(results) = 1 THEN CHOOSE silItem \in results : TRUE
    ELSE Assert(FALSE, "tla-swift can't model a result that depends on the order of a set or dictionary")
  """#

/// The parts of a value of a tuple type, and of the tuples inside it. A closure takes each on its own.
func silTupleParts(_ type: String, _ text: String) -> [String] {
  guard type.hasPrefix("("), type.hasSuffix(")") else { return [text] }
  return tupleTypes(String(type.dropFirst().dropLast())).enumerated().flatMap {
    silTupleParts($1, "\(text)[\($0 + 1)]")
  }
}

func silTupleSize(_ type: String) -> Int {
  guard type.hasPrefix("("), type.hasSuffix(")") else { return 1 }
  return tupleTypes(String(type.dropFirst().dropLast())).count
}

/// The type of the elements of a sequence.
func silElementType(_ type: String) -> String? {
  for (kind, index) in [(">.Keys", 0), (">.Values", 1)]
  where type.hasPrefix("Dictionary<") && type.hasSuffix(kind) {
    return silArguments(type)[index]
  }
  if ["Range<Int>", "ClosedRange<Int>", "StrideTo<Int>", "StrideThrough<Int>"].contains(type) {
    return "Int"
  }
  if type == "IndexSet" { return "Int" }
  if isSilText(type) { return "Character" }
  if type == "String.UTF8View" { return "UInt8" }
  guard let open = type.firstIndex(of: "<"), type.hasSuffix(">") else { return nil }
  let arguments = silArguments(type)
  switch type[..<open] {
  case "Array", "ContiguousArray", "ArraySlice", "Set", "Repeated", "EmptyCollection":
    return arguments[0]
  case "Dictionary": return "(\(arguments.joined(separator: ", ")))"
  case "ReversedCollection", "Slice", "PrefixSequence", "DropFirstSequence":
    return silElementType(arguments[0])
  case "FlattenSequence": return silElementType(arguments[0]).flatMap(silElementType)
  case "EnumeratedSequence": return silElementType(arguments[0]).map { "(Int, \($0))" }
  case "Zip2Sequence":
    guard let first = silElementType(arguments[0]), let second = silElementType(arguments[1]) else {
      return nil
    }
    return "(\(first), \(second))"
  default: return nil
  }
}

/// The elements of an unordered collection in an order that nothing may depend on.
func silAnySequence(_ type: String) -> String? {
  if let set = silUnordered(type) { return "SilAnyOrder(\(set))" }
  guard type.hasPrefix("Dictionary<") else { return nil }
  if type.hasSuffix(">.Values") { return "SilAnyValues(($0).silDictionary)" }
  return type.hasSuffix(">") ? "SilAnyOrder(SilPairs($0))" : nil
}

/// The elements of an unordered collection as a function from places without an order.
func silUnorderedPlaces(_ type: String) -> String? {
  if let set = silUnordered(type) { return "SilPlaces(\(set))" }
  guard type.hasPrefix("Dictionary<") else { return nil }
  if type.hasSuffix(">.Values") { return "($0).silDictionary" }
  return type.hasSuffix(">") ? "SilPlaces(SilPairs($0))" : nil
}

/// The pairs of a dictionary, for a call that treats every key on its own.
func silPairs(_ type: String) -> String? {
  silElementType(type)?.hasPrefix("(") == true && silUnordered(type) == nil
    ? silAnySequence(type) : nil
}

func silUnorderedEffect(_ symbol: String, type: String, source: String) -> SilEffect? {
  if type == "IndexSet", symbol.hasPrefix("@$ss10SetAlgebraPs") {
    let isMade =
      symbol == "@$ss10SetAlgebraPsEyxqd__ncSTRd__7ElementQyd__ACRtzlufC"
      || symbol == "@$ss10SetAlgebraPs7ElementQz012ArrayLiteralC0RtzrlE05arrayE0xAFd_tcfC"
    guard isMade, let elements = source.isEmpty ? "$0" : silElements(source) else { return nil }
    let set = "SilToSet(\(elements))"
    return SilEffect(
      refuse: "\\E silI \\in \(set) : silI < 0", refusal: silNegativeIndex, result: set)
  }
  if symbol.contains("Foundation.IndexSet") { return silIndexSetEffect(symbol) }
  switch symbol {
  case "@$sSD4KeysV5countSivg": return SilEffect(result: "Cardinality($0)")
  case "@$sSD4KeysV7isEmptySbvg": return SilEffect(result: "($0 = {})")
  case "@$sSD6ValuesV5countSivg":
    return SilEffect(result: "Cardinality(DOMAIN ($0).silDictionary)")
  case "@$sSD6ValuesV7isEmptySbvg":
    return SilEffect(result: "(DOMAIN ($0).silDictionary = {})")
  case "@$sSTsSQ7ElementRpzrlE8containsySbABF"
  where type.hasPrefix("Dictionary<") && type.hasSuffix(">.Values"):
    return SilEffect(
      result: "(\\E silK \\in DOMAIN ($1).silDictionary : ($1).silDictionary[silK] = $0)")
  default: return nil
  }
}

/// The iterators that go over a set or dictionary, and the type that they go over.
let silOrderedIterators = [
  "@$sSD12makeIteratorSD0B0Vyxq__GyF": "Dictionary<$>",
  "@$sSD4KeysV12makeIteratorAB0C0Vyxq___GyF": "Dictionary<$>.Keys",
  "@$sSD6ValuesV12makeIteratorAB0C0Vyxq___GyF": "Dictionary<$>.Values",
  "@$sSh12makeIteratorSh0B0Vyx_GyF": "Set<$>",
  "@$sSD4KeysVyxq__GSTsST12makeIterator0C0QzyFTW": "Dictionary<$>.Keys",
  "@$sSD6ValuesVyxq__GSTsST12makeIterator0C0QzyFTW": "Dictionary<$>.Values",
]

/// The variable that says in which order the next call sees the elements of its sets.
let silOrderVariable = "SilOrder"

/// Enough for every order of three elements.
let silOrders = "0..5"

/// The elements of an unordered collection in the order that `silOrderVariable` picks. The keys,
/// values and pairs of one dictionary have the same order.
func silOrderedSequence(_ type: String) -> String? {
  if let set = silUnordered(type) { return "SilKeysIn(\(set), \(silOrderVariable))" }
  guard silAnySequence(type) != nil else { return nil }
  return type.hasSuffix(">.Values")
    ? "SilValuesIn(($0).silDictionary, \(silOrderVariable))"
    : "SilPairsIn($0, \(silOrderVariable))"
}

let silChangingOrder =
  "the order of a set or dictionary changes in every run, so going over it is not translated yet; sort it first"

/// Why a library function that has another result in every run can't be checked.
func silOrderRefusal(_ symbol: String) -> String? {
  switch symbol {
  case "@$sSh8popFirstxSgyF":
    return silChangingOrder
  case "@$sSMsSkRzrlE7shuffleyyF", "@$sSTsE8shuffledSay7ElementQzGyF",
    "@$sSlsE13randomElement0B0QzSgyF", "@$sSb6randomSbyFZ",
    "@$ss17FixedWidthIntegerPsE6random2inxSnyxG_tFZ",
    "@$ss17FixedWidthIntegerPsE6random2inxSNyxG_tFZ":
    return "a random result is not translated yet; take it as a parameter instead"
  default: return nil
  }
}

/// An IndexSet is a set of numbers that keeps them in order.
private func silIndexSetEffect(_ symbol: String) -> SilEffect? {
  let numbers = silElements("IndexSet") ?? ""
  let none = "[t |-> \"none\"]"
  func one(_ value: String) -> String { "[t |-> \"some\", v |-> \(value)]" }
  switch symbol.replacingOccurrences(of: "Foundation.", with: "") {
  case "IndexSet.init() -> IndexSet": return SilEffect(result: "{}")
  case "IndexSet.init(integer: Int) -> IndexSet":
    return SilEffect(refuse: "$0 < 0", refusal: silNegativeIndex, result: "{$0}")
  case "IndexSet.init(integersIn: Range<Int>) -> IndexSet":
    return SilEffect(
      refuse: "$0.lowerBound < 0", refusal: silNegativeIndex,
      result: "($0.lowerBound..($0.upperBound - 1))")
  case "IndexSet.insert(Int) -> (inserted: Bool, memberAfterInsert: Int)":
    return SilEffect(
      refuse: "$0 < 0", refusal: silNegativeIndex, result: "<<TRUE, $0>>",
      writes: [1: "($1 \\cup {$0})"])
  case "IndexSet.remove(Int) -> Int?":
    return SilEffect(
      result: "(IF $0 \\in $1 THEN \(one("$0")) ELSE \(none))", writes: [1: "($1 \\ {$0})"])
  case "IndexSet.contains(Int) -> Bool": return SilEffect(result: "($0 \\in $1)")
  case "IndexSet.count.getter : Int": return SilEffect(result: "Cardinality($0)")
  case "IndexSet.isEmpty.getter : Bool": return SilEffect(result: "($0 = {})")
  case "IndexSet.first.getter : Int?":
    return SilEffect(result: "(IF $0 = {} THEN \(none) ELSE \(one("Head(\(numbers))")))")
  case "IndexSet.last.getter : Int?":
    return SilEffect(
      result: "(IF $0 = {} THEN \(none) ELSE \(one("\(numbers)[Cardinality($0)]")))")
  case "static IndexSet.== infix(IndexSet, IndexSet) -> Bool": return SilEffect(result: "($0 = $1)")
  case "IndexSet.makeIterator() -> IndexingIterator<IndexSet>": return SilEffect(result: numbers)
  default: return nil
  }
}

private let silNegativeIndex = "tla-swift can't model a negative number in an IndexSet"
