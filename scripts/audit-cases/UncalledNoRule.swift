// audit: refused
nonisolated(unsafe) var total = 0
func inc() { if total < 3 { total += 1 } }
func add(_ steps: [() -> Int]) { total = steps.count }
