var n: Int = -7
var d: Bool = false
func step() { if !d { n /= 2; d = true } }
/// @always
func ok() -> Bool { return n != -3 }
