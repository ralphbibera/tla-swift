final class User: Hashable { let id: Int; let name: String; init(_ id: Int, _ name: String) { self.id = id; self.name = name }; static func == (a: User, b: User) -> Bool { a.id == b.id }; func hash(into hasher: inout Hasher) { hasher.combine(id) } }
struct Seat: Hashable { let user: User; let row: Int }
enum Place: Hashable { case seat(Seat), none }
var r = 0
func step() { let all: [Place] = [.seat(Seat(user: User(1, "a"), row: 1)), .none, .seat(Seat(user: User(1, "b"), row: 1)), .seat(Seat(user: User(1, "b"), row: 2)), .none]; r = Set(all).count * 10 + (all.firstIndex(of: .seat(Seat(user: User(1, "c"), row: 2))) ?? 9) + (all.contains(.seat(Seat(user: User(2, "b"), row: 2))) ? 100 : 0) }
/// @always
func ok() -> Bool { r != 33 }
