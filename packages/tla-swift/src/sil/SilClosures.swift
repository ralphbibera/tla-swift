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
  enum Unordered { case contains, allSatisfy, filter, mapValues }
  var unordered: Unordered?

  func unorderedElements(_ type: String) -> String? {
    guard let unordered else { return nil }
    if unordered == .filter || unordered == .mapValues || type.hasPrefix("Set<") { return "$0" }
    if type.hasPrefix("Dictionary<"), type.hasSuffix(">.Values") {
      return "{($0).silDictionary[silKey] : silKey \\in DOMAIN ($0).silDictionary}"
    }
    return nil
  }
}

func silClosureLoop(_ symbol: String) -> SilClosureLoop? {
  switch symbol {
  case "@$sSlsE3mapySayqd__Gqd__7ElementQzqd_0_YKXEqd_0_YKs5ErrorRd_0_r0_lF",
    "@$sSlsE3mapySayqd__Gqd__7ElementQzKXEKlF", "@$sSTsE3mapySayqd__Gqd__7ElementQzKXEKlF":
    return SilClosureLoop(start: "<<>>", next: "Append(silAnswer, silOne)")
  case "@$ss14_ArrayProtocolPsE6filterySay7ElementQzGSbAEqd__YKXEqd__YKs5ErrorRd__lF",
    "@$ss14_ArrayProtocolPsE6filterySay7ElementQzGSbAEKXEKF",
    "@$sSTsE6filterySay7ElementQzGSbACKXEKF":
    return SilClosureLoop(
      start: "<<>>", next: "IF silOne THEN Append(silAnswer, silItem) ELSE silAnswer")
  case "@$sSTsE10compactMapySayqd__Gqd__Sg7ElementQzKXEKlF":
    return SilClosureLoop(
      start: "<<>>",
      next: "IF silOne.t = \"some\" THEN Append(silAnswer, silOne.v) ELSE silAnswer")
  case "@$sSTsE6reduceyqd__qd___qd__qd___7ElementQztKXEtKlF":
    return SilClosureLoop(start: "$initial", next: "silOne", takesAnswer: true)
  case "@$sSTsE8contains5whereS2b7ElementQzKXE_tKF":
    return SilClosureLoop(
      start: "FALSE", next: "FALSE", stop: "silOne", early: "TRUE", unordered: .contains)
  case "@$sSTsE10allSatisfyyS2b7ElementQzKXEKF":
    return SilClosureLoop(
      start: "TRUE", next: "TRUE", stop: "~silOne", early: "FALSE", unordered: .allSatisfy)
  case "@$sSh6filteryShyxGSbxqd__YKXEqd__YKs5ErrorRd__lF", "@$sSh6filteryShyxGSbxKXEKF":
    return SilClosureLoop(start: "{}", next: "silAnswer", unordered: .filter)
  case "@$sSD9mapValuesySDyxqd__Gqd__q_qd_0_YKXEqd_0_YKs5ErrorRd_0_r0_lF",
    "@$sSD9mapValuesySDyxqd__Gqd__q_KXEKlF":
    return SilClosureLoop(start: "{}", next: "silAnswer", unordered: .mapValues)
  case "@$sSTsE5first5where7ElementQzSgSbADKXE_tKF":
    return SilClosureLoop(
      start: "[t |-> \"none\"]", next: "silAnswer", stop: "silOne",
      early: "[t |-> \"some\", v |-> silItem]")
  case "@$sSlsE10firstIndex5where0B0QzSgSb7ElementQzKXE_tKF":
    return SilClosureLoop(
      start: "[t |-> \"none\"]", next: "silAnswer", stop: "silOne",
      early: "[t |-> \"some\", v |-> silAt - 1]")
  case "@$sSTsE7forEachyyy7ElementQzKXEKF": return SilClosureLoop(start: "0", next: "0")
  case "@$sSmsSMRzrlE9removeAll5whereySb7ElementSTQzKXE_tKF":
    return SilClosureLoop(
      start: "<<>>", next: "IF silOne THEN silAnswer ELSE Append(silAnswer, silItem)",
      shouldWriteSource: true)
  default: return nil
  }
}
