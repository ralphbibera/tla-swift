var n: Int8 = 127
var hit: Bool = false
func step() { if !hit { n = n + 1; hit = true } }
/// @always
func ok() -> Bool { return n > 0 }
