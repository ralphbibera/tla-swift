struct Button { var onTap: ((Int) -> Int)? }
var button = Button()
var n = 0
func watch(_ action: @escaping (Int) -> Int) { button.onTap = action }
func tap() { n = button.onTap?(1) ?? 0 }
/// @always
func ok() -> Bool { n != 2 }
