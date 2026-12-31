enum Failure: Error { case early, late(Int) }
var n = 0
func load(_ read: () throws(Failure) -> Int) throws(Failure) {
  do { n = try read() } catch .early { n = 0 } catch { n = 9 }
}
/// @always
func ok() -> Bool { n < 9 }
