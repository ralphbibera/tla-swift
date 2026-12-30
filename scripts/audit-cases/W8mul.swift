var n: UInt8 = 16
func step() { n = n &* 17 }
/// @always
func ok() -> Bool { return n != 16 || true && n == 0 }
