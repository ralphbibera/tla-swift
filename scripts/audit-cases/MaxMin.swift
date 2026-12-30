var n: Int = 0
var u: UInt8 = 200
func step() { if n == 0 { n = max(1, 3) * 1000 + min(1, 3) * 100 + Int(max(u, 1)) + Int(min(u, 1)) } }
/// @always
func ok() -> Bool { return n != 3301 }
