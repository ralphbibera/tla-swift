struct P { var v: Int = 0 }
var n: Int = 0
var ps: [P] = [P(v: 3), P(v: 7)]
func step() { let k = 7; n = ps.first(where: { $0.v == k })?.v ?? 0 }
/// @always
func ok() -> Bool { return n != 7 }
