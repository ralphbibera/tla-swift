
var n = 0
func step() {
  let s = "abc"; var i = s.startIndex; while i < s.endIndex { if s[i] == "b" { n = s.distance(from: s.startIndex, to: i) + 5 }; i = s.index(after: i) }
}
/// @always
func ok() -> Bool { n != 6 }
