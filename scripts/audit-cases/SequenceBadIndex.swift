// audit: refused
struct Odd: Collection { var startIndex: Int { 0 }; var endIndex: Int { 4 }; func index(after i: Int) -> Int { i + 2 }; subscript(i: Int) -> Int { i } }
var r = 0
func step() { r = Array(Odd()).count }
/// @always
func ok() -> Bool { r != 2 }
