final class Box { var v: Int = 0 }
var a = Box()
private func get() -> Box { return a }
func step() { let c = get(); c.v = 4 }
/// @always
func ok() -> Bool { return a.v != 4 }
