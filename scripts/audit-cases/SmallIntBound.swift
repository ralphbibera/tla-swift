var n = 0
/// @range(250...255)
func store(_ x: UInt8) { n = x == 255 ? 1 : 0 }
/// @always
func ok() -> Bool { n == 0 }
