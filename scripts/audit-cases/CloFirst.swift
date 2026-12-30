var n: Int = 0
var xs: [Int] = [1, 2, 3]
func step() { n = xs.first(where: { $0 > 1 }) ?? 9 }
/// @always
func ok() -> Bool { return n != 2 }
