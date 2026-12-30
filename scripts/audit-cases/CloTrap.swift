var xs: [Int] = [1, 0]
var n: Int = 0
func step() { n = xs.map { 6 / $0 }.count }
/// @always
func ok() -> Bool { return true }
