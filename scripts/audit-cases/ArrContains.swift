var xs: [Int] = [2, 4]
var n: Int = 0
func step() { if n == 0 { n = (xs.contains(4) ? 10 : 0) + (xs.contains(3) ? 1 : 2) } }
/// @always
func ok() -> Bool { return n != 12 }
