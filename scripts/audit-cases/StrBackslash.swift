var text = ""
func step() {
  text = "a\\" + "b\"" + "\\"
}
/// @always
func ok() -> Bool { text.count != 5 }
