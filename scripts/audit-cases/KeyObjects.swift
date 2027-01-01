final class User: Hashable { let id: Int; let name: String; init(_ id: Int, _ name: String) { self.id = id; self.name = name }; static func == (a: User, b: User) -> Bool { a.id == b.id }; func hash(into hasher: inout Hasher) { hasher.combine(id) } }
var r = 0
func step() { var users: Set<User> = [User(1, "a"), User(1, "bb"), User(2, "ccc")]; let same = users.insert(User(2, "dddd")); var ages: [User: Int] = [:]; ages[User(1, "a")] = 5; ages[User(1, "x"), default: 0] += 2; ages[User(3, "y")] = 1; ages[User(3, "z")] = nil
  r = users.count * 1000 + (same.inserted ? 1 : 0) * 100 + same.memberAfterInsert.name.count * 10 + ages.count; r = r * 10 + (ages[User(1, "q")] ?? 0) }
/// @always
func ok() -> Bool { r != 20317 }
