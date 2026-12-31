import Foundation

/// `SilDoubles.swift` runs the operators that are only declared here.
let silFloatModule = #"""
  SilNative == Assert(FALSE, "tla-swift computes this natively, so another checker can't run this module")
  SilFloatOne(operation, a, n) == SilNative
  SilFloatTwo(operation, a, b, n) == SilNative
  SilFloatFma(a, b, c, n) == SilNative
  SilFloatLess(a, b) == SilNative
  SilFloatSame(a, b) == SilNative
  SilFloatOfInt(x, n) == SilNative
  SilFloatOfUnsigned(x, n) == SilNative
  SilFloatFits(a) == SilNative
  SilFloatWhole(a) == SilNative
  SilFloatBitsOf(a, n) == SilNative
  SilFloatOfBits(x, n) == SilNative
  SilFloatPrinted(a, n) == SilNative
  SilFloatRead(text, n) == SilNative
  SilFloatIsOdd(value) == SilNative
  SilRectOne(operation, r) == SilNative
  SilRectTwo(operation, r, s) == SilNative
  SilRectBy(operation, r, x, y) == SilNative
  SilFloatAtMost(a, b) == SilFloatLess(a, b) \/ SilFloatSame(a, b)
  SilFloatIsNan(a) == a = "nan"
  SilFloatMax(a, b) == IF SilFloatAtMost(a, b) THEN b ELSE a
  SilFloatMin(a, b) == IF SilFloatLess(b, a) THEN b ELSE a
  SilFloatToInt(a) ==
    IF SilFloatFits(a) THEN SilFloatWhole(a) ELSE Assert(FALSE, "tla-swift can't model a floating-point number outside the range of Int")
  SilFloatToUnsigned(a) ==
    IF SilFloatFits(a) THEN SilFloatWhole(a)
    ELSE IF SilFloatLess(a, "1.8446744073709552e+19") /\ ~SilFloatLess(a, "9.223372036854775807e+18")
    THEN SilFloatWhole(SilFloatTwo("sub", a, "9223372036854775808.0", 64)) + SilMin
    ELSE Assert(FALSE, "tla-swift can't model a floating-point number outside the range of UInt")
  SilFloatBits(a, n) ==
    IF a = "nan" THEN Assert(FALSE, "tla-swift can't model the bits of a NaN, which differ between processors") ELSE SilFloatBitsOf(a, n)
  SilFloatText(a, n) ==
    IF a = "nan" THEN Assert(FALSE, "tla-swift can't model the text of a NaN, which differs between processors") ELSE SilFloatPrinted(a, n)
  SilFloatFromBits(x, n) ==
    LET a == SilFloatOfBits(x, n) IN
    IF a = "nan" /\ (IF n = 64 THEN SilBitwise("and", x, 4503599627370495, 64) # 2251799813685248 ELSE SilBitwise("and", x, 8388607, 32) # 4194304)
    THEN Assert(FALSE, "tla-swift can't model a NaN that carries a payload") ELSE a
  SilFloatParsed(text, n) ==
    LET read == SilFloatRead(text, n) IN IF read = "" THEN SilNone ELSE [t |-> "some", v |-> read]
  """#

func silFractionBits(_ size: Int) -> Int { size == 64 ? 52 : 23 }

/// The number whose bits SIL prints for a floating-point literal, as TLA+.
func silFloatLiteral(_ text: String) -> String? {
  guard let start = text.range(of: "0x"),
    let bits = UInt64(text[start.upperBound...].prefix { $0.isHexDigit }, radix: 16)
  else { return nil }
  if text.contains("FPIEEE64") {
    let value = Double(bitPattern: bits)
    guard !value.isNaN || bits & ~(1 << 63) == Double.nan.bitPattern else { return nil }
    return "\"\(silDoubleText(value))\""
  }
  guard text.contains("FPIEEE32") else { return nil }
  let single = Float(bitPattern: UInt32(truncatingIfNeeded: bits))
  guard !single.isNaN || bits & ~(1 << 31) == Float.nan.bitPattern else { return nil }
  return "\"\(silDoubleText(Double(single)))\""
}

private let silFloatFunctions = [
  "sin", "cos", "tan", "asin", "acos", "atan", "sinh", "cosh", "tanh", "exp", "exp2", "log", "log2",
  "log10", "log1p", "expm1", "cbrt",
]

/// What a floating-point builtin gives. `nil` means that it is not translated.
func silFloatBuiltin(_ name: String, _ values: [String]) -> String? {
  guard !name.contains("FPIEEE80"), !name.contains("FPIEEE16"), !name.contains("FPIEEE128") else {
    return nil
  }
  let bits = name.hasSuffix("FPIEEE32") ? 32 : 64
  let a = values.first ?? "0"
  let b = values.count > 1 ? values[1] : "0"
  if name.hasPrefix("sitofp_") { return "SilFloatOfInt(\(a), \(bits))" }
  if name.hasPrefix("uitofp_"), let from = Int(silBetween(name, "_Int", "_") ?? "") {
    return from == 64
      ? "SilFloatOfUnsigned(\(a), \(bits))" : "SilFloatOfInt(SilU(\(a), \(from)), \(bits))"
  }
  if name == "fpext_FPIEEE32_FPIEEE64" { return a }
  if name == "fptrunc_FPIEEE64_FPIEEE32" { return "SilFloatOne(\"narrow\", \(a), 64)" }
  if let to = name.components(separatedBy: "_Int").last.flatMap({ Int($0) }) {
    if name.hasPrefix("fptosi_") { return "SilFloatToInt(\(a))" }
    if name.hasPrefix("fptoui_") {
      return to == 64 ? "SilFloatToUnsigned(\(a))" : "SilNarrow(SilFloatToInt(\(a)), \(to))"
    }
  }
  let less = "SilFloatLess(\(a), \(b))"
  let more = "SilFloatLess(\(b), \(a))"
  let isOrdered = "(~SilFloatIsNan(\(a)) /\\ ~SilFloatIsNan(\(b)))"
  func one(_ operation: String) -> String { "SilFloatOne(\"\(operation)\", \(a), \(bits))" }
  func two(_ operation: String) -> String { "SilFloatTwo(\"\(operation)\", \(a), \(b), \(bits))" }
  let operation = name.components(separatedBy: "_FPIEEE")[0]
  switch operation {
  case "fadd": return two("add")
  case "fsub": return two("sub")
  case "fmul": return two("mul")
  case "fdiv": return two("div")
  case "frem": return two("fmod")
  case "fneg": return one("neg")
  case "int_fabs": return one("abs")
  case "int_floor": return one("floor")
  case "int_ceil": return one("ceil")
  case "int_trunc": return one("trunc")
  case "int_rint": return one("even")
  case "int_round": return one("round")
  case "int_sqrt": return one("sqrt")
  case "int_pow" where bits == 64: return two("pow")
  case "int_fma":
    return values.count > 2 ? "SilFloatFma(\(a), \(b), \(values[2]), \(bits))" : nil
  case "fcmp_oeq": return "SilFloatSame(\(a), \(b))"
  case "fcmp_une": return "(~SilFloatSame(\(a), \(b)))"
  case "fcmp_one": return "(\(less) \\/ \(more))"
  case "fcmp_ueq": return "(~\(less) /\\ ~\(more))"
  case "fcmp_olt": return less
  case "fcmp_ogt": return more
  case "fcmp_ole": return "SilFloatAtMost(\(a), \(b))"
  case "fcmp_oge": return "SilFloatAtMost(\(b), \(a))"
  case "fcmp_ult": return "(~SilFloatAtMost(\(b), \(a)))"
  case "fcmp_ugt": return "(~SilFloatAtMost(\(a), \(b)))"
  case "fcmp_ule": return "(~\(more))"
  case "fcmp_uge": return "(~\(less))"
  case "fcmp_ord": return isOrdered
  case "fcmp_uno": return "(~\(isOrdered))"
  default:
    let function = String(operation.dropFirst("int_".count))
    guard operation.hasPrefix("int_"), bits == 64, silFloatFunctions.contains(function) else {
      return nil
    }
    return one(function)
  }
}

let silFloatLibrary: [String: String] = {
  var library = [
    "@$sSfySfSdcfC": "SilFloatOne(\"narrow\", $0, 64)",
    "@$sSdySdSfcfC": "$0",
    "@$sSo18_stdlib_squareRootyS2dFTo": "SilFloatOne(\"sqrt\", $0, 64)",
    "@$sSo17_stdlib_remainderyS2d_SdtFTo": "SilFloatTwo(\"remainder\", $0, $1, 64)",
    "@$sSo19_stdlib_squareRootfyS2fFTo": "SilFloatOne(\"sqrt\", $0, 32)",
    "@$sSo18_stdlib_remainderfyS2f_SftFTo": "SilFloatTwo(\"remainder\", $0, $1, 32)",
    "@$sSd11descriptionSSvg": "SilFloatText($0, 64)",
    "@$sSf11descriptionSSvg": "SilFloatText($0, 32)",
    "@float<": "SilFloatLess($0, $1)",
    "@float>": "SilFloatLess($1, $0)",
    "@float<=": "SilFloatAtMost($0, $1)",
    "@float>=": "SilFloatAtMost($1, $0)",
    "@float==": "SilFloatSame($0, $1)",
  ]
  for name in silFloatFunctions + ["sqrt", "floor", "ceil", "trunc", "round"] {
    let call = "SilFloatOne(\"\(name)\", $0, 64)"
    library["@$sSo\(name.count)\(name)yS2dFTo"] = call
    library["@\(name)"] = call
  }
  for name in ["pow", "hypot", "fmod", "atan2", "remainder"] {
    let call = "SilFloatTwo(\"\(name)\", $0, $1, 64)"
    library["@$sSo\(name.count)\(name)yS2d_SdtFTo"] = call
    library["@\(name)"] = call
  }
  library.merge(silDateLibrary) { first, _ in first }
  return library
}()

/// A Date is its distance from the start of 2001, which is what Foundation keeps.
private let silDateLibrary: [String: String] = {
  let start = "\"978307200.0\""
  func add(_ first: String, _ second: String) -> String {
    "SilFloatTwo(\"add\", \(first), \(second), 64)"
  }
  func subtract(_ first: String, _ second: String) -> String {
    "SilFloatTwo(\"sub\", \(first), \(second), 64)"
  }
  return [
    "Foundation.Date.init(timeIntervalSince1970: Double) -> Foundation.Date":
      subtract("$0", start),
    "Foundation.Date.timeIntervalSince1970.getter : Double": add("$0", start),
    "Foundation.Date.init(timeIntervalSinceReferenceDate: Double) -> Foundation.Date": "$0",
    "Foundation.Date.timeIntervalSinceReferenceDate.getter : Double": "$0",
    "static Foundation.Date.distantPast.getter : Foundation.Date": "\"-63114076800.0\"",
    "static Foundation.Date.distantFuture.getter : Foundation.Date": "\"63113904000.0\"",
    "Foundation.Date.timeIntervalSince(Foundation.Date) -> Double": subtract("$1", "$0"),
    "Foundation.Date.addingTimeInterval(Double) -> Foundation.Date": add("$1", "$0"),
    "static Foundation.Date.+ infix(Foundation.Date, Double) -> Foundation.Date": add("$0", "$1"),
    "static Foundation.Date.- infix(Foundation.Date, Double) -> Foundation.Date":
      subtract("$0", "$1"),
    "Foundation.Date.distance(to: Foundation.Date) -> Double": subtract("$0", "$1"),
    "static Foundation.Date.> infix(Foundation.Date, Foundation.Date) -> Bool":
      "SilFloatLess($1, $0)",
    "static Foundation.Date.< infix(Foundation.Date, Foundation.Date) -> Bool":
      "SilFloatLess($0, $1)",
    "static Foundation.Date.>= infix(Foundation.Date, Foundation.Date) -> Bool":
      "SilFloatAtMost($1, $0)",
    "static Foundation.Date.<= infix(Foundation.Date, Foundation.Date) -> Bool":
      "SilFloatAtMost($0, $1)",
    "static Foundation.Date.== infix(Foundation.Date, Foundation.Date) -> Bool":
      "SilFloatSame($0, $1)",
  ]
}()
