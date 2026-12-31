class Base { func f() -> Int { 1 } }
class Child: Base { override func f() -> Int { 2 }; func only() -> Int { 30 } }
class Leaf: Child { override func f() -> Int { 3 } }
var r = 0
func step() { let all: [Base] = [Base(), Child(), Leaf()]; for b in all { if let c = b as? Child { r += c.only() + c.f() }; if b is Leaf { r += 100 }; if type(of: b) == Child.self { r += 1000 } } }
/// @always
func ok() -> Bool { r != 1165 }
