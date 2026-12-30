/// A library function that traps, changes its arguments, or depends on its type argument.
/// `$0` is the first argument that is not a result address, before the call.
struct SilEffect {
  var trap: String?
  var message = ""
  var result = "0"
  var writes: [Int: String] = [:]
}

private func elements(_ type: String) -> String? {
  if type.hasPrefix("Array<") || (type.hasPrefix("[") && !type.contains(":")) { return "$0" }
  if type == "Range<Int>" { return "SilCount($0.lowerBound, $0.upperBound - 1)" }
  if type == "ClosedRange<Int>" { return "SilCount($0.lowerBound, $0.upperBound)" }
  return nil
}

func silEffect(_ symbol: String, type: String) -> SilEffect? {
  switch symbol {
  case "@$ss27_finalizeUninitializedArrayySayxGABnlF": return SilEffect(result: "$0")
  case "@$sSlss16IndexingIteratorVyxG0B0RtzrlE04makeB0ACyF":
    return elements(type).map { SilEffect(result: $0) }
  case "@$ss16IndexingIteratorV4next7ElementQzSgyF":
    guard elements(type) != nil else { return nil }
    return SilEffect(
      result: "(IF Len($0) = 0 THEN [t |-> \"none\"] ELSE [t |-> \"some\", v |-> Head($0)])",
      writes: [0: "(IF Len($0) = 0 THEN $0 ELSE Tail($0))"])
  case "@$sSa5countSivg": return SilEffect(result: "Len($0)")
  case "@$sSayxSicig":
    return SilEffect(
      trap: "$0 < 0 \\/ $0 >= Len($1)", message: "Index out of range", result: "$1[$0 + 1]")
  case "@$sSa6appendyyxnF": return SilEffect(writes: [1: "Append($1, $0)"])
  case "@$sSa6remove2atxSi_tF":
    return SilEffect(
      trap: "$0 < 0 \\/ $0 >= Len($1)", message: "Index out of range", result: "$1[$0 + 1]",
      writes: [1: "(SubSeq($1, 1, $0) \\o SubSeq($1, $0 + 2, Len($1)))"])
  case "@$sSa6insert_2atyxn_SitF":
    return SilEffect(
      trap: "$1 < 0 \\/ $1 > Len($2)", message: "Array index is out of range",
      writes: [2: "(SubSeq($2, 1, $1) \\o <<$0>> \\o SubSeq($2, $1 + 1, Len($2)))"])
  case "@$sSmsE11removeFirst7ElementQzyF" where type.hasPrefix("Array<"):
    return SilEffect(
      trap: "Len($0) = 0", message: "Can't remove first element from an empty collection",
      result: "Head($0)", writes: [0: "Tail($0)"])
  case "@$sSmsSKRzrlE10removeLast7ElementQzyF" where type.hasPrefix("Array<"):
    return SilEffect(
      trap: "Len($0) = 0", message: "Can't remove last element from an empty collection",
      result: "$0[Len($0)]", writes: [0: "SubSeq($0, 1, Len($0) - 1)"])
  case "@$sSlsE7isEmptySbvg" where type.hasPrefix("Array<"): return SilEffect(result: "(Len($0) = 0)")
  case "@$ss4swapyyxz_xztRi_zlF": return SilEffect(writes: [0: "$1", 1: "$0"])
  case "@$ss3eeeoiySbyXlSg_ABtF": return SilEffect(result: "($0 = $1)")
  case "@$ss3neeoiySbyXlSg_ABtF": return SilEffect(result: "($0 # $1)")
  default: return nil
  }
}
