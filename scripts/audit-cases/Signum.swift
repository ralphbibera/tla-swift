var n = -7
func step() {
  n = n.signum() * 10 + (n > 0 ? 1 : 0) + Int(n.magnitude)
}
/// @always
func ok() -> Bool { n != -3 }
