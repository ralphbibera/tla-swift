struct P: Hashable { var x = 0.0 }
var n = 0
func step() { let s: Set<P> = [P(x: 0.1 + 0.2), P(x: 0.3)]; n = s.count }
/// @always
func ok() -> Bool { n != 2 }
