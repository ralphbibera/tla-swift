var n: Int = 0
var x: Double = 1
func step() { let y = x / 3; if y * 3 == 1 { n = 1 } }
/// @always
func ok() -> Bool { return n != 1 }
