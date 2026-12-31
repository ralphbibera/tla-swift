var text = "ab"
func step() {
  text = String(text.prefix(text.count - 3))
}
/// @always
func ok() -> Bool { true }
