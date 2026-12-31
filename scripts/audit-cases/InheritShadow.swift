class Base { private var n = 1; func a() -> Int { n += 1; return n } }
final class Child: Base { private var n = 10; func b() -> Int { n += 1; return n } }
var r = 0
func step() { let c = Child(); r = c.a() + c.b() }
/// @always
func ok() -> Bool { r != 13 }
