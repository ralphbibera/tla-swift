/// tla-ts src/sany/standard-loader.ts

func hasSanyStandardModule(_ name: String, _ version: TlcVersion = .master) -> Bool {
  version == .v174
    ? sany174StandardModuleNames.contains(name) : sanyStandardModuleNames.contains(name)
}

func getSanyStandardModuleText(_ name: String, _ version: TlcVersion = .master) -> String? {
  if version != .v174 {
    if let core = coreStandardModules.get(name) { return core }
    if !sanyStandardModuleNames.contains(name) { return nil }
  } else if !sany174StandardModuleNames.contains(name) {
    return nil
  }
  return getSanyStandardModules(version).get(name)
}
