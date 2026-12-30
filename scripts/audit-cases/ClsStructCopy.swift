final class Box { var v: Int = 0 }
struct S { var box: Box }
var a = Box()
var s = S(box: a)
func step() { var t = s; t.box.v = 6 }
/// @always
func ok() -> Bool { return a.v != 6 }
