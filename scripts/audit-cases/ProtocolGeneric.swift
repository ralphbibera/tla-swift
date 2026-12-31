protocol Shape { var area: Int { get } }
struct Circle: Shape { let r: Int; var area: Int { r * r * 3 } }
struct Square: Shape { let side: Int; var area: Int { side * side } }
struct Canvas {
  private(set) var area = 0
  init() {}
  mutating func add<S: Shape>(_ shape: S) { area = shape.area }
}
/// @always
func ok(_ canvas: Canvas) -> Bool { canvas.area != 4 }
