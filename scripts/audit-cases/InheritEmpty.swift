class Base { var n = 0; func up() { n += 1 } }
final class Child: Base {}
let child = Child()
func step() { child.up(); child.n += 1 }
/// @always
func ok() -> Bool { child.n != 2 }
