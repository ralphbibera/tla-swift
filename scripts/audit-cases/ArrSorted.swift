var xs: [Int] = [3, 1, 2]
var n: Int = 0
func step() { if n == 0 { let ys = xs.sorted(); n = ys[0] * 100 + ys[1] * 10 + xs[0] } }
/// @always
func ok() -> Bool { return n != 123 }
