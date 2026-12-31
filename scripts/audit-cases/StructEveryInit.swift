struct Circle { var r = 1 }
var least = 0
func use(_ circle: Circle) { least = min(least, circle.r) }
/// @always
func ok() -> Bool { least == 0 }
