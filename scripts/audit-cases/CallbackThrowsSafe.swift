var isBusy = false
func run(_ body: () throws -> Void) rethrows {
  isBusy = true
  defer { isBusy = false }
  try body()
}
/// @always
func ok() -> Bool { !isBusy }
