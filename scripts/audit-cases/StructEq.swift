struct P: Equatable { var x: Int = 0
 var y: Int = 0 }
var p = P()
func step() { p = P(x: 1, y: 2) }
/// @always
func ok() -> Bool { return p != P(x: 1, y: 2) }
