class Base { required init() {}; func name() -> Int { 1 }; func copy() -> Base { type(of: self).init() }; class func rank() -> Int { 1 } }
class Child: Base { override func name() -> Int { 2 }; override class func rank() -> Int { 20 } }
var r = 0
func step() { let all: [Base] = [Base(), Child()]; for b in all { r = r * 100 + b.copy().name() + type(of: b).rank() } }
/// @always
func ok() -> Bool { r != 222 }
