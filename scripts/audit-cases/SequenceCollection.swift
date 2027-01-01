struct Bag: RandomAccessCollection { let a: [Int]; var startIndex: Int { 0 }; var endIndex: Int { a.count }; subscript(i: Int) -> Int { a[i] * 2 } }
var r = 0
func step() { let b = Bag(a: [1, 2, 3]); var a = Array(b); a += b; r = a.reduce(0) { $0 * 10 + $1 } }
/// @always
func ok() -> Bool { r != 246246 }
