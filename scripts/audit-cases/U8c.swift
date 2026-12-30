var n: UInt8 = 0
var m: UInt8 = 200
func step() { n = m &+ 100 }
/// @always
func ok() -> Bool { return n != 44 }
