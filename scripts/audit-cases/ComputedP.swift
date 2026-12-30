struct R { var w: Int = 2
 var h: Int = 3
 var area: Int { return w * h } }
var r = R()
func step() { r.w = 5 }
/// @always
func ok() -> Bool { return r.area != 15 }
