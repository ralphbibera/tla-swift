/// tla-ts src/substitution-levels.ts, lines 60-275

private struct Substituted {
  let name: String
  let key: String
  let maximumLevel: Int
  let arity: Int
  let level: Int
  let isCorrect: Bool
  let operatorLevels: OperatorLevels?
  let isLeibniz: Bool
}

private struct TopLevel {
  let theorems: [LevelData]
  let nodes: [LevelData]
}

private func substitutionLevelsGetMaxLevel(_ operatorLevels: OperatorLevels, _ index: Int) -> Int {
  getItem(operatorLevels.maxLevels, index) ?? temporalLevel
}

extension InstanceChecker {
  private func getAnalyzer(_ name: String) throws -> LevelAnalyzer {
    let cached = analyzers.get(name)
    if let cached { return cached }
    let module = try getModule(name)
    let analyzer = LevelAnalyzer(
      LevelContext(
        module: name,
        constants: module.levelConstants,
        variables: module.levelVariables,
        getDefinition: module.getDefinition,
        getQualifiedName: module.getQualifiedName,
        instances: instances,
        recursiveSections: recursiveSections,
        goalSelections: goalSelections
      ))
    analyzers.set(name, analyzer)
    return analyzer
  }

  private func getTopLevel(_ name: String) throws -> TopLevel {
    let module = try getModule(name)
    let analyzer = try getAnalyzer(name)
    let proofs = ProofChecker(analyzer, instances, name)
    let extended = try module.extended.map { try self.getTopLevel($0) }
    return TopLevel(
      theorems: extended.flatMap { $0.theorems }
        + (try module.theorems.map(proofs.analyzeTheorem)),
      nodes: extended.flatMap { $0.nodes }
        + (try module.assumptions.map { try analyzeAssumption($0, analyzer) })
        + (try module.instances.flatMap { instance -> [LevelData] in
          guard let substitutes = try instances.getSubstitutes(instance) else { return [] }
          return [
            try analyzer.analyzeInstance(
              substitutes, getModuleLevels(instance.module), LevelScope())
          ]
        })
        + (try module.uses.map { try proofs.getFactData($0.facts, LevelScope()) })
    )
  }

  func getModuleLevels(_ name: String) throws -> ModuleLevels {
    let cached = moduleLevels.get(name)
    if let cached { return cached }
    let module = try getModule(name)
    let analyzer = try getAnalyzer(name)
    let definitions = try module.getDefinitions().map {
      try analyzer.analyzeDefinition($0, LevelScope())
    }
    let topLevel = try getTopLevel(name)
    let constraints = OrderedMap<String, Int>()
    let argConstraints = OrderedMap<String, Int>()
    let argParams = ArgumentParams()
    let levels = ModuleLevels(
      isConstant: module.variables.isEmpty && definitions.allSatisfy { $0.level == 0 }
        && topLevel.theorems.allSatisfy { $0.level == 0 },
      constants: module.levelConstants,
      variables: module.levelVariables,
      constraints: constraints,
      argConstraints: argConstraints,
      argParams: argParams
    )
    if !levels.isConstant {
      for constant in module.constants { putConstraint(levels.constraints, constant.key, 0) }
    }
    func addLevels(_ data: LevelData, _ isKept: (_ operatorName: String, _ param: String) -> Bool) {
      for entry in data.constraints.entries {
        putConstraint(levels.constraints, entry.key, entry.value)
      }
      for entry in data.argConstraints.entries {
        putArgConstraint(levels.argConstraints, entry.key, entry.value)
      }
      for entry in data.argParams.entries {
        let parameter = entry.value
        if isKept(parameter.operator, parameter.param) {
          levels.argParams.set(entry.key, parameter)
        }
      }
    }
    for definition in definitions {
      addLevels(definition) { operatorName, param in
        definition.formals.allSatisfy { $0.name != operatorName && $0.name != param }
      }
    }
    for data in topLevel.theorems + topLevel.nodes {
      addLevels(data) { _, _ in true }
    }
    moduleLevels.set(name, levels)
    return levels
  }

  func createInstances() -> InstanceLevels {
    InstanceLevels(
      getCopy: copies.getCopy,
      getSelectedDefinition: copies.getSelectedDefinition,
      getOriginalName: copies.getOriginalName,
      getLetInstance: copies.getLetInstance,
      getInstanced: { [self] copy in
        let levels = try getModuleLevels(copy.module)
        let source = try getAnalyzer(copy.module).analyzeDefinition(copy.source, LevelScope())
        return InstancedDefinition(
          levels: ModuleLevels(
            isConstant: levels.isConstant,
            constants: levels.constants,
            variables: levels.variables,
            constraints: levels.constraints,
            argConstraints: levels.argConstraints,
            argParams: levels.argParams
          ),
          source: source
        )
      },
      getOriginal: { [self] copy, target in
        try getAnalyzer(copy.module).analyzeOriginal(copy.source, target)
      },
      checkInstantiation: copies.checkInstantiation,
      getInstanceDefinitions: copies.getInstanceDefinitions,
      getSubstitutes: copies.getSubstitutes,
      getModuleLevels: { [self] name in try getModuleLevels(name) }
    )
  }

  func checkInstance(_ check: InstanceCheck) throws -> [SanyError] {
    let errors = OrderedMap<String, SanyError>()
    let location = formatRange(
      check.location.range
        ?? SourceRange(module: check.instancer, start: check.location, end: check.location)
    )
    func addMessage(_ message: String) {
      errors.set("\(location)\n\(message)", SanyError(location: location, message: message))
    }
    let instancee = try getModule(check.module)
    let levels = try getModuleLevels(check.module)
    let analyzer = try getAnalyzer(check.instancer)
    var declarations: [(name: String, key: String, arity: Int, maximumLevel: Int)] = []
    for constant in instancee.constants {
      declarations.append(
        (name: constant.name, key: constant.key, arity: constant.arity, maximumLevel: 0))
    }
    for variable in instancee.variables {
      declarations.append((name: variable, key: variable, arity: 0, maximumLevel: 1))
    }
    var substituted: [Substituted] = []
    for entry in check.substitutions.entries {
      let declaration = declarations.first { $0.name == entry.key }
      guard let declaration else { continue }
      let expression = entry.value
      if declaration.arity == 0 {
        let data = try analyzer.analyze(expression, check.scope)
        substituted.append(
          Substituted(
            name: declaration.name,
            key: declaration.key,
            maximumLevel: declaration.maximumLevel,
            arity: declaration.arity,
            level: data.level,
            isCorrect: data.isCorrect,
            operatorLevels: nil,
            isLeibniz: true
          ))
        continue
      }
      let operand = try analyzer.toOperand(expression, check.scope)
      let operatorLevels = operand.asOperator
      substituted.append(
        Substituted(
          name: declaration.name,
          key: declaration.key,
          maximumLevel: declaration.maximumLevel,
          arity: declaration.arity,
          level: operand.data.level,
          isCorrect: operand.data.isCorrect,
          operatorLevels: operatorLevels,
          // Deviation from SANY: tla-swift checks that a substituted theorem is Leibniz, which InstanceNode checks only for an OpDefNode, so SANY accepts Op <- I!T for THEOREM T == w' = 0 and w <- a.
          isLeibniz: operatorLevels == nil || operatorLevels!.nonLeibniz.size == 0
        ))
    }
    func getLevelMessage(_ name: String, _ level: Int) -> String {
      "Level error in instantiating module '\(check.module)':\nThe level of the expression or operator substituted for '\(name)' \nmust be at most \(level)."
    }
    // SANY reports a level error of a substitute only when the substitute itself is level-correct.
    for item in substituted {
      if !levels.isConstant && item.level > item.maximumLevel && item.isCorrect {
        addMessage(getLevelMessage(item.name, item.maximumLevel))
      }
      if !item.isLeibniz {
        addMessage(
          "Error in instantiating module '\(check.module)':\n A non-Leibniz operator substituted for '\(item.name)'."
        )
      }
    }
    for item in substituted {
      let maximum = levels.constraints.get(item.key)
      if let maximum, item.level > maximum && item.isCorrect {
        addMessage(getLevelMessage(item.name, maximum))
      }
      guard let operatorLevels = item.operatorLevels, operatorLevels.isCorrect else { continue }
      for index in 0..<item.arity {
        let minimum = levels.argConstraints.get(getArgumentKey(item.key, index))
        if let minimum, substitutionLevelsGetMaxLevel(operatorLevels, index) < minimum {
          addMessage(
            "Level error in instantiating module '\(check.module)':\nThe level of the argument \(index + 1) of the operator \(operatorLevels.name) \nmust be at least \(minimum)."
          )
        }
      }
    }
    for parameter in levels.argParams.entries.map(\.value) {
      let substitute = substituted.first { $0.key == parameter.operator }
      let argument = substituted.first { $0.key == parameter.param }
      guard let substitute, let substituteOperator = substitute.operatorLevels, let argument
      else { continue }
      let maximum = substitutionLevelsGetMaxLevel(substituteOperator, parameter.index)
      if argument.level > maximum && substituteOperator.isCorrect && argument.isCorrect {
        addMessage(
          "Level error when instantiating module '\(check.module)':\nThe level of the argument \(parameter.index) of the operator \(substitute.name)' \nmust be at most \(maximum)."
        )
      }
    }
    return errors.entries.map(\.value)
  }

  func getArgParams(_ name: String) throws -> ArgumentParams {
    try getModuleLevels(name).argParams
  }
}
