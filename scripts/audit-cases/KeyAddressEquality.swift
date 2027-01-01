final class Node { var n = 0 }
var r = 0
func step() { let a = Node(); let b = Node(); r = ObjectIdentifier(a) == ObjectIdentifier(b) ? 1 : 2; if ObjectIdentifier(a) != ObjectIdentifier(a) { r = 3 } }
/// @always
func ok() -> Bool { r != 2 }
