var n: Int = 0
func step() { if n == 0 { for i in 0..<3 { for j in 0..<i { n = n * 10 + i + j } } } }
/// @always
func ok() -> Bool { return n != 123 }
