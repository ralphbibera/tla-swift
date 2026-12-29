/// tla-ts src/environment.ts, lines 1312-1329: LinkedModule

final class LinkedModule {
  let module: Module
  var constants: [KeyedDeclaration] = []
  var variables: [String] = []
  var levelConstants = OrderedMap<String, Int>()
  var levelVariables = OrderedSet<String>()
  var variableLocations: [SourceLocation] = []
  var declarations: [KeyedDeclaration] = []
  var visible: any Symbols
  var enclosing: any Symbols
  var exported: any Symbols
  var modules = OrderedMap<String, LinkedModule>()
  var extended: [LinkedModule] = []
  var recursion: NestedRecursion

  init(
    module: Module, visible: any Symbols, enclosing: any Symbols, exported: any Symbols,
    recursion: NestedRecursion
  ) {
    self.module = module
    self.visible = visible
    self.enclosing = enclosing
    self.exported = exported
    self.recursion = recursion
  }
}
