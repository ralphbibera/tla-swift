// audit: refused
class Base { var n = 0 { didSet { log += 1 } }; var log = 0; func add() { n += 1 } }
class Child: Base { override var n: Int { willSet { log += 10 } didSet { log += oldValue * 100 } } }
var r = 0
func step() { let c: Base = Child(); c.add(); c.add(); c.n = 7; r = c.log + c.n }
/// @always
func ok() -> Bool { r != 340 }
