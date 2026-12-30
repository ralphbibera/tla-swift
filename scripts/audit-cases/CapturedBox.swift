var n = 0
func step() {
  var count = 1
  func increment() { count += 2 }
  increment()
  if count == 3 { increment() }
  n = count
}
/// @always
func ok() -> Bool { return n != 5 }
