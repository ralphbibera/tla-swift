var n = 0
func step() {
  let r = [1, 2, 3].reduce((0, 1)) { ($0.0 + $1, $0.1 * $1) }; n = r.0 * 10 + r.1
}
/// @always
func ok() -> Bool { n != 66 }
