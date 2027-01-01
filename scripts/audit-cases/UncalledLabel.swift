// audit: refused
nonisolated(unsafe) var total = 0
func go(run: Int) { if run > 0, total < 3 { total += 1 } }
func run(_ steps: [() -> Int]) { total = steps.count }
/// @always
func small() -> Bool { total < 50 }
