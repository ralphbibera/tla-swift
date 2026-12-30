var xs: [Int] = [1, 2, 3]
var n: Int = 0
func step() { if n == 0 { xs.swapAt(0, 2); n = xs[0] * 100 + xs[1] * 10 + xs[2] } }
/// @always
func ok() -> Bool { return n != 321 }
