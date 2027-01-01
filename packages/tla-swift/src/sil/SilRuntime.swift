/// What SIL's builtins and the Swift library do, in TLA+.
let silRuntimeModule = #"""
  SilNotAscii == Assert(FALSE, "tla-swift can't model this Swift string literal")
  SilWide == Assert(FALSE, "tla-swift can't model an integer outside 32 bits")
  RECURSIVE SilPow2(_)
  SilPow2(k) == IF k = 0 THEN 1 ELSE IF k % 2 = 1 THEN 2 * SilPow2(k - 1) ELSE LET half == SilPow2(k \div 2) IN half * half
  SilPower(n) == CASE n = 8 -> 256 [] n = 16 -> 65536 [] n = 32 -> 4294967296 [] OTHER -> SilPow2(n)
  SilMin == -4611686018427387904 - 4611686018427387904
  SilMax == 2147483647 * 4294967296 + 4294967295
  SilSigned(x, n) ==
    IF n = 63 THEN IF x >= 4611686018427387904 THEN (x - 4611686018427387904) - 4611686018427387904 ELSE IF x < -4611686018427387904 THEN (x + 4611686018427387904) + 4611686018427387904 ELSE x
    ELSE LET m == x % SilPower(n) IN IF m >= SilPower(n) \div 2 THEN m - SilPower(n) ELSE m
  SilUnsigned(x, n) == IF x < 0 THEN x + SilPower(n) ELSE x
  SilNarrow(x, n) == IF n = 64 THEN x ELSE SilSigned(x, n)
  SilU(x, n) == IF x >= 0 THEN x ELSE IF n = 64 THEN Assert(FALSE, "tla-swift can't model unsigned values this large") ELSE x + SilPower(n)
  SilUlt(a, b) == IF (a < 0) = (b < 0) THEN a < b ELSE b < 0
  SilAddOver(a, b) == IF b > 0 THEN a > SilMax - b ELSE a < SilMin - b
  SilAdd(a, b, n) ==
    IF n < 64 THEN SilSigned(a + b, n)
    ELSE IF ~SilAddOver(a, b) THEN a + b
    ELSE IF b > 0 THEN (a + SilMin) + (b + SilMin) ELSE (a - SilMin) + (b - SilMin)
  SilNeg(a, n) == IF a = -(SilPow2(n - 2)) - SilPow2(n - 2) THEN a ELSE -a
  SilSub(a, b, n) == IF n < 64 THEN SilSigned(a - b, n) ELSE SilAdd(SilAdd(a, -1 - b, 64), 1, 64)
  SilMulOver(a, b) ==
    IF a = 0 \/ b = 0 THEN FALSE
    ELSE IF a = SilMin THEN b # 1 ELSE IF b = SilMin THEN a # 1
    ELSE LET x == IF a < 0 THEN -a ELSE a  y == IF b < 0 THEN -b ELSE b
         IN x > SilMax \div y /\ ~((a < 0) # (b < 0) /\ x * (SilMax \div x) = SilMax - x + 1 /\ y = SilMax \div x + 1)
  RECURSIVE SilMulWrap(_, _, _)
  SilMulWrap(a, b, n) ==
    IF b = 0 THEN 0 ELSE IF b = -1 THEN SilNeg(a, n)
    ELSE SilAdd(IF b % 2 = 1 THEN a ELSE 0, SilMulWrap(SilAdd(a, a, n), b \div 2, n), n)
  SilMul(a, b, n) == IF n < 64 THEN (IF n = 32 /\ SilMulOver(a, b) THEN SilMulWrap(a, b, n) ELSE SilSigned(a * b, n)) ELSE IF SilMulOver(a, b) THEN SilMulWrap(a, b, 64) ELSE a * b
  SilIn(x, n) == x >= -(SilPower(n) \div 2) /\ x < SilPower(n) \div 2
  SilAddS(a, b, n) == <<SilAdd(a, b, n), IF n < 64 THEN ~SilIn(a + b, n) ELSE SilAddOver(a, b)>>
  SilSubS(a, b, n) == <<SilSub(a, b, n), IF n < 64 THEN ~SilIn(a - b, n) ELSE IF b < 0 THEN a > SilMax + b ELSE a < SilMin + b>>
  SilMulS(a, b, n) == <<SilMul(a, b, n), IF n < 64 THEN ~SilIn(a * b, n) ELSE SilMulOver(a, b)>>
  SilAddU(a, b, n) == LET r == SilAdd(a, b, n) IN <<r, SilUlt(r, a)>>
  SilSubU(a, b, n) == <<SilSub(a, b, n), SilUlt(a, b)>>
  SilLshr(a, k, n) ==
    IF k = 0 THEN a ELSE IF n < 64 THEN SilNarrow(SilU(a, n) \div SilPow2(k), n)
    ELSE IF k = 63 THEN (IF a < 0 THEN 1 ELSE 0)
    ELSE IF a >= 0 THEN a \div SilPow2(k) ELSE (a - SilMin) \div SilPow2(k) + SilPow2(63 - k)
  SilUdiv(a, b, n) ==
    IF n < 64 THEN SilNarrow(SilU(a, n) \div SilU(b, n), n)
    ELSE IF b < 0 THEN (IF SilUlt(a, b) THEN 0 ELSE 1)
    ELSE IF a >= 0 THEN a \div b
    ELSE LET q == SilMulWrap(SilLshr(a, 1, 64) \div b, 2, 64)
             r == SilSub(a, SilMulWrap(q, b, 64), 64)
         IN IF SilUlt(r, b) THEN q ELSE SilAdd(q, 1, 64)
  SilUrem(a, b, n) == IF n < 64 THEN SilNarrow(SilU(a, n) % SilU(b, n), n) ELSE SilSub(a, SilMulWrap(SilUdiv(a, b, 64), b, 64), 64)
  SilMulU(a, b, n) ==
    IF n < 32 THEN LET p == SilU(a, n) * SilU(b, n) IN <<SilSigned(p, n), p >= SilPower(n)>>
    ELSE IF a = 0 \/ b = 0 THEN <<0, FALSE>>
    ELSE IF n = 32 THEN LET x == SilU(a, 32) y == SilU(b, 32) IN <<SilMulWrap(a, b, 32), x > 4294967295 \div y>>
    ELSE IF a > 0 /\ b > 0 /\ ~SilMulOver(a, b) THEN <<a * b, FALSE>>
    ELSE <<SilMulWrap(a, b, 64), SilUlt(SilUdiv(-1, b, 64), a)>>
  SilDiv(a, b) == IF (a < 0) = (b < 0) THEN (IF a < 0 THEN (-a) \div (-b) ELSE a \div b) ELSE -((IF a < 0 THEN -a ELSE a) \div (IF b < 0 THEN -b ELSE b))
  SilRem(a, b) == a - b * SilDiv(a, b)
  RECURSIVE SilBitwise(_, _, _, _)
  SilBitwise(kind, a, b, n) ==
    IF a = b THEN (IF kind = "xor" THEN 0 ELSE a)
    ELSE IF a = 0 THEN (IF kind = "and" THEN 0 ELSE b) ELSE IF b = 0 THEN (IF kind = "and" THEN 0 ELSE a)
    ELSE LET p == a % 2  q == b % 2
             bit == IF kind = "and" THEN p * q ELSE IF kind = "or" THEN (IF p + q > 0 THEN 1 ELSE 0) ELSE (p + q) % 2
         IN bit + 2 * SilBitwise(kind, a \div 2, b \div 2, n)
  RECURSIVE SilOnes(_, _)
  SilOnes(x, n) == IF x < 0 THEN n - SilOnes(-x - 1, n) ELSE IF x = 0 THEN 0 ELSE (x % 2) + SilOnes(x \div 2, n)
  RECURSIVE SilTrailing(_, _)
  SilTrailing(x, n) == IF x = 0 THEN n ELSE IF x % 2 = 1 THEN 0 ELSE 1 + SilTrailing(x \div 2, n - 1)
  RECURSIVE SilWidth(_)
  SilWidth(x) == IF x = 0 THEN 0 ELSE 1 + SilWidth(x \div 2)
  SilLeading(x, n) == IF x < 0 THEN 0 ELSE n - SilWidth(x)
  SilShl(a, k, n) == IF k = 0 THEN a ELSE IF k = 63 THEN (IF a % 2 = 1 THEN SilMin ELSE 0) ELSE IF n < 64 THEN SilNarrow(SilSigned(a, n - k) * SilPow2(k), n) ELSE SilSigned(a, 64 - k) * SilPow2(k)
  SilAshr(a, k) == IF k = 63 THEN (IF a < 0 THEN -1 ELSE 0) ELSE a \div SilPow2(k)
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
  SilEnd(s, at) == IF Len(s) = 0 THEN [t |-> "none"] ELSE [t |-> "some", v |-> s[at]]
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
  RECURSIVE SilChangeCase(_, _)
  SilChangeCase(s, upper) ==
    IF Len(s) = 0 THEN "" ELSE
    IF Len(s) > 1 THEN
      LET mid == Len(s) \div 2
      IN SilChangeCase(SubSeq(s, 1, mid), upper) \o SilChangeCase(SubSeq(s, mid + 1, Len(s)), upper)
    ELSE LET i == SilCode(s)
             delta == IF upper THEN -32 ELSE 32
             start == IF upper THEN SilCode("a") ELSE SilCode("A")
         IN IF i \in start..(start + 25) THEN SubSeq(SilAscii, i + delta, i + delta) ELSE s
  RECURSIVE SilStringLess(_, _)
  SilStringLess(a, b) ==
    IF Len(b) = 0 THEN FALSE ELSE IF Len(a) = 0 THEN TRUE
    ELSE LET x == SilCode(SubSeq(a, 1, 1))  y == SilCode(SubSeq(b, 1, 1))
         IN IF x = y THEN SilStringLess(SubSeq(a, 2, Len(a)), SubSeq(b, 2, Len(b))) ELSE x < y
  SilClamp(x, lo, hi) == IF x < lo THEN lo ELSE IF x > hi THEN hi ELSE x
  SilDigit(d) == SubSeq("0123456789", d + 1, d + 1)
  RECURSIVE SilNatToString(_)
  SilNatToString(x) == IF x < 10 THEN SilDigit(x) ELSE SilNatToString(x \div 10) \o SilDigit(x % 10)
  SilIntToString(x) ==
    IF x = SilMin THEN "-9223372036854775808" ELSE IF x < 0 THEN "-" \o SilNatToString(-x) ELSE SilNatToString(x)
  SilUIntToString(x, n) == SilNatToString(SilU(x, n))
  """#

/// The same operators for a program with text outside ASCII.
let silUnicodeRuntimeModule =
  silRuntimeModule
  .replacingDefinition(
    of: "SilChangeCase(s, upper)", until: "RECURSIVE SilStringLess",
    with: "SilTextCase(s, upper)"
  )
  .replacingDefinition(of: "SilStringLess(a, b)", until: "SilClamp(", with: "SilTextLess(a, b)")

extension String {
  /// A change of a module that is part of this program, so text that isn't there is a mistake here.
  func replacingOnce(_ old: String, with new: String) -> String {
    let parts = components(separatedBy: old)
    precondition(parts.count == 2, "the module has \(parts.count - 1) times: \(old)")
    return parts.joined(separator: new)
  }

  fileprivate func replacingDefinition(
    of head: String, until next: String, with body: String
  ) -> String {
    guard let start = range(of: "\n\(head) =="),
      let end = range(of: "\n\(next)", range: start.upperBound..<endIndex)
    else { preconditionFailure("the module doesn't define \(head)") }
    return self[..<start.lowerBound] + "\n\(head) == \(body)" + self[end.lowerBound...]
  }
}

/// Library functions by their mangled names, which do not change between Swift versions.
/// `$0` is the first argument that is not a result address.
let silLibrary: [String: String] = [
  "@equal": "($0 = $1)",
  "@signed<": "($0 < $1)",
  "@index==": silIndexEqual,
  "@index<": silIndexLess,
  "@index>": "(SilTextPlace($0) > SilTextPlace($1))",
  "@index<=": "(SilTextPlace($0) <= SilTextPlace($1))",
  "@index>=": "(SilTextPlace($0) >= SilTextPlace($1))",
  "@signed>": "($1 < $0)",
  "@signed<=": "(~($1 < $0))",
  "@signed>=": "(~($0 < $1))",
  "@enumerated==": "($0.base = $1.base)",
  "@enumerated<": "($0.base < $1.base)",
  "@enumerated>": "($1.base < $0.base)",
  "@enumerated<=": "($0.base <= $1.base)",
  "@enumerated>=": "($1.base <= $0.base)",
  "@reversed<": "($0.base > $1.base)",
  "@reversed>": "($1.base > $0.base)",
  "@reversed<=": "($0.base >= $1.base)",
  "@reversed>=": "($1.base >= $0.base)",
  "@unsigned<": "SilUlt($0, $1)",
  "@unsigned>": "SilUlt($1, $0)",
  "@unsigned<=": "(~SilUlt($1, $0))",
  "@unsigned>=": "(~SilUlt($0, $1))",
  "@text<": "SilStringLess($0, $1)",
  "@text>": "SilStringLess($1, $0)",
  "@text<=": "(~SilStringLess($1, $0))",
  "@text>=": "(~SilStringLess($0, $1))",
  "@$sScT6cancelyyF": "0",
  "@swift_willThrowTyped": "0",
  "@$s20swift_willThrowTyped": "0",
  "@swift_willThrowTypedImpl": "0",
  "@swift_getAtKeyPath": "SilKeyPath($0, $1)",
  "@$sSS1loiySbSS_SStFZ": "SilStringLess($0, $1)",
  "@$ss27_stringCompareWithSmolCheck__9expectingSbs11_StringGutsV_ADs01_G16ComparisonResultOtF":
    "(IF $2.t = \"equal\" THEN $0 = $1 ELSE SilStringLess($0, $1))",
  "@$sSS21_builtinStringLiteral17utf8CodeUnitCount7isASCIISSBp_BwBi1_tcfC": "$0",
  "@$sSS2eeoiySbSS_SStFZ": "($0 = $1)",
  "static Foundation.UUID.== infix(Foundation.UUID, Foundation.UUID) -> Bool": "($0 = $1)",
  "static Foundation.Date.== infix(Foundation.Date, Foundation.Date) -> Bool": "($0 = $1)",
  "@$sSS7isEmptySbvg": "($0 = \"\")",
]
