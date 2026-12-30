var n: UInt8 = 129
var d: Bool = false
func step() { if !d { n = (n << 1) | (n >> 7); d = true } }
/// @always
func ok() -> Bool { return n != 3 }
