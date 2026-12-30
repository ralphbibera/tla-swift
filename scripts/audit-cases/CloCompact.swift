var n: Int = 0
var xs: [Int] = [1, 2, 3]
func step() { let ys = xs.compactMap { $0 == 2 ? nil : $0 }; n = ys[0] * 10 + ys[1] }
/// @always
func ok() -> Bool { return n != 13 }
