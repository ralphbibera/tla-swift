var n = 0
func step() {
  let empty = ""
  let text = "A\rB\nC"
  n = empty.count + text.count
}
/// @always
func ok() -> Bool { return n != 5 }
