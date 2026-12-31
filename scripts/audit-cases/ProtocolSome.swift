protocol Shape { var area: Int { get } }
struct Circle: Shape { let r: Int; var area: Int { r * r * 3 } }
var area = 0
func add(_ shapes: [some Shape]) { area = shapes.map { $0.area }.reduce(0, +) }
/// @always
func ok() -> Bool { area % 3 == 0 }
