// audit: refused
class Box<T> { var item: T; init(_ item: T) { self.item = item }; func f() -> T { item } }
final class IntBox: Box<Int> { override func f() -> Int { item + 1 } }
var r = 0
func step() { let b: Box<Int> = IntBox(4); r = b.f() }
/// @always
func ok() -> Bool { r != 5 }
