var xs: [Int] = [1, 2, 3]
var n: Int = 0
func step() { if n == 0 { xs.removeLast(2); n = xs[0] * 10 + xs.count } }
/// @always
func ok() -> Bool { return n != 11 }
