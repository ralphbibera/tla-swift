var xs: [Int] = [1, 2, 3]
var n: Int = 0
func step() { if n == 0 { var t = 0; for x in xs.reversed() { t = t * 10 + x }; xs.reverse(); n = t * 10 + xs[0] } }
/// @always
func ok() -> Bool { return n != 3213 }
