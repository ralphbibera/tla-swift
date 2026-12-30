final class Box { var v: Int = 0 }
struct S { var box = Box() }
var p = S()
var q = S()
func step() { q = p; q.box.v = 5 }
/// @always
func ok() -> Bool { return p.box.v != 5 }
