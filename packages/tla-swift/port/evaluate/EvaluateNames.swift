/// tla-ts src/evaluate.ts, the lookups of names in an environment.

func getDefinition(_ name: String, _ environment: Environment) -> Definition? {
  environment.definitions.get(environment.substitutions.get(name) ?? name)
}

func getZeroArityBody(_ name: String, _ environment: Environment) -> Definition? {
  if environment.constants.has(name) { return nil }
  guard let definition = getDefinition(name, environment), definition.kind == .operatorDef,
    definition.params.isEmpty
  else { return nil }
  return definition
}

func getUnassignedVariables(_ state: State, _ variables: [String]) -> [String] {
  variables.enumerated()
    .filter { state.getAssigned($0.offset) == nil }
    .map(\.element)
    .sorted { $0.utf16.lexicographicallyPrecedes($1.utf16) }
}

func getBuiltin(_ name: String, _ environment: Environment) -> Builtin? {
  environment.builtins.get(environment.substitutions.get(name) ?? name)
}

func getBuiltinName(_ name: String, _ environment: Environment) -> String {
  getBuiltin(name, environment)?.name ?? name
}

// TLC looks a configuration file's name up in defns, which holds no theorem or assumption.
func getConfigNameDefinition(_ key: String, _ environment: Environment) -> Definition? {
  environment.theorems.has(key) ? nil : getDefinition(key, environment)
}
