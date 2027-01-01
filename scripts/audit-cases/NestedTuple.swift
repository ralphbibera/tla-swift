// audit: refused

var n = 0
func step() {
  n = [1, 2].enumerated().map { (i: $0, p: ($1, $1)) }.reduce(0) { $0 + $1.i + $1.p.1 }
}
/// @always
func ok() -> Bool { n != 4 }
