var n: UInt8 = 0
var m: Int = 300
func step() { n = UInt8(truncatingIfNeeded: m) }
/// @always
func ok() -> Bool { return n != 44 }
