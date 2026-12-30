var n: Int = 0
var hi: Int = -1
func step() { for i in 0..<hi { n += i } }
/// @always
func ok() -> Bool { return n == 0 }
