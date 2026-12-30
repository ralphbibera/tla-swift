var n: Int = 0
func step() { if n == 0 { for i in stride(from: 1, through: 5, by: 2) { n = n * 10 + i }; for i in stride(from: 4, through: 1, by: -2) { n = n * 10 + i } } }
/// @always
func ok() -> Bool { return n != 13542 }
