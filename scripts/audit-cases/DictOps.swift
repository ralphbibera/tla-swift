var d: [Int: Int] = [:]
var n: Int = 0
func step() { if n == 0 { d[1] = 10; d[2] = 20; d[1] = 15; let a = d[1] ?? 0; let b = d[9] ?? 1; let c = d.removeValue(forKey: 2) ?? 0; d[1] = nil; n = a * 100 + b * 10 + c + d.count } }
/// @always
func ok() -> Bool { return n != 1530 }
