// audit: refused
var n = 0
func step() {
  if "e\u{301}".count == 1 { fatalError("the combining mark is part of the grapheme") }
  n = 1
}
/// @always
func ok() -> Bool { return n >= 0 }
