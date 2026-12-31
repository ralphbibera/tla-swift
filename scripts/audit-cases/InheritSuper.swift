class A { func f() -> Int { g() + 1 }; func g() -> Int { 1 } }
class B: A { override func f() -> Int { super.f() * 10 }; override func g() -> Int { super.g() + 1 } }
class C: B { override func g() -> Int { super.g() * 3 } }
final class D: C { override func f() -> Int { super.f() + g() } }
var n = 0
func step() { let all: [A] = [A(), B(), C(), D()]; for a in all { n = n * 1000 + a.f() } }
/// @always
func ok() -> Bool { n != 2030070076 }
