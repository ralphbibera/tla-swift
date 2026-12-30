var n: Int = 0
func step() { for i in 3..<1 { n += i } }
/// @always
func ok() -> Bool { return n == 0 }
