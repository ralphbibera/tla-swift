var n: Int = 0
var hi: Int = -2
func step() { if hi > 0 { for i in 0..<hi { n += i } } else { n = 7 } }
/// @always
func ok() -> Bool { return n != 7 }
