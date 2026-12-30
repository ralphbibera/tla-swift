var n: UInt8 = 1
var hit: Bool = false
func step() { if !hit { n = n &- 2; hit = true } }
/// @always
func ok() -> Bool { return n < 10 }
