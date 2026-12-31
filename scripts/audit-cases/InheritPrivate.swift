class Base { fileprivate func rate() -> Int { 1 }; private func own() -> Int { 1 }; func total() -> Int { rate() * 10 + own() } }
class Mid: Base { override func rate() -> Int { 2 }; private func own() -> Int { 5 } }
class Leaf: Mid { override func rate() -> Int { 3 }; func own() -> Int { 9 } }
var n = 0
func step() { let all: [Base] = [Base(), Mid(), Leaf()]; for b in all { n = n * 100 + b.total() } }
/// @always
func ok() -> Bool { n != 112131 }
