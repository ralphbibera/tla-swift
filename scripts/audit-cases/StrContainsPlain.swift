var found = false
func step() {
  found = "abc".contains("" as String) && "abc".contains("bc")
}
/// @always
func ok() -> Bool { !found }
