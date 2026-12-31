var text = "ab"
func step() {
  if text[text.endIndex] == "a" { text = "" }
}
/// @always
func ok() -> Bool { true }
