struct P: Equatable {
  var id: Int = 0
  var z: Int = 0 { willSet { id += 1 } }
  var text: Int = 7 {
    didSet { if text != oldValue { z = 0 } }
  }
}
var p = P()
var n: Int = 0
func step() { p.text = n; p.z += 2; n += 1 }
/// @always
func ok() -> Bool { return p.id != 2 }
