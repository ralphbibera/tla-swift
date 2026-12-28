/// tla-ts src/levels.ts, lines 2385-2395

extension LevelAnalyzer {
  func getConstantCallee(_ name: String, _ arity: Int) throws -> OperatorLevels? {
    if context.variables.has(name) { return nil }
    if let definition = context.getDefinition(name) {
      let levels = try getDefinitionLevels(name, definition)
      return levels.formals.count == arity ? levels : nil
    }
    return getSignatureLevels(name)
  }

  func analyzeConstantOperator(_ definition: Definition) throws -> OperatorLevels? {
    try ConstantOperatorAnalysis(self).run(definition)
  }
}
