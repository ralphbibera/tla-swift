import Foundation

/// TLC computes with 32-bit integers only. A Double is the whole number of 1/1024 it holds, and a
/// result that this can't hold exactly stops the run. Nothing is rounded that Swift does not round.
let silFloatModule = #"""
  SilInexact == Assert(FALSE, "tla-swift can't model this Double exactly")
  SilFloat(x, n) == IF n = 32 /\ (x > 16777216 \/ x < -16777216) THEN SilInexact ELSE x
  SilFloatMul(a, b, n) == LET p == a * b IN IF p % 1024 = 0 THEN SilFloat(p \div 1024, n) ELSE SilInexact
  SilFloatDiv(a, b, n) ==
    IF b = 0 THEN SilInexact
    ELSE LET top == IF b < 0 THEN -(a * 1024) ELSE a * 1024
             low == IF b < 0 THEN -b ELSE b
         IN IF top % low = 0 THEN SilFloat(top \div low, n) ELSE SilInexact
  SilFloatFloor(a) == (a \div 1024) * 1024
  SilFloatCeil(a) == -SilFloatFloor(-a)
  SilFloatTrunc(a) == IF a < 0 THEN SilFloatCeil(a) ELSE SilFloatFloor(a)
  SilFloatRound(a) == IF a < 0 THEN -SilFloatFloor(512 - a) ELSE SilFloatFloor(a + 512)
  SilFloatEven(a) ==
    LET low == SilFloatFloor(a)
    IN IF a - low < 512 \/ (a - low = 512 /\ (low \div 1024) % 2 = 0) THEN low ELSE low + 1024
  RECURSIVE SilRoot(_, _, _)
  SilRoot(x, low, high) ==
    IF low >= high THEN low
    ELSE LET middle == (low + high + 1) \div 2 IN IF middle * middle <= x THEN SilRoot(x, middle, high) ELSE SilRoot(x, low, middle - 1)
  SilFloatRoot(a) ==
    IF a < 0 THEN SilInexact ELSE LET r == SilRoot(a * 1024, 0, 46340) IN IF r * r = a * 1024 THEN r ELSE SilInexact
  SilHypot(a, b) == LET s == a * a + b * b  r == SilRoot(s, 0, 46340) IN IF r * r = s THEN r ELSE SilInexact
  SilFloatRem(a, b) == IF b = 0 \/ (a < 0 /\ SilRem(a, b) = 0) THEN SilInexact ELSE SilRem(a, b)
  SilFloatSign(a) == IF a = 0 THEN Assert(FALSE, "tla-swift can't model the sign of a zero") ELSE IF a < 0 THEN 1 ELSE 0
  RECURSIVE SilFloatPower(_, _)
  SilFloatPower(a, k) ==
    IF k = 0 THEN 1024
    ELSE LET rest == SilFloatPower(a, k - 1) IN IF rest > 4194304 * 1024 \/ rest < -(4194304 * 1024) THEN SilInexact ELSE SilFloatMul(a, rest, 64)
  SilFloatPow(a, b) ==
    IF b % 1024 # 0 \/ b > 64 * 1024 \/ b < -(64 * 1024) THEN SilInexact
    ELSE IF b < 0 THEN SilFloatDiv(1024, SilFloatPower(a, -(b \div 1024)), 64)
    ELSE SilFloatPower(a, b \div 1024)
  RECURSIVE SilLog2(_)
  SilLog2(x) == IF x < 2 THEN 0 ELSE 1 + SilLog2(x \div 2)
  SilFloatHigh(a, bias) ==
    (IF a < 0 THEN 2 * bias + 2 ELSE 0) + (IF a = 0 THEN 0 ELSE SilLog2(IF a < 0 THEN -a ELSE a) - 10 + bias)
  """#

enum SilFloatLiteral {
  case exact(Int)
  case huge(isNegative: Bool)
  case inexact
}

/// Reads the bits that SIL prints for a floating-point literal.
func silFloatLiteral(_ text: String) -> SilFloatLiteral {
  guard let start = text.range(of: "0x"),
    let bits = UInt64(text[start.upperBound...].prefix { $0.isHexDigit }, radix: 16)
  else { return .inexact }
  let value =
    text.contains("FPIEEE32")
    ? Double(Float(bitPattern: UInt32(truncatingIfNeeded: bits))) : Double(bitPattern: bits)
  guard value.isFinite else { return .inexact }
  let scaled = value * 1024
  if abs(scaled) >= 2_147_483_647 { return .huge(isNegative: value < 0) }
  return scaled.rounded() == scaled ? .exact(Int(scaled)) : .inexact
}

/// What a floating-point builtin gives. `nil` means that it is not translated.
func silFloatBuiltin(_ name: String, _ values: [String]) -> String? {
  let bits = name.hasSuffix("FPIEEE32") ? 32 : 64
  let a = values.first ?? "0"
  let b = values.count > 1 ? values[1] : "0"
  if name.hasPrefix("sitofp_"), name.contains("_FPIEEE") { return "SilFloat(\(a) * 1024, \(bits))" }
  if name == "fpext_FPIEEE32_FPIEEE64" { return a }
  if name == "fptrunc_FPIEEE64_FPIEEE32" { return "SilFloat(\(a), 32)" }
  if name.hasPrefix("fptosi_FPIEEE"),
    let to = name.components(separatedBy: "Int").last.flatMap({ Int($0) })
  {
    let whole = "(SilFloatTrunc(\(a)) \\div 1024)"
    return to > 16 ? whole : nil
  }
  switch name.components(separatedBy: "_FPIEEE")[0] {
  case "fadd": return "SilFloat(\(a) + \(b), \(bits))"
  case "fsub": return "SilFloat(\(a) - \(b), \(bits))"
  case "fmul": return "SilFloatMul(\(a), \(b), \(bits))"
  case "fdiv": return "SilFloatDiv(\(a), \(b), \(bits))"
  case "fneg": return "(-\(a))"
  case "int_fabs": return "(IF \(a) < 0 THEN -\(a) ELSE \(a))"
  case "int_floor": return "SilFloatFloor(\(a))"
  case "int_ceil": return "SilFloatCeil(\(a))"
  case "int_trunc": return "SilFloatTrunc(\(a))"
  case "int_rint": return "SilFloatEven(\(a))"
  case "int_round": return "SilFloatRound(\(a))"
  case "int_sqrt": return "SilFloatRoot(\(a))"
  case "fcmp_oeq", "fcmp_ueq": return "(\(a) = \(b))"
  case "fcmp_one", "fcmp_une": return "(\(a) # \(b))"
  case "fcmp_olt", "fcmp_ult": return "(\(a) < \(b))"
  case "fcmp_ole", "fcmp_ule": return "(\(a) <= \(b))"
  case "fcmp_ogt", "fcmp_ugt": return "(\(a) > \(b))"
  case "fcmp_oge", "fcmp_uge": return "(\(a) >= \(b))"
  case "fcmp_ord": return "TRUE"
  case "fcmp_uno": return "FALSE"
  default: return nil
  }
}

let silFloatLibrary: [String: String] = [
  "@$sSfySfSdcfC": "SilFloat($0, 32)",
  "@$sSdySdSfcfC": "$0",
  "@$sSo5hypotyS2d_SdtFTo": "SilHypot($0, $1)",
  "@hypot": "SilHypot($0, $1)",
  "@$sSo3powyS2d_SdtFTo": "SilFloatPow($0, $1)",
  "@pow": "SilFloatPow($0, $1)",
  "@$sSo4fmodyS2d_SdtFTo": "SilFloatRem($0, $1)",
  "@fmod": "SilFloatRem($0, $1)",
  "Foundation.Date.init(timeIntervalSince1970: Double) -> Foundation.Date": "$0",
  "Foundation.Date.timeIntervalSince1970.getter : Double": "$0",
  "Foundation.Date.timeIntervalSince(Foundation.Date) -> Double": "($1 - $0)",
  "Foundation.Date.addingTimeInterval(Double) -> Foundation.Date": "($1 + $0)",
  "static Foundation.Date.+ infix(Foundation.Date, Double) -> Foundation.Date": "($0 + $1)",
  "static Foundation.Date.- infix(Foundation.Date, Double) -> Foundation.Date": "($0 - $1)",
  "Foundation.Date.distance(to: Foundation.Date) -> Double": "($0 - $1)",
  "static Foundation.Date.> infix(Foundation.Date, Foundation.Date) -> Bool": "($0 > $1)",
  "static Foundation.Date.< infix(Foundation.Date, Foundation.Date) -> Bool": "($0 < $1)",
  "static Foundation.Date.>= infix(Foundation.Date, Foundation.Date) -> Bool": "($0 >= $1)",
  "static Foundation.Date.<= infix(Foundation.Date, Foundation.Date) -> Bool": "($0 <= $1)",
]
