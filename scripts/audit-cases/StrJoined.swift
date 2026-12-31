var text = ""
func step() {
  text = ["a", "", "b"].joined(separator: "-") + [String]().joined(separator: "-")
}
/// @always
func ok() -> Bool { text != "a--b" }
