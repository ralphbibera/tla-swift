var n: Int = 0
func step() { if n == 0 { defer { n *= 2 }; for i in 0..<5 { if i == 2 { break }; n += 1 } } }
/// @always
func ok() -> Bool { return n != 4 }
