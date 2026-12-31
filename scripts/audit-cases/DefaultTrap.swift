
var n = 0
func step() {
  var d: [Int: Int] = [:]; let xs = [Int](); d[1, default: xs[0]] = 5; n = d[1]!
}
/// @always
func ok() -> Bool { true }
