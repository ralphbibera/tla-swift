var n: Int = 0
var k: Int = 7
func step() { let x = Double(k) / 2; let y = -x; n = Int(x) * 10 + (Int(y) == -3 ? 1 : 0) }
/// @always
func ok() -> Bool { return n != 31 }
