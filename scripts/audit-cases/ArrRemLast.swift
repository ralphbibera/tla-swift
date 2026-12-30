var xs: [Int] = [10, 20, 30]
var n: Int = 0
func step() { if n == 0 { let v = xs.removeLast(); n = v * 10 + xs.count } }
/// @always
func ok() -> Bool { return n != 302 }
