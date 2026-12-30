var n: Int8 = 0
func step() { n = Int8.max }
/// @always
func ok() -> Bool { return n != 127 }
