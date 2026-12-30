struct A { static let limit = 3 }
struct B { static let limit = 5 }
var n: Int = 0
func step() { n = A.limit * 10 + B.limit }
/// @always
func ok() -> Bool { return n != 35 }
