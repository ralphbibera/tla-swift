// audit: refused
var n = 0
func step() {
  if !"\r\n".hasPrefix("\r") { n = 1 }
}
/// @always
func ok() -> Bool { n != 1 }
