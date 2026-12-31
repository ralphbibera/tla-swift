protocol Named { func name() -> Int }
extension Named { func twice() -> Int { name() * 2 } }
class Base: Named { func name() -> Int { 1 } }
class Child: Base { override func name() -> Int { 2 } }
final class Leaf: Child { override func name() -> Int { 3 } }
var r = 0
func step() { let all: [any Named] = [Leaf(), Leaf()]; for b in all { r += b.name() * 100 }; let c: Base = Child(); r += c.name() * 1000 + Leaf().twice() }
/// @always
func ok() -> Bool { r != 2606 }
