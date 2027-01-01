nonisolated(unsafe) private(set) var stock = ["a": 1]
let copy: [String: Int] = stock
nonisolated(unsafe) private(set) var sold = 0
func buy() { stock["a"] = 0 }
func check() { sold = 1 - (copy["a"] ?? 9) }
/// @always
func ok() -> Bool { sold == 0 }
