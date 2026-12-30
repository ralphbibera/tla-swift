var b: UInt8 = 200
var n: Int = 0
func step() { n = Int(clamping: b) + Int(Int8(clamping: b)) }
/// @always
func ok() -> Bool { return n != 327 }
