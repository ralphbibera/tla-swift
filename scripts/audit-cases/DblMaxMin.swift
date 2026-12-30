var n: Int = 0
var x: Double = 2.5
func step() { n = Int(max(x, -x) * 10) + Int(min(x, 0) * 10) }
/// @always
func ok() -> Bool { return n != 25 }
