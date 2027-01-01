// audit: refused
var n = 0
func step() {
  n = "a\r\nb".split(separator: "\n").count
}
/// @always
func ok() -> Bool { n != 1 }
