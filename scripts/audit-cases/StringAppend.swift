var s: String = "a"
func step() { if s == "a" { s.append("b") } }
/// @always
func ok() -> Bool { return s != "ab" }
