final class Box { var v: Int = 0 }
var a = Box()
var d: [Int: Box] = [:]
func step() { d[1] = a; a.v = 3 }
/// @always
func ok() -> Bool { return (d[1]?.v ?? 0) != 3 }
