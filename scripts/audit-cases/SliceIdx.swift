var xs: [Int] = [1, 2, 3, 4]
var n: Int = 0
func step() { let s = xs[1..<3]; n = s[1] }
/// @always
func ok() -> Bool { return n != 2 }
