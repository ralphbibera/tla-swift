class Base { func f(_ x: Int) -> Int { x }; func f(_ x: String) -> Int { x.count * 10 }; func f(_ x: Int, _ y: Int) -> Int { 7 } }
class Sub: Base { override func f(_ x: String) -> Int { x.count * 100 } }
class Leaf: Sub { override func f(_ x: Int) -> Int { x * 1000 }; override func f(_ x: String) -> Int { 5 } }
var n = 0
func step() { let all: [Sub] = [Sub(), Leaf()]; for s in all { n += s.f(1) + s.f("ab") + s.f(1, 2) } }
/// @always
func ok() -> Bool { n != 1220 }
