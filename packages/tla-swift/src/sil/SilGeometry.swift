/// A CGRect with a negative width or height covers the same area as the one that starts at its other
/// corner, and every property but `origin` and `size` is that of the area.
let silGeometryModule = #"""
  SilLow(start, length) == IF length < 0 THEN start + length ELSE start
  SilLength(length) == IF length < 0 THEN -length ELSE length
  SilHalf(x) == IF x % 2 = 0 THEN x \div 2 ELSE SilInexact
  SilArea(r) ==
    [origin |-> [x |-> SilLow(r.origin.x, r.size.width), y |-> SilLow(r.origin.y, r.size.height)],
     size |-> [width |-> SilLength(r.size.width), height |-> SilLength(r.size.height)]]
  SilRectHas(rect, p) ==
    LET r == SilArea(rect)
    IN r.origin.x <= p.x /\ p.x < r.origin.x + r.size.width /\ r.origin.y <= p.y /\ p.y < r.origin.y + r.size.height
  SilRectMoved(r, dx, dy) == [SilArea(r) EXCEPT !.origin.x = @ + dx, !.origin.y = @ + dy]
  SilRectInset(rect, dx, dy) ==
    LET r == SilArea(rect)
        width == r.size.width - 2 * dx
        height == r.size.height - 2 * dy
    IN IF width < 0 \/ height < 0 THEN Assert(FALSE, "tla-swift can't model CGRect.null")
       ELSE [origin |-> [x |-> r.origin.x + dx, y |-> r.origin.y + dy], size |-> [width |-> width, height |-> height]]
  """#

func silGeometryEffect(_ symbol: String) -> SilEffect? {
  if symbol == "@$sSo17CGRectEqualToRectySbSo0A0V_ACtFTo" {
    return SilEffect(result: "(SilArea($0) = SilArea($1))")
  }
  let start = "@$sSo6CGRectV12CoreGraphicsE"
  guard symbol.hasPrefix(start) else { return nil }
  switch symbol.dropFirst(start.count) {
  case "4minXAC7CGFloatVvg": return SilEffect(result: "SilArea($0).origin.x")
  case "4minYAC7CGFloatVvg": return SilEffect(result: "SilArea($0).origin.y")
  case "5widthAC7CGFloatVvg": return SilEffect(result: "SilLength($0.size.width)")
  case "6heightAC7CGFloatVvg": return SilEffect(result: "SilLength($0.size.height)")
  case "4maxXAC7CGFloatVvg":
    return SilEffect(result: "(SilArea($0).origin.x + SilLength($0.size.width))")
  case "4maxYAC7CGFloatVvg":
    return SilEffect(result: "(SilArea($0).origin.y + SilLength($0.size.height))")
  case "4midXAC7CGFloatVvg":
    return SilEffect(result: "(SilArea($0).origin.x + SilHalf(SilLength($0.size.width)))")
  case "4midYAC7CGFloatVvg":
    return SilEffect(result: "(SilArea($0).origin.y + SilHalf(SilLength($0.size.height)))")
  case "7isEmptySbvg": return SilEffect(result: "($0.size.width = 0 \\/ $0.size.height = 0)")
  // A null or infinite rect can't be made here, because its numbers have no exact form.
  case "6isNullSbvg", "10isInfiniteSbvg": return SilEffect(result: "FALSE")
  case "12standardizedABvg": return SilEffect(result: "SilArea($0)")
  case "8containsySbSo7CGPointVF": return SilEffect(result: "SilRectHas($1, $0)")
  case "8offsetBy2dx2dyAbC7CGFloatV_AHtF": return SilEffect(result: "SilRectMoved($2, $0, $1)")
  case "7insetBy2dx2dyAbC7CGFloatV_AHtF": return SilEffect(result: "SilRectInset($2, $0, $1)")
  default: return nil
  }
}
