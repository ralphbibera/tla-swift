/// tla-ts src/substitution-levels.ts, lines 28-69

struct InstanceCheck {
  let module: String
  let instancer: String
  let scope: LevelScope
  let substitutions: OrderedMap<String, Expression>
  let location: SourceLocation
}

struct KeyedDeclaration {
  let name: String
  let arity: Int
  let location: SourceLocation
  let key: String
}

struct ModuleContext {
  let constants: [KeyedDeclaration]
  let variables: [String]
  let levelConstants: OrderedMap<String, Int>
  let levelVariables: OrderedSet<String>
  let getDefinitions: () throws -> [Definition]
  let assumptions: [Expression]
  let theorems: [Theorem]
  let instances: [Instance]
  let uses: [UseOrHide]
  let extended: [String]
  let getDefinition: (_ name: String) -> Definition?
  let getQualifiedName: (_ name: String) -> String?
}

/// `Omit<InstanceLevels, "getInstanced" | "getOriginal" | "getModuleLevels">`
struct InstanceLevelCopies {
  let getCopy: (_ definition: Definition) -> InstanceCopy?
  let getSelectedDefinition: (_ expression: Expression) -> SelectedDefinition?
  let getOriginalName: (_ name: String) -> String?
  let getLetInstance: (_ instance: Instance) throws -> LetInstance?
  let checkInstantiation:
    (_ instance: Instance, _ instancer: String, _ scope: LevelScope) throws -> [SanyError]
  let getInstanceDefinitions: (_ instance: Instance) throws -> [Definition]
  let getSubstitutes: (_ instance: Instance) throws -> InstanceSubstitutes?
}

/// What createInstanceChecker returns. Its functions are in SubstitutionLevels.swift.
final class InstanceChecker {
  let getModule: (_ name: String) throws -> ModuleContext
  let copies: InstanceLevelCopies
  let recursiveSections: WeakMap<Definition, SectionMembers>
  let goalSelections: WeakMap<Expression, Expression>
  let analyzers = OrderedMap<String, LevelAnalyzer>()
  let moduleLevels = OrderedMap<String, ModuleLevels>()
  private(set) lazy var instances = createInstances()

  init(
    _ getModule: @escaping (_ name: String) throws -> ModuleContext, _ copies: InstanceLevelCopies,
    _ recursiveSections: WeakMap<Definition, SectionMembers>,
    _ goalSelections: WeakMap<Expression, Expression>
  ) {
    self.getModule = getModule
    self.copies = copies
    self.recursiveSections = recursiveSections
    self.goalSelections = goalSelections
  }
}
