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
  case "@$sSlsE3mapySayqd__Gqd__7ElementQzqd_0_YKXEqd_0_YKs5ErrorRd_0_r0_lF",
    "@$sSTsE3mapySayqd__Gqd__7ElementQzqd_0_YKXEqd_0_YKs5ErrorRd_0_r0_lF",
    "@$sSlsE3mapySayqd__Gqd__7ElementQzKXEKlF", "@$sSTsE3mapySayqd__Gqd__7ElementQzKXEKlF":
    return SilClosureLoop(start: "<<>>", next: "Append(silAnswer, silOne)")
  case "@$ss14_ArrayProtocolPsE6filterySay7ElementQzGSbAEqd__YKXEqd__YKs5ErrorRd__lF",
    "@$ss14_ArrayProtocolPsE6filterySay7ElementQzGSbAEKXEKF",
    "@$sSTsE6filterySay7ElementQzGSbACqd__YKXEqd__YKs5ErrorRd__lF",
    "@$sSTsE6filterySay7ElementQzGSbACKXEKF":
    return SilClosureLoop(
      start: "<<>>", next: "IF silOne THEN Append(silAnswer, silItem) ELSE silAnswer")
  case "@$sSTsE10compactMapySayqd__Gqd__Sg7ElementQzKXEKlF":
    return SilClosureLoop(
      start: "<<>>",
      next: "IF silOne.t = \"some\" THEN Append(silAnswer, silOne.v) ELSE silAnswer")
  case "@$sSTsE6reduceyqd__qd___qd__qd___7ElementQztKXEtKlF":
    return SilClosureLoop(
      start: "$initial", next: "silOne", takesAnswer: true, unordered: .reduce)
  case "@$sSTsE6reduce4into_qd__qd__n_yqd__z_7ElementQztKXEtKlF":
    return SilClosureLoop(
      start: "$initial", next: "silOne", takesAnswer: true, unordered: .reduce, changesAnswer: true)
  case "@$sSTsE7flatMapySay7ElementQyd__Gqd__ABQzKXEKSTRd__lF":
    return SilClosureLoop(start: "<<>>", next: "(silAnswer \\o $segment)")
  case "@$sSmsE6filteryxSb7ElementQzqd__YKXEqd__YKs5ErrorRd__lF",
    "@$sSmsE6filteryxSb7ElementQzKXEKF":
    return SilClosureLoop(
      start: "\"\"", next: "IF silOne THEN silAnswer \\o silItem ELSE silAnswer", isText: true)
  case "@$sSmsE9removeAll5whereySb7ElementQzKXE_tKF":
    return SilClosureLoop(
      start: "\"\"", next: "IF silOne THEN silAnswer ELSE silAnswer \\o silItem",
      shouldWriteSource: true, isText: true)
  case "@$sSlsE6prefix5while11SubSequenceQzSb7ElementQzKXE_tKF":
    return SilClosureLoop(start: "0", next: "silAt", stop: "~silOne", cut: .prefix)
  case "@$sSlsE4drop5while11SubSequenceQzSb7ElementQzKXE_tKF":
    return SilClosureLoop(start: "0", next: "silAt", stop: "~silOne", cut: .drop)
  case "@$sSKsE4last5where7ElementQzSgSbADKXE_tKF":
    return SilClosureLoop(
      start: "[t |-> \"none\"]", next: "silAnswer", stop: "silOne",
      early: "[t |-> \"some\", v |-> silItem]", isReversed: true)
  case "@$sSKsE9lastIndex5where0B0QzSgSb7ElementQzKXE_tKF":
    return SilClosureLoop(
      start: "[t |-> \"none\"]", next: "silAnswer", stop: "silOne",
      early: "[t |-> \"some\", v |-> Len(silItems) - silAt]", isReversed: true)
  case "@$sSD6filterySDyxq_GSbx3key_q_5valuet_tqd__YKXEqd__YKs5ErrorRd__lF",
    "@$sSD6filterySDyxq_GSbx3key_q_5valuet_tKXEKF":
    return SilClosureLoop(start: "{}", next: "silAnswer", unordered: .filterPairs)
  case "@$sSD16compactMapValuesySDyxqd__Gqd__Sgq_KXEKlF":
    return SilClosureLoop(start: "{}", next: "silAnswer", unordered: .compactMapValues)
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
      early: "[t |-> \"some\", v |-> silItem]", unordered: .first)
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

/// A library function that orders or combines elements with a closure, which may run any number of
/// times and so must not change anything.
enum SilPureCall: Equatable {
  case sorted, sort
  case first(isMax: Bool)
  case merge, merging, mergeDictionary, mergingDictionary
  case fromPairs, fromUniquePairs, grouping
  case defaultValue
}

let silPureCalls: [String: SilPureCall] = [
  "@$sSTsE6sorted2bySay7ElementQzGSbAD_ADtKXE_tKF": .sorted,
  "@$sSMsSkRzrlE4sort2byySb7ElementSTQz_ADtKXE_tKF": .sort,
  "@$sSTsE3min2by7ElementQzSgSbAD_ADtKXE_tKF": .first(isMax: false),
  "@$sSTsE3max2by7ElementQzSgSbAD_ADtKXE_tKF": .first(isMax: true),
  "@$sSD5merge_16uniquingKeysWithySDyxq_Gn_q_q__q_tqd__YKXEtqd__YKs5ErrorRd__lF": .mergeDictionary,
  "@$sSD5merge_16uniquingKeysWithyqd__n_q_q__q_tqd_0_YKXEtqd_0_YKSTRd__s5ErrorRd_0_x_q_t7ElementRtd__r0_lF":
    .merge,
  "@$sSD7merging_16uniquingKeysWithSDyxq_GACn_q_q__q_tqd__YKXEtqd__YKs5ErrorRd__lF":
    .mergingDictionary,
  "@$sSD7merging_16uniquingKeysWithSDyxq_Gqd__n_q_q__q_tqd_0_YKXEtqd_0_YKSTRd__s5ErrorRd_0_x_q_t7ElementRtd__r0_lF":
    .merging,
  "@$sSD_16uniquingKeysWithSDyxq_Gqd__n_q_q__q_tqd_0_YKXEtqd_0_YKcSTRd__s5ErrorRd_0_x_q_t7ElementRtd__r0_lufC":
    .fromPairs,
  "@$sSD20uniqueKeysWithValuesSDyxq_Gqd__n_tcSTRd__x_q_t7ElementRtd__lufC": .fromUniquePairs,
  "@$sSD8grouping2bySDyxSay7ElementQyd__GGqd__n_xADqd_0_YKXEtqd_0_YKcAERs_STRd__s5ErrorRd_0_r0_lufC":
    .grouping,
  "@$sSD_7defaultq_x_q_yXKtcig": .defaultValue,
]
