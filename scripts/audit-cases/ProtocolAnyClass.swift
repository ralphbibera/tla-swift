protocol Source { func next() -> Int }
struct Fixed: Source { func next() -> Int { 1 } }
final class Clock: Source { private var n = 0; init() {}; func next() -> Int { if n < 2 { n += 1 }; return n } }
var last = 0
func read(_ source: any Source) { last = source.next() }
/// @always
func ok() -> Bool { last < 2 }
