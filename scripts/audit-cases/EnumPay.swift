enum S { case idle
 case run(Int) }
var s: S = .idle
var n: Int = 0
func step() { switch s { case .idle: s = .run(2)
 case .run(let k): n = k } }
/// @always
func ok() -> Bool { return n != 2 }
