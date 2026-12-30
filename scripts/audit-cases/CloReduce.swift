var n: Int = 0
var xs: [Int] = [1, 2, 3]
func step() { if n == 0 { n = xs.reduce(0) { $0 * 10 + $1 } } }
/// @always
func ok() -> Bool { return n != 123 }
