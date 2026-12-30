struct Box {
  var item: Any = "x"
  init() {}
  mutating func step() {
    if let number = item as? Int { item = number + 1 }
    else { item = 1 }
  }
}
/// @always
func ok(_ box: Box) -> Bool { (box.item as? Int) != 2 }
