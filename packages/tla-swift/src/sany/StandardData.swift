/// tla-ts src/sany/standard-data.ts
// Re-exports standard module definitions from Modules.swift, CoreModules.swift, and StandardTokens.swift without duplication.

func getStandardDataModules(_ version: TlcVersion = .master) -> OrderedMap<String, String> {
  getSanyStandardModules(version)
}

func getStandardDataModuleNames(_ version: TlcVersion = .master) -> OrderedSet<String> {
  version == .v174 ? sany174StandardModuleNames : sanyStandardModuleNames
}

func getStandardDataTokens() -> [String: String] {
  sanyStandardTokens
}

func getStandardDataTexts() -> [String: String] {
  sanyStandardTexts
}
