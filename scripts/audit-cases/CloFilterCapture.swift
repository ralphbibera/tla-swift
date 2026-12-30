var n: Int = 0
var xs: [Int] = [1, 2, 3]
func step() { let low = xs[0]; let ys = xs.filter { $0 > low }; n = ys[0] * 100 + ys[1] * 10 }
/// @always
func ok() -> Bool { return n != 230 }
