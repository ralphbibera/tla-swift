class Base { func f(_ n: Int) -> Int { n } }
class Child: Base { override func f(_ n: Int) -> Int { 10 / n } }
var r = 0
func step() { let b: Base = Child(); r = b.f(0) }
/// @always
func ok() -> Bool { r != 999 }
