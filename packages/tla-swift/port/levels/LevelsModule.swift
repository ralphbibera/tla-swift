/// tla-ts src/levels.ts, lines 3361-3491

func addRecursiveSections(
  _ module: Module, _ recursiveSections: WeakMap<Definition, SectionMembers>,
  _ getInstanceSymbols: @escaping (_ instance: Instance) throws -> [Definition]
) throws -> [RecursiveSection] {
  let sections = try getRecursiveSections(
    LevelScope(), .units(module.units), module.hasRecursiveLet, getInstanceSymbols)
  for section in sections {
    for member in section.members.items {
      recursiveSections.set(member.definition, section.members)
    }
  }
  return sections
}

func checkModuleLevels(
  _ module: Module, _ sections: [RecursiveSection], _ context: LevelContext,
  _ instances: [InstanceLevelCheck], _ warnings: ErrorList,
  _ resolvedLevels: WeakMap<Definition, OperatorLevels?>?
) -> ModuleLevelCheck {
  let analyzer = LevelAnalyzer(context)
  let proofs = ProofChecker(analyzer, context.instances, module.name)
  func getStatementLevel(_ statement: TheoremStatement) throws -> Int {
    try analyzer.analyzeStatement(statement).level
  }
  let statements: [(name: String?, location: SourceLocation, statement: TheoremStatement)] =
    module.theorems.map { (name: $0.name, location: $0.location, statement: $0.statement) }
    + module.assumptions.map {
      (name: $0.name, location: $0.location, statement: .expression($0.expression))
    }
  let statementBodies = Set(statements.map { ObjectIdentifier($0.statement.object) })
  let levels = DefinitionLevelList(count: module.definitions.count)
  func createCheck(_ location: SourceLocation, _ run: @escaping () throws -> Void) -> SemanticUnit {
    SemanticUnit(
      location: location,
      check: { reported, _ in
        try run()
        reported.push(contentsOf: splice(&analyzer.errors, 0))
      })
  }
  func getSubstitutesChecks(_ substitutesCheck: SubstitutesCheck) -> [SemanticUnit] {
    instances.filter { $0.substitutesCheck == substitutesCheck }.map { instance in
      createCheck(instance.location) {
        _ = try analyzer.getSubstitutes(instance.substitutes, LevelScope())
      }
    }
  }
  return ModuleLevelCheck(
    module: module,
    levels: levels,
    sections: sections.map { section in
      createCheck(section.location) { try analyzer.checkRecursiveSection(section.members) }
    },
    check: { isInner in
      let groups: [[SemanticUnit]] = [
        (isInner ? sections : []).map { section in
          createCheck(section.location) {
            try analyzer.checkPrimedArguments(section.members.items)
          }
        },
        module.definitions.enumerated().flatMap { position, definition -> [SemanticUnit] in
          if definition.name.contains("!")
            || statementBodies.contains(ObjectIdentifier(definition.body))
          {
            return []
          }
          return [
            createCheck(definition.location) {
              levels.items[position] =
                try (resolvedLevels?.get(definition) ?? nil)
                ?? analyzer.analyzeDefinition(definition, LevelScope())
            }
          ]
        } + getSubstitutesChecks(.definition),
        statements.filter { $0.name != nil }.map { statement in
          createCheck(statement.location) { _ = try getStatementLevel(statement.statement) }
        } + getSubstitutesChecks(.theorem),
        module.assumptions.map { assumption in
          SemanticUnit(
            location: assumption.location,
            check: { reported, _ in
              let level = try getStatementLevel(.expression(assumption.expression))
              reported.push(contentsOf: splice(&analyzer.errors, 0))
              let range = assumption.location.range
              if level != constantLevel, let range {
                reported.push(
                  SanyError(
                    location: formatRange(range),
                    message:
                      "Level error: assumptions must be level 0 (Constant), \nbut this one has level \(level)."
                  ))
              }
            })
        }
          + module.theorems.map { theorem in
            SemanticUnit(
              location: theorem.location,
              check: { reported, _ in
                let level = try getStatementLevel(theorem.statement)
                // Nothing is reported when the proof's check throws, not even the first errors.
                var errors = splice(&analyzer.errors, 0)
                errors += try proofs.checkTheoremProof(theorem)
                if level == temporalLevel { errors += proofs.checkTemporalGoal(theorem.proof) }
                reported.push(contentsOf: errors)
              })
          }
          + module.uses.map { use in
            createCheck(use.location) { _ = try proofs.getFactData(use.facts, LevelScope()) }
          }
          + instances.map { instance in
            SemanticUnit(
              location: instance.location,
              check: { reported, _ in
                if instance.substitutesCheck == .instance {
                  _ = try analyzer.getSubstitutes(instance.substitutes, LevelScope())
                }
                let errors = splice(&analyzer.errors, 0)
                reported.push(contentsOf: errors + (try instance.check()))
              })
          },
      ]
      var errors: [SanyError] = []
      for units in groups { errors += try collectSemanticErrors(units, warnings) }
      return errors
    })
}
