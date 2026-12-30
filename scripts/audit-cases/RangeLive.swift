var n: Int = 3
var d: Bool = false
func step() { if !d { for _ in 0..<n { n -= 1 }; d = true } }
/// @always
func ok() -> Bool { return n != 0 }
