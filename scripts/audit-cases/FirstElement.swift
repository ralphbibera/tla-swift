var n: Int = 0
var xs: [Int] = [7, 8]
func step() { n = xs.first ?? 0 }
/// @always
func ok() -> Bool { return n != 7 }
