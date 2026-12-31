
var n = 0
func step() {
  var d = ["a": 1]; func inc(_ x: inout Int) { x += 1 }; inc(&d["a", default: 0]); inc(&d["b", default: 6]); n = d["a"]! * 10 + d["b"]!
}
/// @always
func ok() -> Bool { n != 27 }
