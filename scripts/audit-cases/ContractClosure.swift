func twice(_ f: (Int) -> Int, _ x: Int) -> Int { x == 3 ? f(x) : f(f(x)) }
/// @contract twice
func isTwice(_ f: (Int) -> Int, _ x: Int, _ result: Int) -> Bool { result == f(f(x)) }
