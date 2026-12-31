class Base { var n: Int; init(n: Int) { self.n = n; setUp() }; convenience init(twice: Int) { self.init(n: twice * 2) }; required init(text: String) { n = text.count }; func setUp() { n += 1 } }
class Child: Base { var k = 3; override init(n: Int) { k = n; super.init(n: n * 10) }; required init(text: String) { super.init(text: text); k = 8 }; override func setUp() { n += k } }
var r = 0
func step() { let a = Child(twice: 2); let b = Child(text: "abc"); let c = Base(twice: 1); r = a.n * 100 + b.n * 10 + b.k + c.n }
/// @always
func ok() -> Bool { r != 4441 }
