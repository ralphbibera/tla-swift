struct P { var v: Int = 0 }
var ps: [P] = [P(), P()]
func step() { ps[0].v = 3 }
/// @always
func ok() -> Bool { return !(ps[0].v == 3 && ps[1].v == 0) }
