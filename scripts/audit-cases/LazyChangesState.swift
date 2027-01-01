nonisolated(unsafe) private(set) var issued = 0
private func nextID() -> Int {
  issued += 1
  return issued
}
let adminID: Int = nextID()
func register() -> Int { issued < 3 ? nextID() : 0 }
func isAdmin(_ id: Int) -> Bool { id == adminID }
/// @always
func ok() -> Bool { issued > 0 }
