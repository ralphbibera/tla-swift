var n: Int = 0
func step() { if n == 0 { defer { n = n * 2 }; defer { n += 3 }; n = 1 } }
/// @always
func ok() -> Bool { return n != 8 }
