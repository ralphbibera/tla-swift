var n = 0
func step() {
  let s = "abc"; if s.index(s.startIndex, offsetBy: 4, limitedBy: s.endIndex) == nil, s.index(s.startIndex, offsetBy: 3, limitedBy: s.endIndex) == s.endIndex { n = 1 }
}
/// @always
func ok() -> Bool { n != 1 }
