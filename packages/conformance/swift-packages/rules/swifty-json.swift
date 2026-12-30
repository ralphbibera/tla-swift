/// @always @public @skipsCrashes
func readsWhatItSays(_ j: JSON) -> Bool {
  (j.type == .string) == (j.string != nil) && (j.type == .bool) == (j.bool != nil)
}
