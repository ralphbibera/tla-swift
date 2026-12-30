var n: Int = 0
var x: Double = 0.1
func step() { if x + 0.2 != 0.3 { n = 1 } }
/// @always
func ok() -> Bool { return n != 1 }
