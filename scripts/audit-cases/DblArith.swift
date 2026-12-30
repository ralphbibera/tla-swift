var n: Int = 0
var x: Double = 0.5
func step() { if n == 0 { x = x * 2.5 + 1.75; if x == 3.0 { n = 3 } } }
/// @always
func ok() -> Bool { return n != 3 }
