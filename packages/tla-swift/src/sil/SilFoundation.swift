let silFoundationLibrary = [
  "(extension in Foundation):String.init(format: String, _: CVarArg...) -> String":
    "SilFormatted($0, $1)",
  "(extension in Foundation):String.init(format: String, arguments: [CVarArg]) -> String":
    "SilFormatted($0, $1)",
  "@$sSo6NSNullCABycfC": "[silNull |-> TRUE]",
  "(extension in Foundation):__C.NSNumber.init(integerLiteral: Int) -> __C.NSNumber":
    "SilNumber(\"Int\", $0)",
  "@$sSo8NSNumberC5valueABSb_tcfC": "SilNumber(\"Bool\", $0)",
  "@$sSo8NSNumberC5valueABSi_tcfC": "SilNumber(\"Int\", $0)",
  "@$sSo8NSNumberC5valueABSu_tcfC": "SilNumber(\"UInt\", $0)",
  "@$sSo8NSNumberC5valueABs4Int8V_tcfC": "SilNumber(\"Int8\", $0)",
  "@$sSo8NSNumberC5valueABs5UInt8V_tcfC": "SilNumber(\"UInt8\", $0)",
  "@$sSo8NSNumberC5valueABs5Int16V_tcfC": "SilNumber(\"Int16\", $0)",
  "@$sSo8NSNumberC5valueABs6UInt16V_tcfC": "SilNumber(\"UInt16\", $0)",
  "@$sSo8NSNumberC5valueABs5Int32V_tcfC": "SilNumber(\"Int32\", $0)",
  "@$sSo8NSNumberC5valueABs6UInt32V_tcfC": "SilNumber(\"UInt32\", $0)",
  "@$sSo8NSNumberC5valueABs5Int64V_tcfC": "SilNumber(\"Int64\", $0)",
  "@$sSo8NSNumberC5valueABs6UInt64V_tcfC": "SilNumber(\"UInt64\", $0)",
  "@$sSo8NSNumberC5valueABSd_tcfC": "SilNumber(\"Double\", $0)",
  "@$sSo8NSNumberC5valueABSf_tcfC": "SilNumber(\"Float\", $0)",
  "@NSValue.objCType!getter.foreign": "[silCString |-> $0.encoding]",
  "@$sSS7cStringSSSPys4Int8VG_tcfC": "$0.silCString",
  "@NSNumber.boolValue!getter.foreign": "(~SilFloatSame($0.number, \"0.0\"))",
  "@NSNumber.compare!foreign":
    #"[t |-> IF SilFloatSame($1.number, $0.number) THEN "orderedSame" ELSE IF SilFloatLess($1.number, $0.number) THEN "orderedAscending" ELSE "orderedDescending"]"#,
  "@$sSo18NSComparisonResultVSQSCSQ2eeoiySbx_xtFZTW": "($0 = $1)",
  "@$sS2cEycfC": "0",
  // A Duration is its number of nanoseconds.
  "@$ss8DurationV7secondsyABxSzRzlFZ": "($0 * 1000000000)",
  "@$ss8DurationV12millisecondsyABxSzRzlFZ": "($0 * 1000000)",
  "@$ss8DurationV12microsecondsyABxSzRzlFZ": "($0 * 1000)",
  "@$ss8DurationV11nanosecondsyABxSzRzlFZ": "$0",
]

let silFoundationModule = #"""
  SilScaled(x) ==
    IF x < -9007199254740992 \/ x >= 9007199254740992
    THEN Assert(FALSE, "tla-swift can't scale this NSNumber") ELSE SilFloatOfInt(x, 64)
  SilNumber(kind, x) ==
    CASE kind = "Bool" -> [number |-> IF x THEN "1.0" ELSE "0.0", encoding |-> "c"]
      [] kind = "Float" -> [number |-> x, encoding |-> "f"]
      [] kind = "Double" -> [number |-> x, encoding |-> "d"]
      [] kind = "Int8" -> [number |-> SilScaled(x), encoding |-> "c"]
      [] kind = "UInt8" -> [number |-> SilScaled(SilU(x, 8)), encoding |-> "s"]
      [] kind = "Int16" -> [number |-> SilScaled(x), encoding |-> "s"]
      [] kind = "UInt16" -> [number |-> SilScaled(SilU(x, 16)), encoding |-> "i"]
      [] kind = "Int32" -> [number |-> SilScaled(x), encoding |-> "i"]
      [] kind = "UInt32" -> [number |-> SilScaled(SilU(x, 32)), encoding |-> "q"]
      [] kind \in {"Int", "Int64"} \/ (kind \in {"UInt", "UInt64"} /\ x >= 0) ->
        [number |-> SilScaled(x), encoding |-> "q"]
      [] OTHER -> Assert(FALSE, "tla-swift can't model this NSNumber conversion")
  """#
