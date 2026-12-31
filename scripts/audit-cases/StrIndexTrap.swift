var text = "ab"
func step() {
  let i = text.index(text.startIndex, offsetBy: 3); text = String(text[..<i])
}
/// @always
func ok() -> Bool { true }
