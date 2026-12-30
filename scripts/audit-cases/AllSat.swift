var xs: [Int] = []
var n: Int = 0
func step() { if xs.allSatisfy({ $0 > 5 }) && !xs.contains(where: { $0 > 5 }) { n = 1 } }
/// @always
func ok() -> Bool { return n != 1 }
