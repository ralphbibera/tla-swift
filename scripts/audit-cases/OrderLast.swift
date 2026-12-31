var n = 0
func step() {
  for x in Set([4, 7]) { n = x }
}
/// @always
func ok() -> Bool { n != 4 && n != 7 }
