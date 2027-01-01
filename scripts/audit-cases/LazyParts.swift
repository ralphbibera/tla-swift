var n = 0
func one() {
  var items = CollectionOfOne(3).makeIterator()
  n = items.next() ?? 0
  if items.next() != nil { n = 9 }
}
func lazy() { n = [1, 2].lazy.elements.count }
/// @always
func ok() -> Bool { n != 9 }
