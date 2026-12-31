class Base { func value(_ x: Int) -> Int { x + 1 }; func value(_ s: String) -> Int { 9 } }
class Sub: Base { override func value(_ x: Int) -> Int { super.value(x) + 2 } }
class Third: Base {}
var n = 0
func step() {
  let all: [Base] = [Base(), Sub(), Third()]; for one in all { n = n * 10 + one.value(1) }; n = n * 10 + all[1].value("x")
}
/// @always
func ok() -> Bool { n != 2429 }
