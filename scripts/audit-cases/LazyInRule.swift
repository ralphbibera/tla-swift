nonisolated(unsafe) private(set) var n = 0
let start: Int = n
func up() { if n < 3 { n += 1 } }
/// @always
func ok() -> Bool { n >= start }
