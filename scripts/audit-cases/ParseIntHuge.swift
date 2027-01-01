// audit: refused
var n: UInt? = nil
func step() {
  n = UInt("18446744073709551615")
}
/// @always
func ok() -> Bool { n != UInt.max }
