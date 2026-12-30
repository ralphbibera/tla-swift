import Foundation
var n: Int = 0
func step() { if n == 0 { diff(Date(timeIntervalSince1970: 0), Date(timeIntervalSince1970: 2)) } }
private func diff(_ a: Date, _ b: Date) { if b > a { n = Int(b.timeIntervalSince(a)) } }
/// @always
func ok() -> Bool { return n != 2 }
