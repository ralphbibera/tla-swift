var n: Int = 0
var xs: [Int] = [1, 2]
func step() { if n == 0 { xs.forEach { x in xs.forEach { y in n += x * y } }; n *= 2 } }
/// @always
func ok() -> Bool { return n != 18 }
