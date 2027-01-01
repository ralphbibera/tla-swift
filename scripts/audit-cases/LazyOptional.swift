nonisolated(unsafe) private(set) var user: String? = nil
let greeting: String? = user
nonisolated(unsafe) private(set) var shown = 0
func logIn() { user = "ann" }
func show() { shown = greeting == nil ? 1 : 2 }
/// @always
func ok() -> Bool { shown != 2 }
