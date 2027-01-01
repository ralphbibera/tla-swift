enum JSON: Hashable { case null, number(Int), text(String), list([JSON]), object([String: JSON])
  var depth: Int { switch self { case .null, .number, .text: return 0; case .list(let l): return 1 + (l.map(\.depth).max() ?? 0); case .object(let o): return 1 + (o.values.map(\.depth).max() ?? 0) } }
  subscript(key: String) -> JSON? { if case .object(let o) = self { return o[key] }; return nil } }
var r = 0
func step() { let j = JSON.object(["a": .list([.number(1), .object(["b": .null])]), "c": .text("x")]); r = j.depth * 100; if case .list(let l)? = j["a"] { r += l.count * 10 }; r += Set([j, j, .null, .list([]), .list([.null])]).count }
/// @always
func ok() -> Bool { r != 324 }
