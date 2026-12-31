struct Bad: Error {}
class Base { func f(_ n: Int) throws -> Int { if n > 1 { throw Bad() }; return n } }
class Child: Base { override func f(_ n: Int) -> Int { n * 5 } }
var r = 0
func step() { let all: [Base] = [Base(), Child()]; for b in all { r = r * 100 + ((try? b.f(2)) ?? 9) + ((try? b.f(1)) ?? 9) } }
/// @always
func ok() -> Bool { r != 1015 }
