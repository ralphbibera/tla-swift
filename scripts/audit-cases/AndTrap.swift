var xs: [Int] = []
var n: Int = 0
func step() { if xs.count > 0 && xs[0] == 1 { n = 1 } else { n = 2 } }
/// @always
func ok() -> Bool { return n != 2 }
