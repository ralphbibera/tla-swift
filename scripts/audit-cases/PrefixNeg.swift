var xs: [Int] = [1, 2]
var k: Int = -1
func step() { xs = Array(xs.prefix(k)) }
/// @always
func ok() -> Bool { return true }
