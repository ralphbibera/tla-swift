struct P { var b: UInt8 = 255 }
var p = P()
var d: Bool = false
func step() { if !d { p.b = p.b &+ 1; d = true } }
/// @always
func ok() -> Bool { return p.b != 0 }
