var xs: [Int] = [4, 5]
var n: Int = 0
func step() { if n == 0 { n = xs.removeFirst(); n = n * 10 + xs.count } }
/// @always
func ok() -> Bool { return n != 41 }
