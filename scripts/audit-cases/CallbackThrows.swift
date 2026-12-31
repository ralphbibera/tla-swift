var isBusy = false
func run(_ body: () throws -> Void) rethrows { isBusy = true; try body(); isBusy = false }
/// @always
func ok() -> Bool { !isBusy }
