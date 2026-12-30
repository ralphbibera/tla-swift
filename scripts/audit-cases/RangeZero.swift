var n: Int = 0
var hi: Int = 0
func step() { for i in 0..<hi { n += i + 1 } }
/// @always
func ok() -> Bool { return n != 0 }
