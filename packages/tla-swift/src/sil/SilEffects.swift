/// A library function that traps, changes its arguments, or depends on its type argument.
/// `$0` is the first argument that is not a result address, before the call.
struct SilEffect {
  var trap: String?
  var refuse: String?
  var message = ""
  var result = "0"
  var writes: [Int: String] = [:]
  /// The heap after the call, for functions that work with pointers.
  var heap: String?
}

private func isArrayType(_ type: String) -> Bool {
  type.hasPrefix("Array<") || type.hasPrefix("ContiguousArray<")
    || (type.hasPrefix("[") && !type.contains(":"))
}

private func isDictionaryType(_ type: String) -> Bool {
  type.hasPrefix("Dictionary<") || (type.hasPrefix("[") && type.contains(":"))
}

private func arrayElementType(_ type: String) -> String? {
  for kind in ["Array<", "ContiguousArray<"] where type.hasPrefix(kind) && type.hasSuffix(">") {
    return String(type.dropFirst(kind.count).dropLast())
  }
  if type.hasPrefix("["), type.hasSuffix("]"), !type.contains(":") {
    return String(type.dropFirst().dropLast())
  }
  return nil
}

private func isSignedIntegerType(_ type: String) -> Bool {
  ["Int", "Int8", "Int16", "Int32", "Int64", "Double", "Float", "CGFloat"].contains(type)
}

private func isUnsignedIntegerType(_ type: String) -> Bool {
  ["UInt", "UInt8", "UInt16", "UInt32", "UInt64"].contains(type)
}

func integerBitWidth(_ type: String) -> Int? {
  switch type {
  case "Int8", "UInt8": return 8
  case "Int16", "UInt16": return 16
  case "Int32", "UInt32": return 32
  case "Int", "UInt", "Int64", "UInt64": return 64
  default: return nil
  }
}

/// `$0` is in signed form when it comes from a signed integer, and else from 0 up.
private func clampedInteger(_ type: String, isSourceUnsigned: Bool) -> String? {
  guard let bits = integerBitWidth(type) else { return nil }
  if bits == 64 {
    if isSourceUnsigned {
      return isSignedIntegerType(type) ? "(IF $0 < 0 THEN SilMax ELSE $0)" : "$0"
    }
    return isSignedIntegerType(type) ? "$0" : "(IF $0 < 0 THEN 0 ELSE $0)"
  }
  let source = isSourceUnsigned ? "(IF $0 < 0 THEN SilMax ELSE $0)" : "$0"
  if isSignedIntegerType(type) {
    return "SilClamp(\(source), -(SilPower(\(bits)) \\div 2), SilPower(\(bits)) \\div 2 - 1)"
  }
  return "SilNarrow(SilClamp(\(source), 0, SilPower(\(bits)) - 1), \(bits))"
}

private func interpolatedInteger(_ type: String) -> String? {
  guard let bits = integerBitWidth(type) else { return nil }
  if isUnsignedIntegerType(type) { return "SilUIntToString($0, \(bits))" }
  if isSignedIntegerType(type) { return "SilIntToString($0)" }
  return nil
}

func silElements(_ type: String) -> String? {
  if isArrayType(type) { return "$0" }
  if type.hasPrefix("ArraySlice<") { return "$0.s" }
  if type.hasPrefix("Repeated<") { return "SilRepeat($0.repeatedValue, $0.count)" }
  if type.hasPrefix("EmptyCollection<") { return "<<>>" }
  if type == "Range<Int>" { return "SilCount($0.lowerBound, $0.upperBound - 1)" }
  if type == "ClosedRange<Int>" { return "SilCount($0.lowerBound, $0.upperBound)" }
  return nil
}

private func isArrayBackedCollection(_ type: String) -> Bool {
  let base =
    type.hasPrefix("ReversedCollection<") && type.hasSuffix(">")
    ? String(type.dropFirst("ReversedCollection<".count).dropLast()) : type
  return isArrayType(base)
}

/// The elements of a collection whose order Swift picks anew in every run, as a TLA+ set.
func silUnordered(_ type: String) -> String? {
  if type.hasPrefix("Set<") || (type.hasPrefix("Dictionary<") && type.hasSuffix(">.Keys")) {
    return "$0"
  }
  return nil
}

/// The elements of argument `index` as a TLA+ set.
private func elementSet(_ type: String, _ index: Int) -> String? {
  let argument = "$\(index)"
  if silUnordered(type) != nil { return argument }
  return silElements(type).map { "SilToSet(\($0.replacingOccurrences(of: "$0", with: argument)))" }
}

private let sequenceNextEffect = SilEffect(
  result: "(IF Len($0) = 0 THEN [t |-> \"none\"] ELSE [t |-> \"some\", v |-> Head($0)])",
  writes: [0: "(IF Len($0) = 0 THEN $0 ELSE Tail($0))"])

/// `type` and `source` are the first two generic arguments of the call.
func silEffect(_ symbol: String, type: String, source: String = "") -> SilEffect? {
  if let effect = silPointerEffect(symbol) { return effect }
  if let effect = silSliceEffect(symbol, type: type, source: source) { return effect }
  switch symbol {
  case "@$s28InternalCollectionsUtilities12_immortalizeyxxnRlzClF":
    return SilEffect(result: "$0")
  case "@$sSa21_makeMutableAndUniqueyyF", "@$ss22_ContiguousArrayBufferV14endCOWMutationyyF",
    "@$ss12_ArrayBufferV14endCOWMutationyyF", "@$sSa12_endMutationyyF":
    return SilEffect()
  case "@$ss12_ArrayBufferV7_buffer19shiftedToStartIndexAByxGs011_ContiguousaB0VyxG_SitcfC":
    return SilEffect(result: "$0")
  // A hash only has to be the same for equal values, and Swift picks others in every run.
  case "@$ss6HasherV5_hash4seed_S2i_s6UInt64VtFZ", "@$ss6HasherV5_hash4seed_S2i_SutFZ":
    return SilEffect(result: "$1")
  // Whether an object is shared isn't tracked, and copying it is always allowed.
  case "@$ss27isKnownUniquelyReferencedySbxzRlzClF": return SilEffect(result: "FALSE")
  case "@$sS2ayxGycfC": return SilEffect(result: "<<>>")
  case "@$sS2hyxGycfC", "@$sSh15minimumCapacityShyxGSi_tcfC": return SilEffect(result: "{}")
  case "@$sS2Dyxq_GycfC", "@$sSD15minimumCapacitySDyxq_GSi_tcfC":
    return SilEffect(result: "[silK \\in {} |-> 0]")
  case "@$sSD15reserveCapacityyySiF", "@$sSh15reserveCapacityyySiF": return SilEffect()
  case "@$sSD9removeAll15keepingCapacityySb_tFfA_": return SilEffect(result: "FALSE")
  case "@$sSD9removeAll15keepingCapacityySb_tF":
    return SilEffect(writes: [1: "[silK \\in {} |-> 0]"])
  case "@$ss27_finalizeUninitializedArrayySayxGABnlF": return SilEffect(result: "$0")
  case "@$sSaySayxGqd__c7ElementQyd__RszSTRd__lufC":
    return silElements(source).map { SilEffect(result: "SubSeq(\($0), 1, Len(\($0)))") }
  case "@$sSa6append10contentsOfyqd__n_t7ElementQyd__RszSTRd__lF":
    return silElements(source).map { SilEffect(writes: [1: "($1 \\o \($0))"]) }
  case "@$sSa1poiySayxGAB_ABtFZ": return SilEffect(result: "($0 \\o $1)")
  case "@$sSa2peoiyySayxGz_ABtFZ": return SilEffect(writes: [0: "($0 \\o $1)"])
  case "@$sSa15reserveCapacityyySiF": return SilEffect()
  case "@$sSa9removeAll15keepingCapacityySb_tFfA_", "@$sSh9removeAll15keepingCapacityySb_tFfA_":
    return SilEffect(result: "FALSE")
  case "@$sSlsE9dropFirsty11SubSequenceQzSiFfA_", "@$sSKsE8dropLasty11SubSequenceQzSiFfA_",
    "@$sSlsE8dropLasty11SubSequenceQzSiFfA_":
    return SilEffect(result: "1")
  case "@$sSa9removeAll15keepingCapacityySb_tF": return SilEffect(writes: [1: "<<>>"])
  case "@$sSh9removeAll15keepingCapacityySb_tF": return SilEffect(writes: [1: "{}"])
  case "@$sSlsSQ7ElementRpzrlE10firstIndex2of0C0QzSgAB_tF" where isArrayType(type):
    return SilEffect(result: "SilIndexOf($1, $0, FALSE)")
  case "@$sSKsSQ7ElementRpzrlE9lastIndex2of0C0QzSgAB_tF" where isArrayType(type):
    return SilEffect(result: "SilIndexOf($1, $0, TRUE)")
  case "@$sSlss16IndexingIteratorVyxG0B0RtzrlE04makeB0ACyF":
    return silElements(type).map { SilEffect(result: $0) }
  case "@$ss16IndexingIteratorV4next7ElementQzSgyF":
    return silElements(type) != nil ? sequenceNextEffect : nil
  case "@$sSa9repeating5countSayxGx_SitcfC":
    return SilEffect(
      trap: "$1 < 0", message: "Can't construct Array with count < 0",
      result: "[silI \\in 1..$1 |-> $0]")
  case "@$sSa12arrayLiteralSayxGxd_tcfC": return SilEffect(result: "$0")
  case "@$sSa10startIndexSivg": return SilEffect(result: "0")
  case "@$sSa8endIndexSivg": return SilEffect(result: "Len($0)")
  case "@$sSa9_getCountSiyF", "@$ss12_ArrayBufferV5countSivg",
    "@$ss12_ArrayBufferV14immutableCountSivg", "@$ss22_ContiguousArrayBufferV5countSivg",
    "@$sSa5countSivg":
    return SilEffect(result: "Len($0)")
  case "@$sSlsE5countSivg"
  where type.hasPrefix("ReversedCollection<")
    && isArrayType(String(type.dropFirst("ReversedCollection<".count).dropLast())):
    return SilEffect(result: "Len($0)")
  case "@$sSayxSicig":
    return SilEffect(
      trap: "$0 < 0 \\/ $0 >= Len($1)", message: "Index out of range", result: "$1[$0 + 1]")
  case "@$sSlsE5first7ElementQzSgvg" where isArrayBackedCollection(type):
    return SilEffect(
      result: "(IF Len($0) = 0 THEN [t |-> \"none\"] ELSE [t |-> \"some\", v |-> Head($0)])")
  case "@$sSKsE4last7ElementQzSgvg" where isArrayBackedCollection(type):
    return SilEffect(
      result: "(IF Len($0) = 0 THEN [t |-> \"none\"] ELSE [t |-> \"some\", v |-> $0[Len($0)]])")
  case "@$ss3absyxxSLRzs13SignedNumericRzlF" where isSignedIntegerType(type):
    return SilEffect(
      trap: integerBitWidth(type).map { "$0 = \(silInteger(Int.min >> (64 - $0)))" },
      message: "Swift can't negate the smallest value", result: "(IF $0 < 0 THEN -$0 ELSE $0)")
  case "@$sSa6appendyyxnF": return SilEffect(writes: [1: "Append($1, $0)"])
  case "@$sSa6remove2atxSi_tF":
    return SilEffect(
      trap: "$0 < 0 \\/ $0 >= Len($1)", message: "Index out of range", result: "$1[$0 + 1]",
      writes: [1: "(SubSeq($1, 1, $0) \\o SubSeq($1, $0 + 2, Len($1)))"])
  case "@$sSa6insert_2atyxn_SitF":
    return SilEffect(
      trap: "$1 < 0 \\/ $1 > Len($2)", message: "Array index is out of range",
      writes: [2: "(SubSeq($2, 1, $1) \\o <<$0>> \\o SubSeq($2, $1 + 1, Len($2)))"])
  case "@$sSmsE11removeFirst7ElementQzyF" where isArrayType(type):
    return SilEffect(
      trap: "Len($0) = 0", message: "Can't remove first element from an empty collection",
      result: "Head($0)", writes: [0: "Tail($0)"])
  case "@$sSmsE11removeFirstyySiF" where isArrayType(type):
    return SilEffect(
      trap: "$0 < 0 \\/ $0 > Len($1)",
      message: "Can't remove more items from a collection than it contains",
      writes: [1: "SubSeq($1, $0 + 1, Len($1))"])
  case "@$sSmsSKRzrlE10removeLast7ElementSTQzyF",
    "@$sSKsSmRzrlE10removeLast7ElementSTQzyF",
    "@$sSa10removeLastxyF":
    guard symbol == "@$sSa10removeLastxyF" || isArrayType(type) else { return nil }
    return SilEffect(
      trap: "Len($0) = 0", message: "Can't remove last element from an empty collection",
      result: "$0[Len($0)]", writes: [0: "SubSeq($0, 1, Len($0) - 1)"])
  case "@$sSmsSKRzrlE10removeLastyySiF", "@$sSKsSmRzrlE10removeLastyySiF":
    guard isArrayType(type) else { return nil }
    return SilEffect(
      trap: "$0 < 0 \\/ $0 > Len($1)",
      message: "Can't remove more items from a collection than it contains",
      writes: [1: "SubSeq($1, 1, Len($1) - $0)"])
  case "@$sSmsSKRzrlE7popLast7ElementSTQzSgyF" where isArrayType(type):
    return SilEffect(
      result: "(IF Len($0) = 0 THEN [t |-> \"none\"] ELSE [t |-> \"some\", v |-> $0[Len($0)]])",
      writes: [0: "(IF Len($0) = 0 THEN $0 ELSE SubSeq($0, 1, Len($0) - 1))"])
  case "@$sSMsE6swapAtyy5IndexQz_ACtF" where isArrayType(type):
    return SilEffect(
      trap: "$0 < 0 \\/ $0 >= Len($2) \\/ $1 < 0 \\/ $1 >= Len($2)",
      message: "Index out of range",
      writes: [2: "[$2 EXCEPT ![$0 + 1] = $2[$1 + 1], ![$1 + 1] = $2[$0 + 1]]"])
  case "@$sSTsSL7ElementRpzrlE3minABSgyF", "@$sSTsSL7ElementRpzrlE3maxABSgyF":
    guard let element = arrayElementType(type) else { return nil }
    let less: String
    if isUnsignedIntegerType(element) {
      less = "SilUlt"
    } else if integerBitWidth(element) != nil || element == "Date" {
      less = "SilLt"
    } else {
      return nil
    }
    let isMax = symbol == "@$sSTsSL7ElementRpzrlE3maxABSgyF" ? "TRUE" : "FALSE"
    return SilEffect(result: "SilExtreme($0, \(less), \(isMax))")
  case "@$sSksSx5IndexRpzSnyABG7IndicesRtzSiAA_6StrideRTzrlE7indicesACvg" where isArrayType(type):
    return SilEffect(result: "[lowerBound |-> 0, upperBound |-> Len($0)]")
  case "@$sSTsSQ7ElementRpzrlE8containsySbABF" where isArrayType(type):
    return SilEffect(result: "(\\E silI \\in 1..Len($1) : $1[silI] = $0)")
  case "@$sSKsE8reverseds18ReversedCollectionVyxGyF" where isArrayType(type):
    return SilEffect(result: "SilReverse($0)")
  case "@$ss18ReversedCollectionV12makeIteratorAB0D0Vyx_GyF" where isArrayType(type):
    return SilEffect(result: "$0")
  case "@$ss18ReversedCollectionV8IteratorV4next7ElementQzSgyF" where isArrayType(type):
    return sequenceNextEffect
  case "@$sSMsSKRzrlE7reverseyyF" where isArrayType(type):
    return SilEffect(writes: [0: "SilReverse($0)"])
  case "@$sSasSQRzlE2eeoiySbSayxG_ABtFZ":
    return SilEffect(result: "($0 = $1)")
  case "@$sSlsE7isEmptySbvg":
    if isArrayBackedCollection(type) { return SilEffect(result: "(Len($0) = 0)") }
    if type.hasPrefix("Set<") { return SilEffect(result: "($0 = {})") }
    if isDictionaryType(type) { return SilEffect(result: "(DOMAIN $0 = {})") }
    return nil
  case "@$ss4swapyyxz_xztlF", "@$ss4swapyyxz_xztRi_zlF":
    return SilEffect(writes: [0: "$1", 1: "$0"])
  case "@$ss3eeeoiySbyXlSg_ABtF": return SilEffect(result: "($0 = $1)")
  case "@$ss3neeoiySbyXlSg_ABtF": return SilEffect(result: "($0 # $1)")

  // Dictionary (iteration is intentionally refused because Swift order is undefined)
  case "@$sSD17dictionaryLiteralSDyxq_Gx_q_td_tcfC":
    return SilEffect(
      trap: "SilHasDupKey($0)", message: "Dictionary literal contains duplicate keys",
      result: "SilDictFromPairs($0)")
  case "@$sSDyq_Sgxcig":
    return SilEffect(
      result: "(IF $0 \\in DOMAIN $1 THEN [t |-> \"some\", v |-> $1[$0]] ELSE [t |-> \"none\"])")
  case "@$sSDyq_Sgxcis":
    return SilEffect(
      writes: [
        2: "(IF $0.t = \"none\" THEN SilDictRemove($2, $1) ELSE SilDictSet($2, $1, $0.v))"
      ])
  case "@$sSD5countSivg":
    return SilEffect(result: "Cardinality(DOMAIN $0)")
  case "@$sSD7isEmptySbvg":
    return SilEffect(result: "(DOMAIN $0 = {})")
  case "@$sSD11removeValue6forKeyq_Sgx_tF":
    return SilEffect(
      result: "(IF $0 \\in DOMAIN $1 THEN [t |-> \"some\", v |-> $1[$0]] ELSE [t |-> \"none\"])",
      writes: [1: "SilDictRemove($1, $0)"])
  case "@$sSD11updateValue_6forKeyq_Sgq_n_xtF":
    return SilEffect(
      result: "(IF $1 \\in DOMAIN $2 THEN [t |-> \"some\", v |-> $2[$1]] ELSE [t |-> \"none\"])",
      writes: [2: "SilDictSet($2, $1, $0)"])
  case "@$sSDsSQR_rlE2eeoiySbSDyxq_G_ABtFZ":
    return SilEffect(result: "($0 = $1)")

  // Set (iteration is intentionally refused because Swift order is undefined)
  case "@$sSh12arrayLiteralShyxGxd_tcfC":
    return SilEffect(result: "SilToSet($0)")
  case "@$sShyShyxGqd__nc7ElementQyd__RszSTRd__lufC":
    return elementSet(source, 0).map { SilEffect(result: $0) }
  case "@$sSh16formIntersectionyyqd__7ElementQyd__RszSTRd__lF":
    return elementSet(source, 0).map { SilEffect(writes: [1: "($1 \\cap \($0))"]) }
  case "@$sSh9formUnionyyqd__n7ElementQyd__RszSTRd__lF":
    return elementSet(source, 0).map { SilEffect(writes: [1: "($1 \\cup \($0))"]) }
  case "@$sSh8subtractyyqd__7ElementQyd__RszSTRd__lF":
    return elementSet(source, 0).map { SilEffect(writes: [1: "($1 \\ \($0))"]) }
  case "@$sSh5unionyShyxGqd__n7ElementQyd__RszSTRd__lF":
    return elementSet(source, 0).map { SilEffect(result: "($1 \\cup \($0))") }
  case "@$sSh12intersectionyShyxGqd__7ElementQyd__RszSTRd__lF":
    return elementSet(source, 0).map { SilEffect(result: "($1 \\cap \($0))") }
  case "@$sSh11subtractingyShyxGqd__7ElementQyd__RszSTRd__lF":
    return elementSet(source, 0).map { SilEffect(result: "($1 \\ \($0))") }
  case "@$sSh12intersectionyShyxGABF": return SilEffect(result: "($1 \\cap $0)")
  case "@$sSh11subtractingyShyxGABF": return SilEffect(result: "($1 \\ $0)")
  case "@$sSh8isSubset2ofSbShyxG_tF": return SilEffect(result: "($1 \\subseteq $0)")
  case "@$sSh10isDisjoint4withSbShyxG_tF": return SilEffect(result: "($1 \\cap $0 = {})")
  case "@$sSD6valuesSD6ValuesVyxq__Gvg": return SilEffect(result: "[silDictionary |-> $0]")
  case "@$sSD4keysSD4KeysVyxq__Gvg": return SilEffect(result: "(DOMAIN $0)")
  case "@$sSTsSQ7ElementRpzrlE8containsySbABF"
  where type.hasPrefix("Dictionary<") && type.hasSuffix(">.Keys"):
    return SilEffect(result: "($0 \\in $1)")
  case "@$sSh6insertySb8inserted_x17memberAfterInserttxnF":
    // Signature is (@in T, @inout Set<T>) -> (Bool, @out T), so $0 is the @out address.
    return SilEffect(result: "(~($1 \\in $2))", writes: [0: "$1", 2: "($2 \\cup {$1})"])
  case "@$sSh6removeyxSgxF":
    return SilEffect(
      result: "(IF $0 \\in $1 THEN [t |-> \"some\", v |-> $0] ELSE [t |-> \"none\"])",
      writes: [1: "($1 \\ {$0})"])
  case "@$sSh8containsySbxF":
    return SilEffect(result: "($0 \\in $1)")
  case "@$sSh5countSivg":
    return SilEffect(result: "Cardinality($0)")
  case "@$sSh7isEmptySbvg":
    return SilEffect(result: "($0 = {})")
  case "@$sSh2eeoiySbShyxG_ABtFZ":
    return SilEffect(result: "($0 = $1)")

  // stride and enumerated
  case "@$ss6stride4from2to2bys8StrideToVyxGx_x0E0QztSxRzlF" where type == "Int":
    return SilEffect(
      trap: "$2 = 0", message: "Stride size must not be zero",
      result: "SilStrideTo($0, $1, $2)")
  case "@$ss8StrideToV12makeIterators0abD0VyxGyF" where type == "Int":
    return SilEffect(result: "$0")
  case "@$ss16StrideToIteratorV4nextxSgyF" where type == "Int":
    return sequenceNextEffect
  case "@$ss6stride4from7through2bys13StrideThroughVyxGx_x0E0QztSxRzlF" where type == "Int":
    return SilEffect(
      trap: "$2 = 0", message: "Stride size must not be zero",
      result: "SilStrideThrough($0, $1, $2)")
  case "@$ss13StrideThroughV12makeIterators0abD0VyxGyF" where type == "Int":
    return SilEffect(result: "$0")
  case "@$ss21StrideThroughIteratorV4nextxSgyF" where type == "Int":
    return sequenceNextEffect
  case "@$sSTsE10enumerateds18EnumeratedSequenceVyxGyF" where isArrayType(type):
    return SilEffect(result: "SilEnumerate($0)")
  case "@$ss18EnumeratedSequenceV12makeIteratorAB0D0Vyx_GyF" where isArrayType(type):
    return SilEffect(result: "$0")
  case "@$ss18EnumeratedSequenceV8IteratorV4nextSi6offset_7ElementQz7elementtSgyF"
  where isArrayType(type):
    return sequenceNextEffect

  case "@$ss3maxyxx_xtSLRzlF":
    if isSignedIntegerType(type) || type == "Date" {
      return SilEffect(result: "(IF $0 < $1 THEN $1 ELSE $0)")
    }
    if isUnsignedIntegerType(type) {
      return SilEffect(result: "(IF SilUlt($0, $1) THEN $1 ELSE $0)")
    }
    return nil
  case "@$ss3minyxx_xtSLRzlF":
    if isSignedIntegerType(type) || type == "Date" {
      return SilEffect(result: "(IF $0 < $1 THEN $0 ELSE $1)")
    }
    if isUnsignedIntegerType(type) {
      return SilEffect(result: "(IF SilUlt($0, $1) THEN $0 ELSE $1)")
    }
    return nil

  case "@$sSJ38_builtinExtendedGraphemeClusterLiteral17utf8CodeUnitCount7isASCIISJBp_BwBi1_tcfC",
    "@$sSSySSSshcfC":
    return SilEffect(result: "$0")
  case "@$sSS10lowercasedSSyF", "@$sSS10uppercasedSSyF":
    let upper = symbol == "@$sSS10uppercasedSSyF"
    return SilEffect(
      refuse: "~SilCanCountString($0)",
      message:
        "tla-swift can't model String.\(upper ? "uppercased" : "lowercased") outside ASCII without CRLF",
      result: "SilChangeCase($0, \(upper ? "TRUE" : "FALSE"))")
  case "@$sSJ2eeoiySbSJ_SJtFZ": return SilEffect(result: "($0 = $1)")
  case "@$sSlsE5first7ElementQzSgvg" where type == "String":
    return SilEffect(
      refuse: "~SilCanCountString($0)",
      message: "tla-swift can't model String.first outside ASCII without CRLF",
      result: "(IF Len($0) = 0 THEN SilNone ELSE [t |-> \"some\", v |-> SubSeq($0, 1, 1)])")
  case "@$sSlsE9dropFirsty11SubSequenceQzSiF" where type == "String":
    return SilEffect(
      trap: "$0 < 0", refuse: "~SilCanCountString($1)",
      message: "String.dropFirst requires a nonnegative count and ASCII without CRLF",
      result: "(IF $0 >= Len($1) THEN \"\" ELSE SubSeq($1, $0 + 1, Len($1)))")
  case "@$sSS6appendyySSF":
    return SilEffect(writes: [1: "($1 \\o $0)"])
  case "@$sSS5countSivg":
    return SilEffect(
      refuse: "~SilCanCountString($0)",
      message: "tla-swift can't model String.count outside ASCII without CRLF",
      result: "Len($0)")

  case "@$ss26DefaultStringInterpolationV15literalCapacity18interpolationCountABSi_SitcfC":
    return SilEffect(result: "\"\"")
  case "@$ss26DefaultStringInterpolationV13appendLiteralyySSF":
    return SilEffect(writes: [1: "($1 \\o $0)"])
  case "@$ss26DefaultStringInterpolationV06appendC0yyxs06CustomB11ConvertibleRzlF":
    guard let text = interpolatedInteger(type) else { return nil }
    return SilEffect(writes: [1: "($1 \\o \(text))"])
  case "@$ss26DefaultStringInterpolationV06appendC0yyxs06CustomB11ConvertibleRzs20TextOutputStreamableRzlF":
    guard type == "String" else { return nil }
    return SilEffect(writes: [1: "($1 \\o $0)"])
  case "@$sSS19stringInterpolationSSs013DefaultStringB0V_tcfC":
    return SilEffect(result: "$0")

  case "@$ss17FixedWidthIntegerPsE8clampingxqd___tcSzRd__lufC":
    let isUnsigned = isUnsignedIntegerType(source)
    guard let result = clampedInteger(type, isSourceUnsigned: isUnsigned),
      let bits = integerBitWidth(source)
    else { return nil }
    let value = isUnsigned && bits < 64 ? "SilU($0, \(bits))" : "$0"
    return SilEffect(result: result.replacingOccurrences(of: "$0", with: value))

  default: return nil
  }
}
