struct Q { var z: Int = 4 }
struct P { var id: Int = 0
 var q: Q = Q() }
var ps: [P] = [P(id: 1), P(id: 5)]
var n: Int = 0
func step() { n = ps.map(\.id)[1] * 10 + ps.map(\.q.z)[0] }
/// @always
func ok() -> Bool { return n != 54 }
