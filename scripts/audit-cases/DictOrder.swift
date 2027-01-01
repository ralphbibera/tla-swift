// audit: refused
var n = 0
func step() {
  n = ["a": 1, "b": 2].reduce("") { $0 + $1.key }.count
}
/// @always
func ok() -> Bool { n != 2 }
