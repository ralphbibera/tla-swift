// audit: refused
class Base { func f(a: Int) -> Int { a }; func f(b: Int) -> Int { b * 10 } }
class Sub: Base { override func f(a: Int) -> Int { a * 100 } }
var n = 0
func step() { let all: [Base] = [Base(), Sub()]; n = all.reduce(0) { $0 + $1.f(a: 1) + $1.f(b: 2) } }
/// @always
func ok() -> Bool { n != 141 }
