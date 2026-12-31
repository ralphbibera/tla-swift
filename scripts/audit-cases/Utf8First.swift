var n = 0
func step() {
  if let first = "ab".utf8.first, "".utf8.first == nil, "".utf8.isEmpty { n = Int(first) }
}
/// @always
func ok() -> Bool { n != 97 }
