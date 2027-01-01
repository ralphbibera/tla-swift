nonisolated(unsafe) private(set) var n = 0
nonisolated(unsafe) private(set) var out = 0
let low: Int = n * 10
let high: Int = low + 5
func up() { if n < 2 { n += 1 } }
func readLow() { out = low }
func readHigh() { out = high }
/// @always
func ok() -> Bool { out != 15 }
