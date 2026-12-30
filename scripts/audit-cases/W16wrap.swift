var n: Int16 = 32767
var d: Bool = false
func step() { if !d { n = n &+ 1; d = true } }
/// @always
func ok() -> Bool { return n > 0 }
