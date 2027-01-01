// audit: refused

var n = 0
func step() {
  let s = "xabc"; let t = s.dropFirst(); n = s.distance(from: s.startIndex, to: t.startIndex)
}
/// @always
func ok() -> Bool { n != 1 }
