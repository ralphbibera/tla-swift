struct Known: Error { let n: Int }
var n = 0
func fail(_ error: any Error) { if let known = error as? Known { n = known.n } else { n = 0 } }
/// @always
func ok() -> Bool { n != 1 }
