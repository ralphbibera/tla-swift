var n: Int = -7
var r: Int = 0
func step() { r = n % 3; n /= -2 }
/// @always
func ok() -> Bool { return !(r == -1 && n == 3) }
