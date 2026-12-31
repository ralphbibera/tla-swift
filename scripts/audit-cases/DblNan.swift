var n = 0
var z = 0.0
func step() {
  let x = z / z
  n = (x == x ? 1 : 0) + (x < 1 ? 2 : 0) + (x.isNaN ? 4 : 0) + (x != x ? 8 : 0) + (max(1, x) == 1 ? 16 : 0) + (z == -z ? 32 : 0) + (1 / -z < 0 ? 64 : 0)
}
/// @always
func ok() -> Bool { n != 124 }
