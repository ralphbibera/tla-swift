var xs: [Int] = [5, 6]
var n: Int = 0
func step() { if n == 0 { for (i, x) in xs.enumerated() { xs[1] = 9; n = n * 10 + i + x } } }
/// @always
func ok() -> Bool { return n != 57 }
