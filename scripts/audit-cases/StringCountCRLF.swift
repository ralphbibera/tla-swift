// audit: refused
var n = 0
func step() {
  if "a\r\nb".count == 3 { fatalError("the CRLF is one grapheme") }
  n = 1
}
/// @always
func ok() -> Bool { return n >= 0 }
