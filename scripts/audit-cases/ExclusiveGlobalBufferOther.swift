var items = [3, 1, 2]
var counts = ["a": 1]
private func size() -> Int { counts.count }
func go() { items.withUnsafeMutableBufferPointer { $0[0] = size() } }
/// @always
func ok() -> Bool { items.count < 9 }
