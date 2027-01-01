/// A String and a Substring are TLA+ strings, a Character is a string of length one, and a
/// String.Index is the number of bytes before it, or a `SwiftTextIndex` outside ASCII. Characters are counted only in text where
/// each of them is one ASCII code, and other text stops the check.
let silStringModule = #"""
  SilText(s) ==
    IF SilCanCountString(s) THEN s
    ELSE Assert(FALSE, "tla-swift can't model the characters of a String outside ASCII without CRLF")
  SilCharacters(s) == LET text == SilText(s) IN [silI \in 1..Len(text) |-> SubSeq(text, silI, silI)]
  RECURSIVE SilJoin(_, _)
  SilJoin(parts, separator) ==
    IF Len(parts) = 0 THEN "" ELSE IF Len(parts) = 1 THEN parts[1]
    ELSE Head(parts) \o separator \o SilJoin(Tail(parts), separator)
  SilFind(s, part, from) ==
    LET found == {silI \in from..(Len(s) - Len(part) + 1) : SubSeq(s, silI, silI + Len(part) - 1) = part}
    IN IF found = {} THEN 0 ELSE CHOOSE silI \in found : \A silJ \in found : silI <= silJ
  RECURSIVE SilComponents(_, _)
  SilComponents(s, separator) ==
    LET at == IF Len(separator) = 0 THEN 0 ELSE SilFind(s, separator, 1)
    IN IF at = 0 THEN <<s>>
       ELSE <<SubSeq(s, 1, at - 1)>> \o SilComponents(SubSeq(s, at + Len(separator), Len(s)), separator)
  RECURSIVE SilComponentsIn(_, _, _)
  SilComponentsIn(s, set, at) ==
    IF at > Len(s) THEN <<s>>
    ELSE IF SubSeq(s, at, at) \in set THEN <<SubSeq(s, 1, at - 1)>> \o SilComponentsIn(SubSeq(s, at + 1, Len(s)), set, 1)
    ELSE SilComponentsIn(s, set, at + 1)
  RECURSIVE SilSplitFrom(_, _, _, _, _, _)
  SilSplitFrom(s, separator, limit, omits, start, at) ==
    LET rest == SubSeq(s, start, Len(s))
        last == IF Len(rest) = 0 /\ omits THEN <<>> ELSE <<rest>>
    IN IF limit = 0 \/ at > Len(s) THEN last
       ELSE IF SubSeq(s, at, at) # separator THEN SilSplitFrom(s, separator, limit, omits, start, at + 1)
       ELSE IF at = start /\ omits THEN SilSplitFrom(s, separator, limit, omits, at + 1, at + 1)
       ELSE <<SubSeq(s, start, at - 1)>> \o SilSplitFrom(s, separator, limit - 1, omits, at + 1, at + 1)
  SilSplit(s, separator, limit, omits) == SilSplitFrom(SilText(s), separator, limit, omits, 1, 1)
  SilCharacterSet(name) ==
    LET places == CASE name = "whitespaces" -> {1, 5}
          [] name = "newlines" -> 2..4
          [] name = "whitespacesAndNewlines" -> 1..5
          [] name = "decimalDigits" -> 21..30
          [] name = "letters" -> (38..63) \cup (70..95)
          [] name = "alphanumerics" -> (21..30) \cup (38..63) \cup (70..95)
          [] name = "uppercaseLetters" -> 38..63
          [] name = "lowercaseLetters" -> 70..95
    IN {SubSeq(SilAscii, silI, silI) : silI \in places}
  SilScalars(s) == {SubSeq(s, silI, silI) : silI \in 1..Len(s)}
  RECURSIVE SilTrimStart(_, _)
  SilTrimStart(s, set) == IF Len(s) > 0 /\ SubSeq(s, 1, 1) \in set THEN SilTrimStart(SubSeq(s, 2, Len(s)), set) ELSE s
  RECURSIVE SilTrimEnd(_, _)
  SilTrimEnd(s, set) == IF Len(s) > 0 /\ SubSeq(s, Len(s), Len(s)) \in set THEN SilTrimEnd(SubSeq(s, 1, Len(s) - 1), set) ELSE s
  SilAsciiCode(c) == LET at == SilCode(SilText(c)) IN IF at <= 4 THEN <<9, 10, 12, 13>>[at] ELSE at + 27
  SilUtf8(s) ==
    [silI \in 1..Len(s) |->
      LET one == SubSeq(s, silI, silI)
      IN IF one \in SilCountCharacters THEN SilAsciiCode(one)
         ELSE Assert(FALSE, "tla-swift can't model the bytes of this String")]
  SilFromBytes(bytes) ==
    SilJoin([silI \in 1..Len(bytes) |->
      LET found == {silC \in SilCountCharacters : SilAsciiCode(silC) = bytes[silI]}
      IN IF found = {} THEN Assert(FALSE, "tla-swift can't model text made of these bytes")
         ELSE CHOOSE silC \in found : TRUE], "")
  SilRadixDigits == "0123456789abcdefghijklmnopqrstuvwxyz"
  SilRadixDigit(c, radix) ==
    LET found == {silI \in 1..radix : SubSeq(SilRadixDigits, silI, silI) = SilChangeCase(c, FALSE)}
    IN IF found = {} THEN -1 ELSE (CHOOSE silI \in found : TRUE) - 1
  RECURSIVE SilParseDigits(_, _, _, _, _)
  SilParseDigits(s, at, radix, sign, value) ==
    IF at > Len(s) THEN [t |-> "some", v |-> value]
    ELSE LET digit == sign * SilRadixDigit(SubSeq(s, at, at), radix)
         IN IF SilMulOver(value, radix) THEN SilNone
            ELSE IF SilAddOver(value * radix, digit) THEN SilNone
            ELSE SilParseDigits(s, at + 1, radix, sign, value * radix + digit)
  SilParseInteger(text, radix, bits, isSigned) ==
    LET s == SilText(text)
        first == IF Len(s) = 0 THEN "" ELSE SubSeq(s, 1, 1)
        from == IF first \in {"+", "-"} THEN 2 ELSE 1
        sign == IF first = "-" THEN -1 ELSE 1
        isNumber == Len(s) >= from /\ \A silI \in from..Len(s) : SilRadixDigit(SubSeq(s, silI, silI), radix) >= 0
        parsed == SilParseDigits(s, from, radix, sign, 0)
    IN IF ~isNumber THEN SilNone
       ELSE IF parsed.t = "none" THEN
         (IF isSigned \/ bits < 64 \/ sign < 0 THEN SilNone
          ELSE Assert(FALSE, "tla-swift can't model reading an unsigned integer this large"))
       ELSE IF isSigned THEN (IF bits = 64 \/ SilIn(parsed.v, bits) THEN parsed ELSE SilNone)
       ELSE IF parsed.v < 0 THEN SilNone
       ELSE IF bits = 64 THEN parsed
       ELSE IF parsed.v >= SilPower(bits) THEN SilNone ELSE [t |-> "some", v |-> SilNarrow(parsed.v, bits)]
  SilTypeName(name, isQualified) ==
    LET parts == SilComponents(name, ".")
    IN IF isQualified \/ ~(SilScalars(name) \subseteq (SilCharacterSet("alphanumerics") \cup {"_", "."}))
       THEN Assert(FALSE, "tla-swift can't model the name of this type")
       ELSE parts[Len(parts)]
  """#

/// The same operators for a program with text outside ASCII. `Len`, `SubSeq` and `\\o` then work with
/// the Characters of Swift, and the operators that `swiftTextOperators` names run in the checker.
let silUnicodeStringModule =
  silStringModule
  .replacingOnce("LET text == SilText(s) IN", with: "LET text == s IN")
  .replacingOnce("SilSplitFrom(SilText(s)", with: "SilSplitFrom(s")
  .replacingOccurrences(of: "LET s == SilText(text)", with: "LET s == text")
  .replacingOnce(
    "LET found == {silI \\in 1..radix",
    with: "IF c \\notin SilCountCharacters THEN -1 ELSE LET found == {silI \\in 1..radix"
  )
  .replacingOnce(silBytesOperator, with: "SilUtf8(s) == SilTextBytes(s)")

/// What the module needs the checker for. Without it the first assumption fails.
let silUnicodeTextModule = #"""
  ASSUME Len("\r\n") = 1
  SilNotInTlc == Assert(FALSE, "only tla-swift can evaluate this operator")
  SilTextLess(a, b) == SilNotInTlc
  SilTextBytes(s) == SilNotInTlc
  SilTextSize(s) == SilNotInTlc
  SilTextCount(s, index) == SilNotInTlc
  SilTextIndex(s, count) == SilNotInTlc
  SilTextAlign(s, index) == SilNotInTlc
  SilTextAt(s, index) == SilNotInTlc
  SilTextPart(s, from, to) == SilNotInTlc
  SilTextPlace(index) == index \div 128
  SilTextByte(place) == place * 128
  SilTextEnd(s) == SilTextByte(SilTextSize(s)) + 1
  SilTextFound(s, found) ==
    IF found.t = "none" THEN found ELSE [t |-> "some", v |-> SilTextIndex(s, found.v)]
  SilTextRange(found) ==
    IF found.t = "none" THEN found
    ELSE [t |-> "some", v |-> [lowerBound |-> SilTextByte(found.v.lowerBound) + 1,
      upperBound |-> SilTextByte(found.v.upperBound) + 1]]
  SilTextAfter(s, index) == SilTextIndex(s, SilTextCount(s, index) + 1)
  SilTextReplace(s, from, to, new) ==
    SilTextPart(s, 0, from) \o new \o SilTextPart(s, to, SilTextEnd(s))
  SilTextLeaves(s, index, distance) ==
    LET count == SilTextCount(s, index) IN distance < -count \/ distance > Len(s) - count
  SilTextStops(s, index, distance, limit) ==
    LET count == SilTextCount(s, index)
        from == SilTextPlace(index)
        to == SilTextPlace(limit)
    IN IF distance < 0
       THEN to <= from /\ (distance < -count \/ SilTextPlace(SilTextIndex(s, count + distance)) < to)
       ELSE from <= to /\ to <= SilTextSize(s) /\ distance > SilTextCount(s, SilTextByte(to)) - count
  SilTextCase(s, upper) == SilNotInTlc
  SilTextIs(c, name) == SilNotInTlc
  SilTextNumber(c) == SilNotInTlc
  SilTextCode(c) == SilNotInTlc
  """#

private let silBytesOperator = #"""
  SilUtf8(s) ==
    [silI \in 1..Len(s) |->
      LET one == SubSeq(s, silI, silI)
      IN IF one \in SilCountCharacters THEN SilAsciiCode(one)
         ELSE Assert(FALSE, "tla-swift can't model the bytes of this String")]
  """#

private let refusal =
  "tla-swift can't model the characters of a String outside ASCII without CRLF"

/// A CharacterSet holds only the characters that the model knows.
private let notScalars = "~(SilScalars($1) \\subseteq SilCountCharacters)"

func isSilText(_ type: String) -> Bool { type == "String" || type == "Substring" }

/// The text of a value in an interpolation or `String(_:)`.
func silInterpolated(_ type: String) -> String? {
  if ["String", "Substring", "Character"].contains(type) { return "$0" }
  if ["Double", "CGFloat"].contains(type) { return "SilFloatText($0, 64)" }
  if type == "Float" { return "SilFloatText($0, 32)" }
  if type == "Bool" { return "(IF $0 THEN \"true\" ELSE \"false\")" }
  guard let bits = integerBitWidth(type) else { return nil }
  return type.hasPrefix("U") ? "SilUIntToString($0, \(bits))" : "SilIntToString($0)"
}

private func countable(
  _ arguments: [Int], _ result: String, trap: String? = nil, _ message: String = "",
  writes: [Int: String] = [:], isExact: Bool = true
) -> SilEffect {
  let checked = arguments.map { "~SilCanCountString($\($0))" }.joined(separator: " \\/ ")
  return SilEffect(
    trap: trap, message: message, refuse: checked, refusal: refusal, countsCharacters: isExact,
    result: result, writes: writes)
}

private func some(_ value: String) -> String { "[t |-> \"some\", v |-> \(value)]" }

private let outsideBytes = "tla-swift can't model an index outside the bytes of a String"
private let outOfBounds = "String index is out of bounds"

/// What a function of a String does in a program with text outside ASCII, where that differs.
func silUnicodeEffect(_ symbol: String, type: String, source: String) -> SilEffect? {
  if let effect = silUnicodeIndexEffect(symbol, type: type, source: source) { return effect }
  switch symbol {
  case "@$sSS8UTF8ViewV5countSivg": return SilEffect(result: "SilTextSize($0)")
  case "@$sSJ16wholeNumberValueSiSgvg":
    return SilEffect(
      result: "(IF SilTextNumber($0) < 0 THEN SilNone ELSE \(some("SilTextNumber($0)")))")
  case "@$sSJ10asciiValues5UInt8VSgvg":
    return SilEffect(
      result: "(IF SilTextCode($0) < 0 THEN SilNone ELSE \(some("SilTextCode($0)")))")
  default: break
  }
  guard var effect = silEffect(symbol, type: type, source: source) else { return nil }
  let property = symbol.dropFirst(6).drop { $0.isNumber }.dropLast(4)
  if symbol.hasPrefix("@$sSJ"), symbol.hasSuffix("Sbvg"), property.hasPrefix("is") {
    return SilEffect(result: "SilTextIs($0, \"\(property)\")")
  }
  // These compare the elements as the model holds them, and equal indexes can differ there.
  if type.contains("String.Index") || source.contains("String.Index"),
    ["SQ", "SL", "SH", "@$sSh", "@$sSD"].contains(where: symbol.contains)
  {
    effect.refuse = "TRUE"
    effect.refusal =
      "tla-swift can't model a collection that compares a String.Index outside ASCII or with a CRLF pair"
    return effect
  }
  if effect.countsCharacters {
    effect.refuse = nil
  } else if symbol.hasPrefix("(extension in Foundation)"), let name = silFoundationName(symbol) {
    // Foundation also looks at the scalars inside a Character, and not in the same way everywhere.
    let texts = name.hasPrefix("range") || name.hasPrefix("replacing") ? [4] : [1]
    let checks = (effect.refuse.map { [$0] } ?? []) + texts.map { "~SilCanCountString($\($0))" }
    effect.refuse = checks.joined(separator: " \\/ ")
    effect.refusal = "tla-swift can't model \(name) outside ASCII"
    if name == "String.range" { effect.result = "SilTextRange(\(effect.result))" }
  }
  return effect
}

/// The name in `(extension in Foundation):StringProtocol.contains<A>(A1) -> Bool`.
private func silFoundationName(_ symbol: String) -> String? {
  guard let start = symbol.range(of: "StringProtocol.") else { return nil }
  return "String." + symbol[start.upperBound...].prefix { $0.isLetter }
}

/// `type` and `source` are the first two generic arguments of the call.
func silStringEffect(_ symbol: String, type: String, source: String) -> SilEffect? {
  if let effect = silStringIndexEffect(symbol, type: type, source: source) { return effect }
  if let effect = silCharacterEffect(symbol) { return effect }
  switch symbol {
  case "@$sSS9hasPrefixySbSSF", "@$sSysE9hasPrefixySbqd__SyRd__lF":
    return countable([0, 1], "(Len($1) >= Len($0) /\\ SubSeq($1, 1, Len($0)) = $0)")
  case "@$sSS9hasSuffixySbSSF", "@$sSysE9hasSuffixySbqd__SyRd__lF":
    return countable(
      [0, 1], "(Len($1) >= Len($0) /\\ SubSeq($1, Len($1) - Len($0) + 1, Len($1)) = $0)")
  // Foundation finds nothing when it looks for an empty string, and the standard library does.
  case "(extension in Foundation):StringProtocol.contains<A where A1: StringProtocol>(A1) -> Bool":
    return countable([0, 1], "(Len($0) > 0 /\\ SilFind($1, $0, 1) # 0)", isExact: false)
  case "@$sSy17_StringProcessingE8containsySbSSF", "@$sSy17_StringProcessingE8containsySbSsF":
    return countable([0, 1], "(SilFind($1, $0, 1) # 0)")
  case "(extension in Foundation):StringProtocol.localizedCaseInsensitiveContains<A where A1: StringProtocol>(A1) -> Bool":
    // Whether i and I are the same letter depends on the language of the device.
    var effect = countable(
      [0, 1],
      "(Len($0) > 0 /\\ SilFind(SilChangeCase($1, FALSE), SilChangeCase($0, FALSE), 1) # 0)",
      isExact: false)
    effect.refuse? += " \\/ {\"i\", \"I\"} \\cap SilScalars($0) # {}"
    effect.refusal =
      "tla-swift can't model localizedCaseInsensitiveContains with the letter i or text outside ASCII without CRLF"
    return effect
  case "(extension in Foundation):StringProtocol.range<A where A1: StringProtocol>(of: A1, options: __C.NSStringCompareOptions, range: Range<String.Index>?, locale: Foundation.Locale?) -> Range<String.Index>?"
  where type == "String":
    let found =
      "[lowerBound |-> SilFind($4, $0, 1) - 1, upperBound |-> SilFind($4, $0, 1) - 1 + Len($0)]"
    var effect = countable(
      [0, 4], "(IF Len($0) = 0 \\/ SilFind($4, $0, 1) = 0 THEN SilNone ELSE \(some(found)))",
      isExact: false)
    effect.refuse? +=
      " \\/ $2.t # \"none\" \\/ $3.t # \"none\""
    effect.defaults = [1]
    effect.refusal =
      "tla-swift can't model range(of:) with options, a range, a locale or text outside ASCII without CRLF"
    return effect
  case "@$ss21_findStringSwitchCase5cases6stringSiSays06StaticB0VG_SStF":
    return SilEffect(
      result: "(LET at == SilIndexOf($0, $1, FALSE) IN IF at.t = \"none\" THEN -1 ELSE at.v)")
  case "(extension in Foundation):StringProtocol.components<A where A1: StringProtocol>(separatedBy: A1) -> [String]":
    return countable([0, 1], "SilComponents($1, $0)", isExact: false)
  case "(extension in Foundation):StringProtocol.components(separatedBy: Foundation.CharacterSet) -> [String]":
    return SilEffect(
      refuse: notScalars, refusal: refusal, result: "SilComponentsIn($1, $0, 1)")
  case "(extension in Foundation):StringProtocol.trimmingCharacters(in: Foundation.CharacterSet) -> String":
    return SilEffect(
      refuse: notScalars, refusal: refusal, result: "SilTrimEnd(SilTrimStart($1, $0), $0)")
  case "default argument 2 of (extension in Foundation):StringProtocol.replacingOccurrences<A, B where A1: StringProtocol, B1: StringProtocol>(of: A1, with: B1, options: __C.NSStringCompareOptions, range: Range<String.Index>?) -> String",
    "default argument 1 of (extension in Foundation):StringProtocol.range<A where A1: StringProtocol>(of: A1, options: __C.NSStringCompareOptions, range: Range<String.Index>?, locale: Foundation.Locale?) -> Range<String.Index>?":
    return SilEffect(result: silDefaultArgument)
  case "(extension in Foundation):StringProtocol.replacingOccurrences<A, B where A1: StringProtocol, B1: StringProtocol>(of: A1, with: B1, options: __C.NSStringCompareOptions, range: Range<String.Index>?) -> String":
    var effect = countable([0, 4], "SilJoin(SilComponents($4, $0), $1)", isExact: false)
    effect.refuse? += " \\/ $3.t # \"none\""
    effect.defaults = [2]
    effect.refusal =
      "tla-swift can't model replacingOccurrences with options, a range or text outside ASCII without CRLF"
    return effect
  case "@$sSlsSQ7ElementRpzrlE5split9separator9maxSplits25omittingEmptySubsequencesSay11SubSequenceQzGAB_SiSbtFfA0_":
    return SilEffect(result: "SilMax")
  case "@$sSlsSQ7ElementRpzrlE5split9separator9maxSplits25omittingEmptySubsequencesSay11SubSequenceQzGAB_SiSbtFfA1_":
    return SilEffect(result: "TRUE")
  case "@$sSlsSQ7ElementRpzrlE5split9separator9maxSplits25omittingEmptySubsequencesSay11SubSequenceQzGAB_SiSbtF"
  where isSilText(type):
    return SilEffect(
      trap: "$1 < 0", message: "Must take zero or more splits", result: "SilSplit($3, $0, $1, $2)")
  case "@$sSKsSS7ElementRtzrlE6joined9separatorS2S_tF",
    "@$sSTsSy7ElementRpzrlE6joined9separatorS2S_tF":
    return silElements(type).map {
      SilEffect(result: "SilJoin(\($0.replacingOccurrences(of: "$0", with: "$1")), $0)")
    }
  case "@$sSKsSS7ElementRtzrlE6joined9separatorS2S_tFfA_",
    "@$sSTsSy7ElementRpzrlE6joined9separatorS2S_tFfA_":
    return SilEffect(result: "\"\"")

  case "@$sSS1poiyS2S_SStFZ": return SilEffect(result: "($0 \\o $1)")
  case "@$sSS2peoiyySSz_SStFZ": return SilEffect(writes: [0: "($0 \\o $1)"])
  case "@$sSS6appendyySJF", "@$sSS6append10contentsOfySS_tF", "@$sSS6append10contentsOfySs_tF":
    return SilEffect(writes: [1: "($1 \\o $0)"])
  case "@$sSS6append10contentsOfyx_tSTRzSJ7ElementRtzlF":
    return silJoined(type, 0).map { SilEffect(writes: [1: "($1 \\o \($0))"]) }
  case "@$sSmsE1poiyxx_qd__tSmRd__7ElementQyd__ABRtzlFZ",
    "@$sSmsE1poiyxx_qd__tSTRd__7ElementQyd__ABRtzlFZ"
  where isSilText(type):
    return silJoined(source, 1).map { SilEffect(result: "($0 \\o \($0))") }
  case "@$sSmsE2peoiyyxz_qd__tSTRd__7ElementQyd__ABRtzlFZ" where isSilText(type):
    return silJoined(source, 1).map { SilEffect(writes: [0: "($0 \\o \($0))"]) }
  case "@$sSSySSSshcfC", "@$sSSySSSJcfC", "@$sSSySSSscfC": return SilEffect(result: "$0")
  case "@$sSSySSxcSTRzSJ7ElementRtzlufC":
    return silJoined(type, 0).map { SilEffect(result: $0) }
  case "@$sSzsE11descriptionSSvg", "@$sSSySSxcs25LosslessStringConvertibleRzlufC",
    "@$sSS10describingSSx_tcs23CustomStringConvertibleRzlufC",
    "@$sSS10describingSSx_tcs23CustomStringConvertibleRzs20TextOutputStreamableRzlufC":
    return silInterpolated(type).map { SilEffect(result: $0) }
  case "@$sSS9repeating5countS2S_SitcfC", "@$sSS9repeating5countSSSJ_SitcfC":
    return SilEffect(
      trap: "$1 < 0", message: "Negative count not allowed",
      result: "SilJoin([silI \\in 1..$1 |-> $0], \"\")")

  case "@$sSs7isEmptySbvg": return SilEffect(result: "(Len($0) = 0)")
  case "@$sSlsE7isEmptySbvg" where isSilText(type): return SilEffect(result: "(Len($0) = 0)")
  case "@$sSlsE5countSivg" where isSilText(type): return countable([0], "Len($0)")
  case "@$sSlsE5first7ElementQzSgvg" where isSilText(type):
    return countable([0], "(IF Len($0) = 0 THEN SilNone ELSE \(some("SubSeq($0, 1, 1)")))")
  case "@$sSKsE4last7ElementQzSgvg" where isSilText(type):
    return countable(
      [0], "(IF Len($0) = 0 THEN SilNone ELSE \(some("SubSeq($0, Len($0), Len($0))")))")
  case "@$sSlsE6prefixy11SubSequenceQzSiF" where isSilText(type):
    return countable(
      [1], "(IF $0 >= Len($1) THEN $1 ELSE SubSeq($1, 1, $0))", trap: "$0 < 0",
      "Can't take a prefix of negative length from a collection")
  case "@$sSKsE6suffixy11SubSequenceQzSiF" where isSilText(type):
    return countable(
      [1], "(IF $0 >= Len($1) THEN $1 ELSE SubSeq($1, Len($1) - $0 + 1, Len($1)))", trap: "$0 < 0",
      "Can't take a suffix of negative length from a collection")
  case "@$sSlsE9dropFirsty11SubSequenceQzSiF" where isSilText(type):
    return countable(
      [1], "(IF $0 >= Len($1) THEN \"\" ELSE SubSeq($1, $0 + 1, Len($1)))", trap: "$0 < 0",
      "Can't drop a negative number of elements from a collection")
  case "@$sSKsE8dropLasty11SubSequenceQzSiF", "@$sSlsE8dropLasty11SubSequenceQzSiF":
    guard isSilText(type) else { return nil }
    return countable(
      [1], "(IF $0 >= Len($1) THEN \"\" ELSE SubSeq($1, 1, Len($1) - $0))", trap: "$0 < 0",
      "Can't drop a negative number of elements from a collection")
  case "@$sSKsE8reverseds18ReversedCollectionVyxGyF" where isSilText(type):
    return SilEffect(result: "SilReverse(SilCharacters($0))")
  case "@$sSS9removeAll15keepingCapacityySb_tFfA_": return SilEffect(result: "FALSE")
  case "@$sSS9removeAll15keepingCapacityySb_tF": return SilEffect(writes: [1: "\"\""])
  case "@$sSmsE11removeFirst7ElementQzyF", "@$sSms11SubSequenceQzRszrlE11removeFirst7ElementQzyF":
    guard isSilText(type) else { return nil }
    return countable(
      [0], "SubSeq($0, 1, 1)", trap: "Len($0) = 0",
      "Can't remove first element from an empty collection", writes: [0: "SubSeq($0, 2, Len($0))"])
  case "@$sSmsSKRzrlE10removeLast7ElementSTQzyF" where isSilText(type):
    return countable(
      [0], "SubSeq($0, Len($0), Len($0))", trap: "Len($0) = 0",
      "Can't remove last element from an empty collection",
      writes: [0: "SubSeq($0, 1, Len($0) - 1)"])
  case "@$sSmsSKRzrlE7popLast7ElementSTQzSgyF" where isSilText(type):
    return countable(
      [0], "(IF Len($0) = 0 THEN SilNone ELSE \(some("SubSeq($0, Len($0), Len($0))")))",
      writes: [0: "(IF Len($0) = 0 THEN $0 ELSE SubSeq($0, 1, Len($0) - 1))"])
  case "@$sSmsE11removeFirstyySiF" where isSilText(type):
    return countable(
      [1], "0", trap: "$0 < 0 \\/ $0 > Len($1)",
      "Can't remove more items from a collection than it contains",
      writes: [1: "SubSeq($1, $0 + 1, Len($1))"])
  case "@$sSmsSKRzrlE10removeLastyySiF" where isSilText(type):
    return countable(
      [1], "0", trap: "$0 < 0 \\/ $0 > Len($1)",
      "Can't remove more items from a collection than it contains",
      writes: [1: "SubSeq($1, 1, Len($1) - $0)"])

  case "@$sSs10lowercasedSSyF", "@$sSs10uppercasedSSyF":
    return countable(
      [0], "SilChangeCase($0, \(symbol == "@$sSs10uppercasedSSyF" ? "TRUE" : "FALSE"))")
  case "@$sSS12makeIteratorSS0B0VyF": return SilEffect(result: "SilCharacters($0)")
  case "@$sSS4utf8SS8UTF8ViewVvg": return SilEffect(result: "$0")
  case "@$sSS8UTF8ViewV5countSivg": return SilEffect(result: "Len($0)")

  case "@$ss17FixedWidthIntegerPsEyxSgSScfC":
    guard let bits = integerBitWidth(type) else { return nil }
    return SilEffect(
      result: "SilParseInteger($0, 10, \(bits), \(type.hasPrefix("U") ? "FALSE" : "TRUE"))")
  case "@$ss17FixedWidthIntegerPsE_5radixxSgqd___SitcSyRd__lufcfA0_":
    return SilEffect(result: "10")
  case "@$ss17FixedWidthIntegerPsE_5radixxSgqd___SitcSyRd__lufC" where isSilText(source):
    guard let bits = integerBitWidth(type) else { return nil }
    return SilEffect(
      trap: "$1 < 2 \\/ $1 > 36", message: "Radix not in range 2...36",
      result: "SilParseInteger($0, $1, \(bits), \(type.hasPrefix("U") ? "FALSE" : "TRUE"))")
  case "@$sSfySfSgSscfC", "@$sSfySfSgSScfC": return SilEffect(result: "SilFloatParsed($0, 32)")
  case "@$sSdySdSgxcSyRzlufC" where isSilText(type):
    return SilEffect(result: "SilFloatParsed($0, 64)")
  case "@$sSdySdSgSscfC", "@$sSdySdSgSScfC": return SilEffect(result: "SilFloatParsed($0, 64)")
  case "@$sSbySbSgSScfC":
    return SilEffect(
      result: "(IF $0 \\in {\"true\", \"false\"} THEN \(some("($0 = \"true\")")) ELSE SilNone)")
  case "@$sSfySfSgxcSyRzlufC" where isSilText(type):
    return SilEffect(result: "SilFloatParsed($0, 32)")
  case "@$sSysE2eeoiySbx_qd__tSyRd__lFZ": return SilEffect(result: "($0 = $1)")

  case "Foundation.CharacterSet.init(charactersIn: String) -> Foundation.CharacterSet":
    return SilEffect(result: "SilScalars($0)")
  case "Foundation.CharacterSet.inverted.getter : Foundation.CharacterSet":
    return SilEffect(result: "(SilCountCharacters \\ $0)")
  default: break
  }
  let sets = "static Foundation.CharacterSet."
  let end = ".getter : Foundation.CharacterSet"
  guard symbol.hasPrefix(sets), symbol.hasSuffix(end) else { return nil }
  let name = symbol.dropFirst(sets.count).dropLast(end.count)
  guard
    [
      "whitespaces", "newlines", "whitespacesAndNewlines", "decimalDigits", "letters",
      "alphanumerics", "uppercaseLetters", "lowercaseLetters",
    ].contains(String(name))
  else { return nil }
  return SilEffect(result: "SilCharacterSet(\"\(name)\")")
}

/// The characters of argument `index` as one string.
private func silJoined(_ type: String, _ index: Int) -> String? {
  if isSilText(type) { return "$\(index)" }
  return silElements(type).map {
    "SilJoin(\($0.replacingOccurrences(of: "$0", with: "$\(index)")), \"\")"
  }
}

private func silStringIndexEffect(_ symbol: String, type: String, source: String) -> SilEffect? {
  func part(_ from: String, _ to: String, trap: String) -> SilEffect {
    countable([1], "SubSeq($1, \(from) + 1, \(to))", trap: trap, "String index is out of bounds")
  }
  switch symbol {
  case "@$sSS10startIndexSS0B0Vvg": return SilEffect(result: "0")
  case "@$sSS8endIndexSS0B0Vvg": return countable([0], "Len($0)")
  case "@$sSS5IndexV1loiySbAB_ABtFZ": return SilEffect(result: "($0 < $1)")
  case "@$sSS5IndexV2eeoiySbAB_ABtFZ": return SilEffect(result: "($0 = $1)")
  case "@$sSS8UTF8ViewV10startIndexSS0D0Vvg": return SilEffect(result: "0")
  case "@$sSS8UTF8ViewV8endIndexSS0D0Vvg": return SilEffect(result: "Len($0)")
  case "@$sSS8UTF8ViewV5index5afterSS5IndexVAF_tF":
    return SilEffect(refuse: "$0 >= Len($1)", refusal: outsideBytes, result: "($0 + 1)")
  case "@$sSS8UTF8ViewV5index6beforeSS5IndexVAF_tF":
    return SilEffect(
      refuse: "$0 <= 0 \\/ $0 > Len($1)", refusal: outsideBytes, result: "($0 - 1)")
  case "@$sSS8UTF8ViewV5index_8offsetBySS5IndexVAF_SitF":
    return SilEffect(
      refuse: "$1 < -$0 \\/ $1 > Len($2) - $0", refusal: outsideBytes, result: "($0 + $1)")
  case "@$sSS8UTF8ViewVys5UInt8VSS5IndexVcig":
    return SilEffect(
      trap: "$0 < 0 \\/ $0 >= Len($1)", message: outOfBounds,
      result: "SilNarrow(SilUtf8(SubSeq($1, $0 + 1, $0 + 1))[1], 8)")
  case "@$sSS5index5afterSS5IndexVAD_tF":
    return countable([1], "($0 + 1)", trap: "$0 >= Len($1)", outOfBounds)
  case "@$sSS5index6beforeSS5IndexVAD_tF":
    return countable([1], "($0 - 1)", trap: "$0 <= 0 \\/ $0 > Len($1)", outOfBounds)
  case "@$sSS5index_8offsetBySS5IndexVAD_SitF":
    return countable(
      [2], "($0 + $1)",
      trap: "$0 > Len($2) \\/ (IF $1 < 0 THEN $1 < -$0 ELSE $1 > Len($2) - $0)", outOfBounds)
  case "@$sSS5index_8offsetBy07limitedC0SS5IndexVSgAE_SiAEtF":
    let isOutside = "(IF $1 < 0 THEN $1 < -$0 ELSE $1 > Len($3) - $0)"
    // A limit after the end stops nothing, so a step over the end crashes.
    let stops = "(\(isLimited) /\\ ($2 <= Len($3) \\/ $1 < 0))"
    return countable(
      [3], "(IF \(stops) THEN SilNone ELSE \(some("($0 + $1)")))",
      trap: "$0 > Len($3) \\/ (~\(stops) /\\ \(isOutside))", outOfBounds)
  case "@$sSS8distance4from2toSiSS5IndexV_AEtF":
    return countable([2], "($1 - $0)", trap: "$0 > Len($2) \\/ $1 > Len($2)", outOfBounds)
  case "@$sSS8decoding2asSSx_q_mtcSlRzs16_UnicodeEncodingR_8CodeUnitQy_7ElementRtzr0_lufC"
  where silElementType(type) == "UInt8" && source.hasSuffix("UTF8"):
    return silElements(type).map { SilEffect(result: "SilFromBytes(\($0))") }
  case "@$sSS8UTF8ViewVySsAAVSnySS5IndexVGcig":
    return SilEffect(
      trap: "$0.upperBound > Len($1)", message: outOfBounds,
      result: "SubSeq($1, $0.lowerBound + 1, $0.upperBound)")
  case "@$sSSySSSgSs8UTF8ViewVcfC": return SilEffect(result: some("$0"))
  case "@$sSSyS2S8UTF8ViewVcfC": return SilEffect(result: "$0")
  case "@$sSSySJSS5IndexVcig":
    return countable([1], "SubSeq($1, $0 + 1, $0 + 1)", trap: "$0 >= Len($1)", outOfBounds)
  case "@$sSSySsSnySS5IndexVGcig":
    return part("$0.lowerBound", "$0.upperBound", trap: "$0.upperBound > Len($1)")
  case "@$sSlsEy11SubSequenceQzqd__cSXRd__5BoundQyd__5IndexRtzluig" where type == "String":
    switch source {
    case "PartialRangeFrom<String.Index>":
      return part("$0.lowerBound", "Len($1)", trap: "$0.lowerBound > Len($1)")
    case "PartialRangeUpTo<String.Index>":
      return part("0", "$0.upperBound", trap: "$0.upperBound > Len($1)")
    case "PartialRangeThrough<String.Index>":
      return part("0", "($0.upperBound + 1)", trap: "$0.upperBound >= Len($1)")
    case "ClosedRange<String.Index>":
      return part("$0.lowerBound", "($0.upperBound + 1)", trap: "$0.upperBound >= Len($1)")
    default: return nil
    }
  case "@$sSlsSQ7ElementRpzrlE10firstIndex2of0C0QzSgAB_tF" where type == "String":
    return SilEffect(result: "SilIndexOf(SilCharacters($1), $0, FALSE)")
  case "@$sSKsSQ7ElementRpzrlE9lastIndex2of0C0QzSgAB_tF" where type == "String":
    return SilEffect(result: "SilIndexOf(SilCharacters($1), $0, TRUE)")
  case "@$sSS6insert_2atySJ_SS5IndexVtF":
    return countable(
      [2], "0", trap: "$1 > Len($2)", outOfBounds,
      writes: [2: "(SubSeq($2, 1, $1) \\o $0 \\o SubSeq($2, $1 + 1, Len($2)))"])
  case "@$sSS6insert10contentsOf2atyx_SS5IndexVtSlRzSJ7ElementRtzlF":
    return silJoined(type, 0).map {
      countable(
        [2], "0", trap: "$1 > Len($2)", outOfBounds,
        writes: [2: "(SubSeq($2, 1, $1) \\o \($0) \\o SubSeq($2, $1 + 1, Len($2)))"])
    }
  case "@$sSS14removeSubrangeyySnySS5IndexVGF":
    return countable(
      [1], "0", trap: "$0.upperBound > Len($1)", outOfBounds,
      writes: [1: "SilSplice($1, $0.lowerBound, $0.upperBound, \"\")"])
  case "@$sSS15replaceSubrange_4withySnySS5IndexVG_xtSlRzSJ7ElementRtzlF":
    return silJoined(type, 1).map {
      countable(
        [2], "0", trap: "$0.upperBound > Len($2)", outOfBounds,
        writes: [2: "SilSplice($2, $0.lowerBound, $0.upperBound, \($0))"])
    }
  case "@$sSS6remove2atSJSS5IndexV_tF":
    return countable(
      [1], "SubSeq($1, $0 + 1, $0 + 1)", trap: "$0 >= Len($1)", outOfBounds,
      writes: [1: "(SubSeq($1, 1, $0) \\o SubSeq($1, $0 + 2, Len($1)))"])
  default: return nil
  }
}

/// The same where a Character can be more than one byte. Swift goes back to the start of a Character
/// before it moves an index, and only to the start of a scalar before it reads there.
private func silUnicodeIndexEffect(_ symbol: String, type: String, source: String) -> SilEffect? {
  func make(
    _ result: String, trap: String? = nil, writes: [Int: String] = [:]
  ) -> SilEffect {
    SilEffect(trap: trap, message: outOfBounds, result: result, writes: writes)
  }
  func part(_ from: String, _ to: String, trap: String) -> SilEffect {
    make("SilTextPart($1, \(from), \(to))", trap: trap)
  }
  switch symbol {
  case "@$sSS8endIndexSS0B0Vvg", "@$sSS8UTF8ViewV8endIndexSS0D0Vvg":
    return make("SilTextEnd($0)")
  case "@$sSS10startIndexSS0B0Vvg", "@$sSS8UTF8ViewV10startIndexSS0D0Vvg": return make("1")
  case "@$sSS5IndexV1loiySbAB_ABtFZ": return make(silIndexLess)
  case "@$sSS5IndexV2eeoiySbAB_ABtFZ": return make(silIndexEqual)
  case "@$sSS8UTF8ViewV5index5afterSS5IndexVAF_tF":
    return SilEffect(
      refuse: "SilTextPlace($0) >= SilTextSize($1)", refusal: outsideBytes,
      result: "SilTextByte(SilTextPlace($0) + 1)")
  case "@$sSS8UTF8ViewV5index6beforeSS5IndexVAF_tF":
    return SilEffect(
      refuse: "SilTextPlace($0) <= 0 \\/ SilTextPlace($0) > SilTextSize($1)",
      refusal: outsideBytes, result: "SilTextByte(SilTextPlace($0) - 1)")
  case "@$sSS8UTF8ViewV5index_8offsetBySS5IndexVAF_SitF":
    return SilEffect(
      refuse: "$1 < -SilTextPlace($0) \\/ $1 > SilTextSize($2) - SilTextPlace($0)",
      refusal: outsideBytes, result: "SilTextByte(SilTextPlace($0) + $1)")
  case "@$sSS8UTF8ViewVys5UInt8VSS5IndexVcig":
    return make(
      "SilTextBytes($1)[SilTextPlace($0) + 1]", trap: "SilTextPlace($0) >= SilTextSize($1)")
  case "@$sSS8UTF8ViewVySsAAVSnySS5IndexVGcig":
    let bounds = ["$0.lowerBound", "$0.upperBound"]
    var effect = part(bounds[0], bounds[1], trap: "SilTextPlace($0.upperBound) > SilTextSize($1)")
    effect.refuse = bounds.map { "SilTextAlign($1, SilTextPlace(\($0))) # SilTextPlace(\($0))" }
      .joined(separator: " \\/ ")
    effect.refusal =
      "tla-swift can't model a part of utf8 that starts or ends inside a character"
    return effect
  case "@$sSS5index5afterSS5IndexVAD_tF":
    return make("SilTextAfter($1, $0)", trap: "SilTextPlace($0) >= SilTextSize($1)")
  case "@$sSS5index6beforeSS5IndexVAD_tF":
    return make(
      "SilTextIndex($1, SilTextCount($1, $0) - 1)",
      trap: "SilTextPlace($0) > SilTextSize($1) \\/ SilTextCount($1, $0) = 0")
  case "@$sSS5index_8offsetBySS5IndexVAD_SitF":
    return make(
      "SilTextIndex($2, SilTextCount($2, $0) + $1)",
      trap: "SilTextPlace($0) > SilTextSize($2) \\/ SilTextLeaves($2, $0, $1)")
  case "@$sSS5index_8offsetBy07limitedC0SS5IndexVSgAE_SiAEtF":
    let stops = "SilTextStops($3, $0, $1, $2)"
    let moved = some("SilTextIndex($3, SilTextCount($3, $0) + $1)")
    return make(
      "(IF \(stops) THEN SilNone ELSE \(moved))",
      trap: "SilTextPlace($0) > SilTextSize($3) \\/ (~\(stops) /\\ SilTextLeaves($3, $0, $1))")
  case "@$sSS8distance4from2toSiSS5IndexV_AEtF":
    return make(
      "(SilTextCount($2, $1) - SilTextCount($2, $0))",
      trap: "SilTextPlace($0) > SilTextSize($2) \\/ SilTextPlace($1) > SilTextSize($2)")
  case "@$sSSySJSS5IndexVcig":
    return make("SilTextAt($1, $0)", trap: "SilTextPlace($0) >= SilTextSize($1)")
  case "@$sSSySsSnySS5IndexVGcig":
    return part(
      "$0.lowerBound", "$0.upperBound", trap: "SilTextPlace($0.upperBound) > SilTextSize($1)")
  case "@$sSlsEy11SubSequenceQzqd__cSXRd__5BoundQyd__5IndexRtzluig" where type == "String":
    let after = "SilTextAfter($1, $0.upperBound)"
    switch source {
    case "PartialRangeFrom<String.Index>":
      return part(
        "$0.lowerBound", "SilTextEnd($1)", trap: "SilTextPlace($0.lowerBound) > SilTextSize($1)")
    case "PartialRangeUpTo<String.Index>":
      return part("0", "$0.upperBound", trap: "SilTextPlace($0.upperBound) > SilTextSize($1)")
    case "PartialRangeThrough<String.Index>":
      return part("0", after, trap: "SilTextPlace($0.upperBound) >= SilTextSize($1)")
    case "ClosedRange<String.Index>":
      return part("$0.lowerBound", after, trap: "SilTextPlace($0.upperBound) >= SilTextSize($1)")
    default: return nil
    }
  case "@$sSlsSQ7ElementRpzrlE10firstIndex2of0C0QzSgAB_tF" where type == "String":
    return make(findCharacter(isLast: false))
  case "@$sSKsSQ7ElementRpzrlE9lastIndex2of0C0QzSgAB_tF" where type == "String":
    return make(findCharacter(isLast: true))
  case "@$sSS6insert_2atySJ_SS5IndexVtF":
    return make(
      "0", trap: "SilTextPlace($1) > SilTextSize($2)", writes: [2: "SilTextReplace($2, $1, $1, $0)"]
    )
  case "@$sSS6insert10contentsOf2atyx_SS5IndexVtSlRzSJ7ElementRtzlF":
    return silJoined(type, 0).map {
      make(
        "0", trap: "SilTextPlace($1) > SilTextSize($2)",
        writes: [2: "SilTextReplace($2, $1, $1, \($0))"])
    }
  case "@$sSS14removeSubrangeyySnySS5IndexVGF":
    return make(
      "0", trap: "SilTextPlace($0.upperBound) > SilTextSize($1)",
      writes: [1: "SilTextReplace($1, $0.lowerBound, $0.upperBound, \"\")"])
  case "@$sSS15replaceSubrange_4withySnySS5IndexVG_xtSlRzSJ7ElementRtzlF":
    return silJoined(type, 1).map {
      make(
        "0", trap: "SilTextPlace($0.upperBound) > SilTextSize($2)",
        writes: [2: "SilTextReplace($2, $0.lowerBound, $0.upperBound, \($0))"])
    }
  case "@$sSS6remove2atSJSS5IndexV_tF":
    let end =
      "SilTextByte(SilTextAlign($1, SilTextPlace($0)) + SilTextSize(SilTextAt($1, $0)))"
    return make(
      "SilTextAt($1, $0)", trap: "SilTextPlace($0) >= SilTextSize($1)",
      writes: [1: "SilTextReplace($1, $0, \(end), \"\")"])
  default: return nil
  }
}

private func findCharacter(isLast: Bool) -> String {
  "SilTextFound($1, SilIndexOf(SilCharacters($1), $0, \(isLast ? "TRUE" : "FALSE")))"
}

let silIndexLess = "(SilTextPlace($0) < SilTextPlace($1))"
let silIndexEqual = "(SilTextPlace($0) = SilTextPlace($1))"

/// Whether moving an index stops at its limit. A limit on the other side has no effect.
private let isLimited =
  "(IF $1 < 0 THEN $2 <= $0 /\\ $1 < $2 - $0 ELSE $2 >= $0 /\\ $1 > $2 - $0)"

private func silCharacterEffect(_ symbol: String) -> SilEffect? {
  func member(_ name: String) -> SilEffect {
    SilEffect(result: "(SilText($0) \\in SilCharacterSet(\"\(name)\"))")
  }
  switch symbol {
  case "@$sSJ8isLetterSbvg": return member("letters")
  case "@$sSJ8isNumberSbvg", "@$sSJ13isWholeNumberSbvg": return member("decimalDigits")
  case "@$sSJ12isWhitespaceSbvg": return member("whitespacesAndNewlines")
  case "@$sSJ9isNewlineSbvg": return member("newlines")
  case "@$sSJ11isUppercaseSbvg": return member("uppercaseLetters")
  case "@$sSJ11isLowercaseSbvg": return member("lowercaseLetters")
  case "@$sSJ13isPunctuationSbvg":
    return SilEffect(result: ##"(SilText($0) \in SilScalars("!\"#%&'()*,-./:;?@[\\]_{}"))"##)
  case "@$sSJ8isSymbolSbvg":
    return SilEffect(result: #"(SilText($0) \in SilScalars("$+<=>^`|~"))"#)
  case "@$sSJ10isHexDigitSbvg":
    return SilEffect(result: "(SilRadixDigit(SilText($0), 16) >= 0)")
  case "@$sSJ7isASCIISbvg": return SilEffect(result: "(SilText($0) = $0)")
  case "@$sSJ16wholeNumberValueSiSgvg":
    return SilEffect(
      result:
        "(IF SilRadixDigit(SilText($0), 10) < 0 THEN SilNone ELSE \(some("SilRadixDigit($0, 10)")))"
    )
  case "@$sSJ10asciiValues5UInt8VSgvg": return SilEffect(result: some("SilAsciiCode($0)"))
  case "@$sSJ10uppercasedSSyF": return countable([0], "SilChangeCase($0, TRUE)")
  case "@$sSJ10lowercasedSSyF": return countable([0], "SilChangeCase($0, FALSE)")
  case "@$sSJ1loiySbSJ_SJtFZ": return SilEffect(result: "SilStringLess($0, $1)")
  default: return nil
  }
}
