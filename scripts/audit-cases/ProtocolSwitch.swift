protocol P { mutating func bump(_ x: Int); var score:Int { get } }
struct Count: P { var score = 0; mutating func bump(_ x: Int) { score += x } }
struct Other: P { var score = 0; mutating func bump(_ x: Int) { score -= x } }
struct Game {
 var p: any P = Count()
 var a: Any = 1
 mutating func step() { if let x = a as? Int { p.bump(x); a = true } else { p = Other(); a = 2 } }
}
/// @always
func good(_ game: Game) -> Bool { game.p.score >= 0 }
