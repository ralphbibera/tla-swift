struct Item: Identifiable, Equatable { var id: Int; var name = "" }
/// @always @public @skipsCrashes
func idsMatchElements(_ a: IdentifiedArray<Int, Item>) -> Bool { a.count == a.ids.count }
