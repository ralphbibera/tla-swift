// audit: refused
struct Box { private(set) var n = 0; mutating func inc() { if n < 2 { n += 1 } }; subscript(steps: [() -> Int]) -> Int { get { n } set { n = 1 } } }
/// @always
func small(_ b: Box) -> Bool { b.n <= 2 }
