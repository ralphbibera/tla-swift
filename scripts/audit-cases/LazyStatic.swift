struct Theme {
  var name: String
  var size: Int
}
final class Prefs {
  nonisolated(unsafe) static var base = 10
  nonisolated(unsafe) static let theme = Theme(name: "dark", size: base * 2)
  private(set) var shown = 0
  func enlarge() { if Prefs.base < 12 { Prefs.base += 1 } }
  func show() { shown = Prefs.theme.size }
}
/// @always
func ok(_ p: Prefs) -> Bool { p.shown == 0 || p.shown == 20 }
