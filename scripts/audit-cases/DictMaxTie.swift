// audit: refused
var n = 0
func step() {
  n = ["a": 1, "b": 1].max { $0.value < $1.value }?.value ?? 0
}
/// @always
func ok() -> Bool { n != 1 }
