class Base { let name: String; var n: Int; init(_ n: Int) { self.n = n; name = "b"; tune() }; convenience init(twice: Int) { self.init(twice * 2) }; func tune() { n += 1 } }
class Child: Base { var bonus = 5; override func tune() { n += bonus } }
var n = 0
func step() { let c = Child(twice: 3); n = c.n }
/// @always
func ok() -> Bool { n != 11 }
