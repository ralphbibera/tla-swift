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
  SilOnly(found) ==
    IF found = {} THEN SilNone ELSE IF Cardinality(found) = 1 THEN [t |-> "some", v |-> (CHOOSE silItem \in found : TRUE)]
    ELSE Assert(FALSE, "tla-swift can't model which of several elements of a set or dictionary comes first")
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
  if isSilText(type) { return "Character" }
  if type == "String.UTF8View" { return "UInt8" }
  guard let open = type.firstIndex(of: "<"), type.hasSuffix(">") else { return nil }
  let arguments = silArguments(type)
  switch type[..<open] {
  case "Array", "ContiguousArray", "ArraySlice", "Set", "Repeated", "EmptyCollection":
    return arguments[0]
  case "Dictionary": return "(\(arguments.joined(separator: ", ")))"
  case "ReversedCollection": return silElementType(arguments[0])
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

let silChangingOrder =
  "the order of a set or dictionary changes in every run, so going over it is not translated yet; sort it first"

/// Why a library function that has another result in every run can't be checked.
func silOrderRefusal(_ symbol: String) -> String? {
  switch symbol {
  case "@$sSD12makeIteratorSD0B0Vyxq__GyF", "@$sSD4KeysV12makeIteratorAB0C0Vyxq___GyF",
    "@$sSD6ValuesV12makeIteratorAB0C0Vyxq___GyF", "@$sSh12makeIteratorSh0B0Vyx_GyF",
    "@$sSh8popFirstxSgyF":
    return silChangingOrder
  case "@$sSMsSkRzrlE7shuffleyyF", "@$sSTsE8shuffledSay7ElementQzGyF",
    "@$sSlsE13randomElement0B0QzSgyF", "@$sSb6randomSbyFZ",
    "@$ss17FixedWidthIntegerPsE6random2inxSnyxG_tFZ",
    "@$ss17FixedWidthIntegerPsE6random2inxSNyxG_tFZ":
    return "a random result is not translated yet; take it as a parameter instead"
  default: return nil
  }
}
