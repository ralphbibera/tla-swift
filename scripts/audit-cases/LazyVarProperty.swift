struct Doc {
  private(set) var text = 1
  lazy var size: Int = text * 2
  init() {}
  mutating func grow() { if text < 3 { text += 1 } }
  private(set) var shown = 0
  mutating func show() { shown = size }
}
/// @always
func ok(_ d: Doc) -> Bool { d.shown == 0 || d.shown == d.text * 2 }
