var n: Int = 0
var xs: [Int] = [1, 2, 3]
func step() { var sum = 0; xs.forEach { sum += $0 }; n = sum }
/// @always
func ok() -> Bool { return n != 6 }
