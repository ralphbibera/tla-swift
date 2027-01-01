// audit: refused

var n = 0
func step() {
  var c = 0; _ = [2, 1].sorted { c += 1; return $0 < $1 }; n = c
}
/// @always
func ok() -> Bool { n != 1 }
