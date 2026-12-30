var n: Int = 0
func step() { if n == 0 { for i in stride(from: 3, to: 0, by: -1) { n = n * 10 + i } } }
/// @always
func ok() -> Bool { return n != 321 }
