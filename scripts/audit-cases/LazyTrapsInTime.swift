nonisolated(unsafe) private(set) var scale = 0
func configure(_ s: Int) { if s > 0 { scale = s } }
let unit: Int = 100 / scale
func price(_ n: Int) -> Int { scale > 0 ? n % 7 * unit : 0 }
