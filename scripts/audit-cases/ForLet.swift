var xs: [Int] = [1, 2, 3]
var n: Int = 0
func step() { if n == 0 { for x in xs where x != 2 { n = n * 10 + x } } }
/// @always
func ok() -> Bool { return n != 13 }
