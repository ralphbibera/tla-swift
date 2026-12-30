struct C { var v: Int = 0
 mutating func bump() -> Bool { v += 1; return true } }
var c = C()
func step() { if c.v == 0 { if true || c.bump() { c.v += 10 } } }
/// @always
func ok() -> Bool { return c.v != 10 }
