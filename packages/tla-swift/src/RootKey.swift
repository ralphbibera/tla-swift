/// tla-ts src/root-key.ts
// `getSanyName` is already defined in `src/EnvironmentStartup.swift` and `getRootKey` in `src/Environment.swift`.

func resolveSanyOperatorName(_ name: String) -> String {
  getSanyName(name)
}

func resolveEnvironmentRootKey(_ name: String, _ environment: Environment) -> String {
  getRootKey(name, environment)
}
