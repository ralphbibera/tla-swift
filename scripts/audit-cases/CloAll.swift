var n: Int = 0
var xs: [Int] = []
func step() { if xs.allSatisfy({ $0 > 5 }) { n = 5 } }
/// @always
func ok() -> Bool { return n != 5 }
