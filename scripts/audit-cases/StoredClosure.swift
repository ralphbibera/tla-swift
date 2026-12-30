struct Game {
 var f: (Int)->Int = { $0 + 1 }
 var n = 0
 mutating func step() { n = f(n) }
 mutating func change(_ x: Int) { f = { $0 - x } }
}
/// @always
func good(_ game: Game) -> Bool { game.n >= 0 }
