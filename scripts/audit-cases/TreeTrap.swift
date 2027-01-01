indirect enum E { case n(Int), div(E, E); var v: Int { switch self { case .n(let x): return x; case let .div(a, b): return a.v / b.v } } }
var r = 0
func step() { r = E.div(.n(4), .div(.n(0), .n(3))).v }
/// @always
func ok() -> Bool { r != -999 }
