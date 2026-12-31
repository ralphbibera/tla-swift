var text = "key=value"
func step() {
  if let i = text.firstIndex(of: "=") { text = String(text[text.index(after: i)...]) + "/" + text[..<i] }
}
/// @always
func ok() -> Bool { text != "value/key" }
