/// tla-ts src/get-present.ts

func getPresent<Present>(_ value: Present?) throws -> Present {
  guard let value else {
    throw TlaInvariantError("A value that must be present is missing")
  }
  return value
}
