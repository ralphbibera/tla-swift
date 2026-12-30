var d: [Int: Int] = [1: 10, 2: 20]
var t: Int = 0
func step() { if t == 0 { for (k, v) in d { t += k * v } } }
/// @always
func ok() -> Bool { return t != 50 }
