var isBusy = false
func run(_ work: () async throws -> Void) async rethrows { isBusy = true; try await work(); isBusy = false }
/// @always
func ok() -> Bool { !isBusy }
