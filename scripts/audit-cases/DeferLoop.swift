var n: Int = 0
func step() { if n == 0 { for i in 0..<2 { defer { n += 1 }; if i == 0 { continue }; n += 10 } } }
/// @always
func ok() -> Bool { return n != 12 }
