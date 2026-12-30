var xs: [Int] = [4, 5, 6]
var n: Int = 0
func step() { if n == 0 { let p = Array(xs.prefix(2)); n = p[0] * 100 + p[1] * 10 + xs.prefix(10).count } }
/// @always
func ok() -> Bool { return n != 453 }
