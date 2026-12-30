var n: Int = 0
var xs: [Int] = [1, 2, 3]
func step() { let ys = xs.map { $0 + 1 }; n = ys[0] * 100 + ys[1] * 10 + ys[2] }
/// @always
func ok() -> Bool { return n != 234 }
