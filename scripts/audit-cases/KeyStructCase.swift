struct Header: Hashable { var name: String; var place: Int; static func == (a: Header, b: Header) -> Bool { a.name.lowercased() == b.name.lowercased() }; func hash(into h: inout Hasher) { h.combine(name.lowercased()) } }
var r = 0
func step() { var h: [Header: Int] = [Header(name: "a", place: 1): 5]; h[Header(name: "A", place: 2)] = 7; h.updateValue(9, forKey: Header(name: "A", place: 3)); let one = Set([Header(name: "B", place: 4)]); let two: Set = [Header(name: "b", place: 5), Header(name: "c", place: 6)]
  r = h.keys.reduce(0) { $0 + $1.place } * 1000 + (h[Header(name: "a", place: 0)] ?? 0) * 100 + one.union(two).reduce(0) { $0 + $1.place } + two.subtracting(one).count }
/// @always
func ok() -> Bool { r != 1911 }
