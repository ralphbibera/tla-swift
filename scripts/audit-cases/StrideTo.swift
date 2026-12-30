var n: Int = 0
func step() { if n == 0 { for i in stride(from: 1, to: 6, by: 2) { n = n * 10 + i }; for i in stride(from: 5, to: 1, by: 2) { n = 999 } } }
/// @always
func ok() -> Bool { return n != 135 }
