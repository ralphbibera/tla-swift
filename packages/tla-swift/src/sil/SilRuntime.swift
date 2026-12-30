/// What SIL's builtins and the Swift library do, in TLA+.
let silRuntimeModule = #"""
  SilNotAscii == Assert(FALSE, "tla-swift can't model this Swift string literal")
  SilTrap(message) == Assert(FALSE, "Swift traps: " \o message)
  SilPower(n) == IF n = 8 THEN 256 ELSE 65536
  SilSigned(x, n) == LET m == x % SilPower(n) IN IF m >= SilPower(n) \div 2 THEN m - SilPower(n) ELSE m
  SilUnsigned(x, n) == IF x < 0 THEN x + SilPower(n) ELSE x
  SilCheckedS(x, n) == IF n > 16 THEN <<x, FALSE>> ELSE <<SilSigned(x, n), x < -(SilPower(n) \div 2) \/ x >= SilPower(n) \div 2>>
  SilCheckedU(x, n) == IF n > 16 THEN <<x, x < 0>> ELSE <<SilSigned(x, n), x < 0 \/ x >= SilPower(n)>>
  SilU(x, n) == IF n > 16 THEN (IF x < 0 THEN Assert(FALSE, "tla-swift can't model unsigned values this large") ELSE x) ELSE SilUnsigned(x, n)
  SilUlt(a, b) == IF (a < 0) = (b < 0) THEN a < b ELSE b < 0
  SilDiv(a, b) == IF (a < 0) = (b < 0) THEN (IF a < 0 THEN (-a) \div (-b) ELSE a \div b) ELSE -((IF a < 0 THEN -a ELSE a) \div (IF b < 0 THEN -b ELSE b))
  SilRem(a, b) == a - b * SilDiv(a, b)
  SilNarrow(x, n) == IF n > 16 THEN x ELSE SilSigned(x, n)
  RECURSIVE SilBits(_, _, _, _)
  SilBits(kind, a, b, n) ==
    IF n = 0 THEN 0
    ELSE LET p == a % 2  q == b % 2
             bit == IF kind = "and" THEN p * q ELSE IF kind = "or" THEN (IF p + q > 0 THEN 1 ELSE 0) ELSE (p + q) % 2
         IN bit + 2 * SilBits(kind, a \div 2, b \div 2, n - 1)
  SilBitwise(kind, a, b, n) ==
    IF n <= 16 THEN SilSigned(SilBits(kind, SilUnsigned(a, n), SilUnsigned(b, n), n), n)
    ELSE IF a >= 0 /\ b >= 0 THEN SilBits(kind, a, b, 31)
    ELSE Assert(FALSE, "tla-swift can't model bitwise operations on negative wide integers")
  RECURSIVE SilPow2(_)
  SilPow2(k) == IF k = 0 THEN 1 ELSE 2 * SilPow2(k - 1)
  SilShl(a, k, n) == SilNarrow((IF n <= 16 THEN SilUnsigned(a, n) ELSE a) * SilPow2(k), n)
  SilLshr(a, k, n) == SilNarrow(SilU(a, n) \div SilPow2(k), n)
  SilAshr(a, k) == a \div SilPow2(k)
  SilCount(from, to) == [silI \in 1..(IF to < from THEN 0 ELSE to - from + 1) |-> from + silI - 1]
  RECURSIVE SilTake(_, _)
  SilTake(set, n) == IF n = 0 \/ set = {} THEN {} ELSE LET one == CHOOSE silItem \in set : TRUE IN {one} \cup SilTake(set \ {one}, n - 1)
  SilFew(set) == SilTake(set, 2)
  SilLt(a, b) == a < b
  SilExtreme(s, less(_, _), isMax) ==
    IF Len(s) = 0 THEN [t |-> "none"] ELSE
      LET best == CHOOSE i \in 1..Len(s) :
        \A j \in 1..Len(s) : IF isMax THEN ~less(s[i], s[j]) ELSE ~less(s[j], s[i])
      IN [t |-> "some", v |-> s[best]]
  SilReverse(s) == [silI \in 1..Len(s) |-> s[Len(s) - silI + 1]]
  SilIndexOf(s, x, isLast) ==
    LET found == {silI \in 1..Len(s) : s[silI] = x}
    IN IF found = {} THEN [t |-> "none"]
       ELSE [t |-> "some", v |-> (CHOOSE silI \in found : \A silJ \in found : IF isLast THEN silI >= silJ ELSE silI <= silJ) - 1]
  SilToSet(s) == {s[silI] : silI \in 1..Len(s)}
  SilHasDupKey(ps) == \E silI, silJ \in 1..Len(ps) : silI < silJ /\ ps[silI][1] = ps[silJ][1]
  SilDictFromPairs(ps) ==
    [silK \in {ps[silI][1] : silI \in 1..Len(ps)} |->
      ps[CHOOSE silI \in 1..Len(ps) : ps[silI][1] = silK][2]]
  SilDictSet(d, k, v) == [silK \in (DOMAIN d) \cup {k} |-> IF silK = k THEN v ELSE d[silK]]
  SilDictRemove(d, k) == [silK \in (DOMAIN d) \ {k} |-> d[silK]]
  SilStrideTo(from, to, by) ==
    IF by > 0 THEN
      IF from >= to THEN <<>>
      ELSE [silI \in 1..(((to - from - 1) \div by) + 1) |-> from + (silI - 1) * by]
    ELSE
      IF from <= to THEN <<>>
      ELSE [silI \in 1..(((from - to - 1) \div (-by)) + 1) |-> from + (silI - 1) * by]
  SilStrideThrough(from, to, by) ==
    IF by > 0 THEN
      IF from > to THEN <<>>
      ELSE [silI \in 1..(((to - from) \div by) + 1) |-> from + (silI - 1) * by]
    ELSE
      IF from < to THEN <<>>
      ELSE [silI \in 1..(((from - to) \div (-by)) + 1) |-> from + (silI - 1) * by]
  SilEnumerate(s) == [silI \in 1..Len(s) |-> <<silI - 1, s[silI]>>]
  RECURSIVE SilKeyPath(_, _)
  SilKeyPath(value, path) == IF path = <<>> THEN value ELSE SilKeyPath(value[Head(path)], Tail(path))
  SilAscii == "\t\n\f\r !\"#$%&'()*+,-./0123456789:;<=>?@ABCDEFGHIJKLMNOPQRSTUVWXYZ[\\]^_`abcdefghijklmnopqrstuvwxyz{|}~"
  SilCode(s) == CHOOSE silI \in 1..Len(SilAscii) : SubSeq(SilAscii, silI, silI) = s
  SilCountCharacters == {SubSeq(SilAscii, i, i) : i \in 1..Len(SilAscii)}
  SilCanCountString(s) ==
    /\ \A i \in 1..Len(s) : SubSeq(s, i, i) \in SilCountCharacters
    /\ \A i \in 1..(Len(s) - 1) : SubSeq(s, i, i + 1) # "\r\n"
  RECURSIVE SilStringLess(_, _)
  SilStringLess(a, b) ==
    IF Len(b) = 0 THEN FALSE ELSE IF Len(a) = 0 THEN TRUE
    ELSE LET x == SilCode(SubSeq(a, 1, 1))  y == SilCode(SubSeq(b, 1, 1))
         IN IF x = y THEN SilStringLess(SubSeq(a, 2, Len(a)), SubSeq(b, 2, Len(b))) ELSE x < y
  SilIsSpace(s) == s \in {" ", "\t", "\n", "\r", "\f"}
  RECURSIVE SilTrimStart(_)
  SilTrimStart(s) == IF Len(s) > 0 /\ SilIsSpace(SubSeq(s, 1, 1)) THEN SilTrimStart(SubSeq(s, 2, Len(s))) ELSE s
  RECURSIVE SilTrimEnd(_)
  SilTrimEnd(s) == IF Len(s) > 0 /\ SilIsSpace(SubSeq(s, Len(s), Len(s))) THEN SilTrimEnd(SubSeq(s, 1, Len(s) - 1)) ELSE s
  SilClamp(x, lo, hi) == IF x < lo THEN lo ELSE IF x > hi THEN hi ELSE x
  SilDigit(d) == SubSeq("0123456789", d + 1, d + 1)
  RECURSIVE SilNatToString(_)
  SilNatToString(x) == IF x < 10 THEN SilDigit(x) ELSE SilNatToString(x \div 10) \o SilDigit(x % 10)
  SilIntToString(x) == IF x < 0 THEN "-" \o SilNatToString(-x) ELSE SilNatToString(x)
  SilUIntToString(x, n) == SilNatToString(SilU(x, n))
  """#

/// Library functions by their mangled names, which do not change between Swift versions.
/// `$0` is the first argument that is not a result address.
let silLibrary: [String: String] = [
  "@equal": "($0 = $1)",
  "@signed<": "($0 < $1)",
  "@signed>": "($1 < $0)",
  "@signed<=": "(~($1 < $0))",
  "@signed>=": "(~($0 < $1))",
  "@unsigned<": "SilUlt($0, $1)",
  "@unsigned>": "SilUlt($1, $0)",
  "@unsigned<=": "(~SilUlt($1, $0))",
  "@unsigned>=": "(~SilUlt($0, $1))",
  "@text<": "SilStringLess($0, $1)",
  "@text>": "SilStringLess($1, $0)",
  "@text<=": "(~SilStringLess($1, $0))",
  "@text>=": "(~SilStringLess($0, $1))",
  "@$sScT6cancelyyF": "0",
  "@swift_getAtKeyPath": "SilKeyPath($0, $1)",
  "@$sSS9hasPrefixySbSSF": "(Len($1) >= Len($0) /\\ SubSeq($1, 1, Len($0)) = $0)",
  "@$sSS9hasSuffixySbSSF":
    "(Len($1) >= Len($0) /\\ SubSeq($1, Len($1) - Len($0) + 1, Len($1)) = $0)",
  "@$sSS1loiySbSS_SStFZ": "SilStringLess($0, $1)",
  "@$ss27_stringCompareWithSmolCheck__9expectingSbs11_StringGutsV_ADs01_G16ComparisonResultOtF":
    "(IF $2.t = \"equal\" THEN $0 = $1 ELSE SilStringLess($0, $1))",
  "@$sSS21_builtinStringLiteral17utf8CodeUnitCount7isASCIISSBp_BwBi1_tcfC": "$0",
  "@$sSS2eeoiySbSS_SStFZ": "($0 = $1)",
  "@$s10Foundation4UUIDV2eeoiySbAC_ACtFZ": "($0 = $1)",
  "@$s10Foundation4DateV2eeoiySbAC_ACtFZ": "($0 = $1)",
  "@$sSS7isEmptySbvg": "($0 = \"\")",
  "@$s10Foundation12CharacterSetV22whitespacesAndNewlinesACvgZ": "\"whitespacesAndNewlines\"",
  "@$sSy10FoundationE18trimmingCharacters2inSSAA12CharacterSetV_tF":
    "(IF $0 = \"whitespacesAndNewlines\" THEN SilTrimEnd(SilTrimStart($1)) ELSE Assert(FALSE, \"tla-swift can't trim this CharacterSet\"))",
]
