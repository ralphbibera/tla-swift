nonisolated(unsafe) private(set) var clicks = 0
nonisolated(unsafe) private(set) var reported = 0
let firstSeen: Int = clicks
func click() { if clicks < 3 { clicks += 1 } }
func report() { if clicks == 2 { reported = firstSeen } }
/// @always
func ok() -> Bool { reported == 0 }
