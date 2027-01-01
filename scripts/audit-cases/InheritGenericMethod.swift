// audit: refused
class Base { func f<T>(_ x: T, _ y: [T]) -> Int { y.count } }
class Child: Base { override func f<T>(_ x: T, _ y: [T]) -> Int { y.count * 10 } }
var r = 0
func step() { let all: [Base] = [Base(), Child()]; for b in all { r = r * 100 + b.f(1, [1, 2]) } }
/// @always
func ok() -> Bool { r != 220 }
