struct Board { var items = [1, 2, 3, 4]; var limit = 2; mutating func trim() { items.removeAll { $0 > limit } } }
var board = Board()
var n: Int = 0
func step() { if n == 0 { board.trim(); n = board.items == [1, 2] ? 1 : 2 } }
/// @always
func ok() -> Bool { return n != 1 }
