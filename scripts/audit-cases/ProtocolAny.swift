protocol Shape { var area: Int { get } }
struct Circle: Shape { let r: Int; var area: Int { r * r * 3 } }
struct Square: Shape { let side: Int; var area: Int { side * side } }
var area = 0
func grow(_ shape: any Shape) { area = shape.area }
/// @always
func ok() -> Bool { area % 3 == 0 && area != 9 }
