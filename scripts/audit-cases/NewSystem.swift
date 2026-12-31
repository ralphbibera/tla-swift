var n = 0
func step() {
  if #available(macOS 99, *) { n = 1 } else { n = 2 }
}
/// @always
func ok() -> Bool { n != 2 }
