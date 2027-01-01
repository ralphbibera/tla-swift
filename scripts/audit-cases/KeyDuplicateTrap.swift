final class User: Hashable { let id: Int; let name: String; init(_ id: Int, _ name: String) { self.id = id; self.name = name }; static func == (a: User, b: User) -> Bool { a.id == b.id }; func hash(into hasher: inout Hasher) { hasher.combine(id) } }
var r = 0
func step() { let d = [User(1, "a"): 1, User(1, "b"): 2]; r = d.count }
/// @always
func ok() -> Bool { r != -999 }
