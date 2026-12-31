var text = "hello"
func step() {
  text.insert("!", at: text.endIndex); text.removeFirst(); let c = text.remove(at: text.startIndex); text.insert(c, at: text.endIndex)
}
/// @always
func ok() -> Bool { text != "llo!e" }
