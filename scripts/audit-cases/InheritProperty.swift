class Base { var n = 4 { didSet { seen += 1 } }; var seen = 0; var half: Int { get { n / 2 } set { n = newValue * 2 } } }
class Child: Base { override var half: Int { get { super.half + 1 } set { super.half = newValue - 1 } } }
let child: Base = Child()
func step() { child.half += 3 }
/// @always
func ok() -> Bool { child.n * 10 + child.seen != 101 }
