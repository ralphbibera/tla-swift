/// An ArraySlice is `[s |-> its elements, b |-> the index of the first one]`, because it keeps the
/// indices of its array.
let silSliceModule = #"""
  SilPart(s, from, to, base) == [s |-> SubSeq(s, from - base + 1, to - base), b |-> from]
  SilSplice(s, from, to, new) == SubSeq(s, 1, from) \o new \o SubSeq(s, to + 1, Len(s))
  """#

/// The elements and the first index of argument `index`, when it is an array or a slice.
private func parts(_ type: String, _ index: Int) -> (elements: String, base: String)? {
  let argument = "$\(index)"
  if type.hasPrefix("ArraySlice<") { return ("\(argument).s", "\(argument).b") }
  return silElements(type) == "$0" ? (argument, "0") : nil
}

private let rangeMessage = "Array index is out of range"

/// `type` is the collection and `source` the second generic argument of the call.
func silSliceEffect(_ symbol: String, type: String, source: String) -> SilEffect? {
  func slice(_ from: String, _ to: String, count: String, _ message: String) -> SilEffect? {
    guard let (s, b) = parts(type, 1) else { return nil }
    return SilEffect(
      trap: "\(count) < 0", message: message, result: "SilPart(\(s), \(from), \(to), \(b))")
  }
  func bounded(_ from: String, _ to: String) -> SilEffect? {
    guard let (s, b) = parts(type, 1) else { return nil }
    return SilEffect(
      trap: "\(from) < \(b) \\/ \(to) > \(b) + Len(\(s)) \\/ \(from) > \(to)",
      message: rangeMessage,
      result: "SilPart(\(s), \(from), \(to), \(b))")
  }
  let (s, b) = parts(type, 1) ?? ("$1", "0")
  let end = "(\(b) + Len(\(s)))"
  func add(_ source: String, _ argument: Int, to target: Int) -> String? {
    guard isArrayType(type) || type.hasPrefix("ArraySlice<") else { return nil }
    return silElements(source).map {
      let more = $0.replacingOccurrences(of: "$0", with: "$\(argument)")
      return isArrayType(type)
        ? "($\(target) \\o \(more))" : "[$\(target) EXCEPT !.s = @ \\o \(more)]"
    }
  }
  switch symbol {
  case "@$sSmsE1poiyxx_qd__tSmRd__7ElementQyd__ABRtzlFZ",
    "@$sSmsE1poiyxx_qd__tSTRd__7ElementQyd__ABRtzlFZ":
    return add(source, 1, to: 0).map { SilEffect(result: $0) }
  case "@$sSmsE2peoiyyxz_qd__tSTRd__7ElementQyd__ABRtzlFZ":
    return add(source, 1, to: 0).map { SilEffect(writes: [0: $0]) }
  case "@$ss10ArraySliceV6append10contentsOfyqd__n_t7ElementQyd__RszSTRd__lF":
    return silElements(source).map { SilEffect(writes: [1: "[$1 EXCEPT !.s = @ \\o \($0)]"]) }
  case "@$ss10ArraySliceV15reserveCapacityyySiF": return SilEffect()
  case "@$ss10ArraySliceV6appendyyxnF":
    return SilEffect(writes: [1: "[$1 EXCEPT !.s = Append(@, $0)]"])
  case "@$ss10ArraySliceV12arrayLiteralAByxGxd_tcfC":
    return SilEffect(result: "[s |-> $0, b |-> 0]")
  case "@$ss10ArraySliceVAByxGycfC": return SilEffect(result: "[s |-> <<>>, b |-> 0]")
  case "@$ss10ArraySliceVsSQRzlE2eeoiySbAByxG_ADtFZ": return SilEffect(result: "($0.s = $1.s)")
  case "@$ss10ArraySliceV5countSivg": return SilEffect(result: "Len($0.s)")
  case "@$ss10ArraySliceV10startIndexSivg": return SilEffect(result: "$0.b")
  case "@$ss10ArraySliceV8endIndexSivg": return SilEffect(result: "($0.b + Len($0.s))")
  case "@$ss10ArraySliceVyxSicig":
    return SilEffect(
      trap: "$0 < $1.b \\/ $0 >= $1.b + Len($1.s)", message: "Index out of bounds",
      result: "$1.s[$0 - $1.b + 1]")
  case "@$sSays10ArraySliceVyxGSnySiGcig", "@$ss15ContiguousArrayVys0B5SliceVyxGSnySiGcig":
    return SilEffect(
      trap: "$0.lowerBound < 0 \\/ $0.upperBound > Len($1)", message: rangeMessage,
      result: "SilPart($1, $0.lowerBound, $0.upperBound, 0)")
  case "@$ss10ArraySliceVyAByxGSnySiGcig":
    return SilEffect(
      trap: "$0.lowerBound < $1.b \\/ $0.upperBound > $1.b + Len($1.s)", message: rangeMessage,
      result: "SilPart($1.s, $0.lowerBound, $0.upperBound, $1.b)")
  case "@$sSays10ArraySliceVyxGSnySiGcis", "@$ss15ContiguousArrayVys0B5SliceVyxGSnySiGcis":
    return SilEffect(
      trap: "$1.lowerBound < 0 \\/ $1.upperBound > Len($2)", message: rangeMessage,
      writes: [2: "SilSplice($2, $1.lowerBound, $1.upperBound, $0.s)"])
  case "@$sSlsE6prefixy11SubSequenceQzSiF":
    return slice(
      b, "(IF $0 < Len(\(s)) THEN \(b) + $0 ELSE \(end))", count: "$0",
      "Can't take a prefix of negative length from a collection")
  case "@$sSKsE6suffixy11SubSequenceQzSiF":
    return slice(
      "(IF $0 < Len(\(s)) THEN \(end) - $0 ELSE \(b))", end, count: "$0",
      "Can't take a suffix of negative length from a collection")
  case "@$sSlsE9dropFirsty11SubSequenceQzSiF":
    return slice(
      "(IF $0 < Len(\(s)) THEN \(b) + $0 ELSE \(end))", end, count: "$0",
      "Can't drop a negative number of elements from a collection")
  case "@$sSKsE8dropLasty11SubSequenceQzSiF", "@$sSlsE8dropLasty11SubSequenceQzSiF":
    return slice(
      b, "(IF $0 < Len(\(s)) THEN \(end) - $0 ELSE \(b))", count: "$0",
      "Can't drop a negative number of elements from a collection")
  case "@$sSlsE6prefix4upTo11SubSequenceQz5IndexQz_tF": return bounded(b, "$0")
  case "@$sSlsE6prefix7through11SubSequenceQz5IndexQz_tF": return bounded(b, "($0 + 1)")
  case "@$sSlsE6suffix4from11SubSequenceQz5IndexQz_tF": return bounded("$0", end)
  case "@$sSlsE5first7ElementQzSgvg" where type.hasPrefix("ArraySlice<"):
    return SilEffect(
      result: "(IF Len($0.s) = 0 THEN [t |-> \"none\"] ELSE [t |-> \"some\", v |-> Head($0.s)])")
  case "@$sSKsE4last7ElementQzSgvg" where type.hasPrefix("ArraySlice<"):
    return SilEffect(
      result:
        "(IF Len($0.s) = 0 THEN [t |-> \"none\"] ELSE [t |-> \"some\", v |-> $0.s[Len($0.s)]])")
  case "@$sSlsE7isEmptySbvg" where type.hasPrefix("ArraySlice<"):
    return SilEffect(result: "(Len($0.s) = 0)")
  case "@$sSa15replaceSubrange_4withySnySiG_qd__nt7ElementQyd__RszSlRd__lF":
    return silElements(source).map { elements in
      SilEffect(
        trap: "$0.lowerBound < 0 \\/ $0.upperBound > Len($2)", message: rangeMessage,
        writes: [
          2:
            "SilSplice($2, $0.lowerBound, $0.upperBound, \(elements.replacingOccurrences(of: "$0", with: "$1")))"
        ])
    }
  case "@$sSmsE14removeSubrangeyySny5IndexQzGF" where silElements(type) == "$0":
    return SilEffect(
      trap: "$0.lowerBound < 0 \\/ $0.upperBound > Len($1)", message: rangeMessage,
      writes: [1: "SilSplice($1, $0.lowerBound, $0.upperBound, <<>>)"])
  case "@$sSmsE6insert10contentsOf2atyqd__n_5IndexQztSlRd__7ElementQyd__AFRtzlF"
  where silElements(type) == "$0":
    return silElements(source).map { elements in
      SilEffect(
        trap: "$1 < 0 \\/ $1 > Len($2)", message: rangeMessage,
        writes: [2: "SilSplice($2, $1, $1, \(elements))"])
    }
  default: return nil
  }
}

/// What the functions of a ReversedCollection do. `type` is the type of its base, and an index is one
/// into the base, just after the element. The values have the fields that they have in Swift, because
/// the compiler can put code that reads them in the program.
func silReversedEffect(_ symbol: String, type: String) -> SilEffect? {
  let prefix = "@$ss18ReversedCollectionV"
  guard symbol.hasPrefix(prefix), isArrayType(type) || isSilText(type) else { return nil }
  let moved = "($0.base - $1)"
  let isTooFar =
    "$1 = \(silInteger(Int.min)) \\/ \(moved) < \(silInteger(Int.min)) \\/ \(moved) > \(silInteger(Int.max))"
  let effect: SilEffect
  switch symbol.dropFirst(prefix.count) {
  case "12makeIteratorAB0D0Vyx_GyF":
    let elements = isArrayType(type) ? "$0._base" : "SilCharacters($0._base)"
    return SilEffect(
      result: "[_base |-> \(elements), _position |-> Len(\(elements))]")
  case "8IteratorV4next7ElementQzSgyF":
    return SilEffect(
      result:
        "(IF $0._position = 0 THEN [t |-> \"none\"] ELSE [t |-> \"some\", v |-> $0._base[$0._position]])",
      writes: [0: "(IF $0._position = 0 THEN $0 ELSE [$0 EXCEPT !._position = @ - 1])"])
  case "10startIndexAB0D0Vyx_Gvg": effect = SilEffect(result: "[base |-> Len($0._base)]")
  case "8endIndexAB0D0Vyx_Gvg": effect = SilEffect(result: "[base |-> 0]")
  case "5index5afterAB5IndexVyx_GAG_tF": effect = SilEffect(result: "[base |-> $0.base - 1]")
  case "5index6beforeAB5IndexVyx_GAG_tF": effect = SilEffect(result: "[base |-> $0.base + 1]")
  case "5index_8offsetByAB5IndexVyx_GAG_SitF":
    effect = SilEffect(
      trap: isTooFar, message: "arithmetic overflow", result: "[base |-> \(moved)]")
  case "5index_8offsetBy07limitedE0AB5IndexVyx_GSgAH_SiAHtF":
    let left = "($0.base - $2.base)"
    let isPast = "(IF $1 < 0 THEN \(left) <= 0 /\\ $1 < \(left) ELSE \(left) >= 0 /\\ \(left) < $1)"
    effect = SilEffect(
      trap: "~\(isPast) /\\ (\(isTooFar))", message: "arithmetic overflow",
      result:
        "(IF \(isPast) THEN [t |-> \"none\"] ELSE [t |-> \"some\", v |-> [base |-> \(moved)]])")
  case "8distance4from2toSiAB5IndexVyx_G_AHtF":
    effect = SilEffect(result: "($0.base - $1.base)")
  case "5IndexV1loiySbADyx_G_AFtFZ":
    return SilEffect(result: "($0.base > $1.base)")
  case "5IndexV2eeoiySbADyx_G_AFtFZ":
    return SilEffect(result: "($0.base = $1.base)")
  case "y7ElementQzAB5IndexVyx_Gcig":
    effect = SilEffect(
      trap: "$0.base < 1 \\/ $0.base > Len($1._base)", message: "Index out of range",
      result: "$1._base[$0.base]")
  case "8reversedxyF", "5_basexvg": return SilEffect(result: "$0._base")
  default: return nil
  }
  return isArrayType(type)
    ? effect
    : SilEffect(refuse: "TRUE", refusal: "tla-swift can't model the indices of reversed text")
}
