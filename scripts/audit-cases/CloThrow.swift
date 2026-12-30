enum Bad: Error { case two }
var n: Int = 0
var xs: [Int] = [1, 2, 3]
func step() { if n == 0 { do { _ = try xs.map { (x: Int) throws -> Int in n += 1; if x == 2 { throw Bad.two }; return x }; n = 50 } catch { n = n * 10 + 1 } } }
/// @always
func ok() -> Bool { return n != 21 }
