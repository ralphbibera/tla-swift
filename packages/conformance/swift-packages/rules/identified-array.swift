public struct Item: Identifiable, Equatable {
  public let id: Int
  public init(id: Int) { self.id = id }
}
/// @always @public @skipsCrashes
func idsMatchElements(_ a: IdentifiedArray<Int, Item>) -> Bool { a.count == a.ids.count }
