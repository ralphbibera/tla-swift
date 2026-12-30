var n: Int = 0
var x: Double = -1.5
func step() { n = (x < -1.25 ? 100 : 0) + (x > 0 ? 10 : 0) + (abs(x) >= 1.5 ? 1 : 0) }
/// @always
func ok() -> Bool { return n != 101 }
