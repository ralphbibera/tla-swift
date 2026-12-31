/// A CGRect with a negative width or height covers the same area as the one that starts at its other
/// corner. The real CGRect works out every property.
func silGeometryEffect(_ symbol: String) -> SilEffect? {
  if symbol == "@$sSo17CGRectEqualToRectySbSo0A0V_ACtFTo" {
    return SilEffect(result: "SilRectTwo(\"same\", $0, $1)")
  }
  let start = "@$sSo6CGRectV12CoreGraphicsE"
  guard symbol.hasPrefix(start) else { return nil }
  func one(_ operation: String) -> SilEffect {
    SilEffect(result: "SilRectOne(\"\(operation)\", $0)")
  }
  func two(_ operation: String) -> SilEffect {
    SilEffect(result: "SilRectTwo(\"\(operation)\", $1, $0)")
  }
  switch symbol.dropFirst(start.count) {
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
  case "4nullABvgZ":
    let corner = "[x |-> \"inf\", y |-> \"inf\"]"
    return SilEffect(
      result: "[origin |-> \(corner), size |-> [width |-> \"0.0\", height |-> \"0.0\"]]")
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
  default: return nil
  }
}
