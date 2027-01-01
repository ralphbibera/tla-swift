/// A CGRect with a negative width or height covers the same area as the one that starts at its other
/// corner. The real CGRect works out every property.
func silGeometryEffect(_ symbol: String) -> SilEffect? {
  if symbol == "@$sSo17CGRectEqualToRectySbSo0A0V_ACtFTo" {
    return SilEffect(result: "SilRectTwo(\"same\", $0, $1)")
  }
  let start = "@$sSo6CGRectV12CoreGraphicsE"
  let member =
    silRectMembers[symbol]
    ?? (symbol.hasPrefix(start) ? String(symbol.dropFirst(start.count)) : nil)
  guard let member else { return nil }
  func one(_ operation: String) -> SilEffect {
    SilEffect(result: "SilRectOne(\"\(operation)\", $0)")
  }
  func two(_ operation: String) -> SilEffect {
    SilEffect(result: "SilRectTwo(\"\(operation)\", $1, $0)")
  }
  switch member {
  case "4minXAC7CGFloatVvg": return one("minX")
  case "4midXAC7CGFloatVvg": return one("midX")
  case "4maxXAC7CGFloatVvg": return one("maxX")
  case "4minYAC7CGFloatVvg": return one("minY")
  case "4midYAC7CGFloatVvg": return one("midY")
  case "4maxYAC7CGFloatVvg": return one("maxY")
  case "5widthAC7CGFloatVvg": return one("width")
  case "6heightAC7CGFloatVvg": return one("height")
  case "7isEmptySbvg": return one("isEmpty")
  case "6isNullSbvg": return one("isNull")
  case "10isInfiniteSbvg": return one("isInfinite")
  case "12standardizedABvg": return one("standardized")
  case "8integralABvg": return one("integral")
  case "4nullABvgZ": return SilEffect(result: silNullRect)
  case "8containsySbSo7CGPointVF":
    return SilEffect(result: "SilRectBy(\"contains\", $1, $0.x, $0.y)")
  case "8containsySbABF": return two("contains")
  case "10intersectsySbABF": return two("intersects")
  case "12intersectionyA2BF": return two("intersection")
  case "5unionyA2BF": return two("union")
  case "8offsetBy2dx2dyAbC7CGFloatV_AHtF":
    return SilEffect(result: "SilRectBy(\"offset\", $2, $0, $1)")
  case "7insetBy2dx2dyAbC7CGFloatV_AHtF":
    return SilEffect(result: "SilRectBy(\"inset\", $2, $0, $1)")
  case "==": return SilEffect(result: "SilRectTwo(\"same\", $0, $1)")
  default: return nil
  }
}

/// The members of CGRect outside Apple's systems, where it is a type of Foundation.
private let silRectMembers: [String: String] = {
  let (rect, number) = ("Foundation.CGRect", "Foundation.CGFloat")
  var members = [
    "static \(rect).== infix(\(rect), \(rect)) -> Bool": "==",
    "\(rect).isEmpty.getter : Bool": "7isEmptySbvg",
    "\(rect).isNull.getter : Bool": "6isNullSbvg",
    "\(rect).isInfinite.getter : Bool": "10isInfiniteSbvg",
    "\(rect).standardized.getter : \(rect)": "12standardizedABvg",
    "\(rect).integral.getter : \(rect)": "8integralABvg",
    "\(rect).contains(Foundation.CGPoint) -> Bool": "8containsySbSo7CGPointVF",
    "\(rect).contains(\(rect)) -> Bool": "8containsySbABF",
    "\(rect).intersects(\(rect)) -> Bool": "10intersectsySbABF",
    "\(rect).intersection(\(rect)) -> \(rect)": "12intersectionyA2BF",
    "\(rect).union(\(rect)) -> \(rect)": "5unionyA2BF",
    "\(rect).offsetBy(dx: \(number), dy: \(number)) -> \(rect)": "8offsetBy2dx2dyAbC7CGFloatV_AHtF",
    "\(rect).insetBy(dx: \(number), dy: \(number)) -> \(rect)": "7insetBy2dx2dyAbC7CGFloatV_AHtF",
  ]
  for name in ["minX", "midX", "maxX", "minY", "midY", "maxY", "width", "height"] {
    members["\(rect).\(name).getter : \(number)"] = "\(name.count)\(name)AC7CGFloatVvg"
  }
  return members
}()

/// Constants of Foundation that are variables outside Apple's systems.
let silLibraryConstants = [
  "Foundation.Date.distantPast.unsafeMutableAddressor : Foundation.Date": "\"-63114076800.0\"",
  "Foundation.Date.distantFuture.unsafeMutableAddressor : Foundation.Date": "\"63113904000.0\"",
  "Foundation.CGRect.null.unsafeMutableAddressor : Foundation.CGRect": silNullRect,
]

private let silNullRect =
  "[origin |-> [x |-> \"inf\", y |-> \"inf\"], size |-> [width |-> \"0.0\", height |-> \"0.0\"]]"
