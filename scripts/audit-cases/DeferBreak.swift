var n: Int = 0
func step() { if n == 0 { for i in 0..<5 { defer { n += 1 }; if i == 2 { break } } } }
/// @always
func ok() -> Bool { return n != 3 }
