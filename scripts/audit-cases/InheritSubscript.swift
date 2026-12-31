class Base { var a = [1, 2, 3]; subscript(i: Int) -> Int { get { a[i] } set { a[i] = newValue } } }
class Child: Base { override subscript(i: Int) -> Int { get { super[i] * 10 } set { super[i] = newValue + 1 } } }
var r = 0
func step() { let b: Base = Child(); b[1] = 6; r = b[1] + b.a[1] }
/// @always
func ok() -> Bool { r != 77 }
