struct Point { var x = 1; var y = 2 }
var point = Point()
func go() { swap(&point.x, &point.y) }
/// @always
func ok() -> Bool { point.x + point.y == 3 }
